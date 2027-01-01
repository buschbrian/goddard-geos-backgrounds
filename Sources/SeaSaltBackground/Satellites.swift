import Foundation

/// A satellite on the globe. Only those whose own name, series or constellation NASA lists among what GEOS-FP takes in:
/// GEOS FP File Specification 2.0, "Observing System" (version 5.43.0).
struct Satellite: Sendable {
    /// Its name at the Satellite Situation Center, and the one shown.
    let id: String, name: String
    /// What the model takes in from it or its series.
    let gives: String

    static let all = [
        // "Infrared and microwave radiances from multiple polar-orbiting platforms, including the NOAA and Metop series".
        // Aerosols from VIIRS on NOAA-20 since version 5.44: GMAO's upgrade notice, in README's table of facts.
        Satellite(id: "noaa20", name: "NOAA-20", gives: "Infrared, microwave, aerosols"),
        // The same series, and "limb ozone profiles from OMPS-LP (assimilated from both Suomi-NPP and NOAA-21)".
        Satellite(id: "noaa21", name: "NOAA-21", gives: "Infrared, microwave, ozone"),
        Satellite(id: "metop1b", name: "MetOp-B", gives: "Infrared, microwave"),
    ] + "abcdef".map {
        // "Bending angle profiles from GNSS-RO are assimilated from a large constellation of satellites, including COSMIC-2".
        Satellite(id: "cosmic2\($0)", name: "COSMIC-2\($0)", gives: "Radio signal bending")
    }
}

/// Where one satellite is, a point a minute. Nothing is known before the first point or after the last.
struct SatelliteTrack: Equatable, Sendable {
    /// Points farther apart than this have a gap between them.
    static let longest = 90.0
    /// The mean radius of the Earth, in km.
    static let earth = 6_371.0

    let id: String
    /// Seconds since 1970, rising.
    let times: [Double]
    /// As NaturalEvent.point, but above a globe of radius 1.
    let places: [SIMD3<Double>]

    /// On the arc between the two points around that time, at a height between theirs. Nil outside the points, and in a gap.
    func place(at time: Double) -> SIMD3<Double>? {
        guard let first = times.first, let last = times.last, first <= time, time <= last else { return nil }
        var low = 0, high = times.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if times[middle] <= time { low = middle } else { high = middle }
        }
        let (a, b) = (places[low], places[high])
        if time == times[low] { return a }
        if time == times[high] { return b }
        guard times[high] - times[low] <= Self.longest else { return nil }
        let t = (time - times[low]) / (times[high] - times[low]), p = a * (1 - t) + b * t
        func length(_ p: SIMD3<Double>) -> Double { (p * p).sum().squareRoot() }
        return p * ((length(a) * (1 - t) + length(b) * t) / length(p))
    }
}

/// NASA's Satellite Situation Center, https://sscweb.gsfc.nasa.gov/WebServices/REST/. No key.
enum SatelliteFeed {
    /// The center asks for fewer requests, and says for how many seconds.
    struct Busy: Error { let seconds: Double }

    /// What is asked for, around now: enough before it for the trails, and a day and a half after it.
    static let before = 600.0, after = 36 * 3_600.0
    /// A reply for nine satellites is about 4 MB.
    static let largest = 20_000_000

    static func address(now: Date) -> String {
        let times = [now - before, now + after].map(timeFormat.string).joined(separator: ",")
        return "https://sscweb.gsfc.nasa.gov/WS/sscr/2/locations/\(Satellite.all.map(\.id).joined(separator: ","))/\(times)/geo/"
    }
    private static let timeFormat = ModelStep.format("yyyyMMdd'T'HHmmss'Z'")
    private static let headerFormat = ModelStep.format("EEE, d MMM yyyy HH:mm:ss 'GMT'")

    static func fetch(now: Date, session: URLSession = NASAFeed.session) async throws -> Data {
        var request = URLRequest(url: URL(string: address(now: now))!, timeoutInterval: 60)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request), http = response as? HTTPURLResponse
        if http?.statusCode == 429 || http?.statusCode == 503, let wait = http?.value(forHTTPHeaderField: "Retry-After") {
            // A number of seconds or a date. A mistake there must not end the layer for good.
            if let seconds = Double(wait) ?? headerFormat.date(from: wait)?.timeIntervalSince(now), seconds.isFinite { throw Busy(seconds: min(max(seconds, 60), 7 * 86_400)) }
        }
        guard http?.statusCode == 200 else { throw FeedError.badReply("The satellite server returned an error") }
        return data
    }

    /// Satellites and points that cannot be right are left out. A reply with none at all is refused.
    static func decode(_ data: Data) throws -> [SatelliteTrack] {
        guard data.count <= largest, let root = try? JSONSerialization.jsonObject(with: data), let reply = plain(root) as? [String: Any],
              let result = plain(reply["Result"]) as? [String: Any], let list = plain(result["Data"]) as? [Any] else { throw FeedError.badReply("The satellites could not be read") }
        var seen: Set<String> = []
        let tracks = list.compactMap { entry -> SatelliteTrack? in
            guard let one = plain(entry) as? [String: Any], let id = one["Id"] as? String, Satellite.all.contains(where: { $0.id == id }), !seen.contains(id),
                  let times = plain(one["Time"]) as? [Any], let systems = plain(one["Coordinates"]) as? [Any],
                  let at = systems.lazy.compactMap({ plain($0) as? [String: Any] }).first(where: { $0["CoordinateSystem"] as? String == "GEO" }),
                  let x = plain(at["X"]) as? [Double], let y = plain(at["Y"]) as? [Double], let z = plain(at["Z"]) as? [Double],
                  x.count == times.count, y.count == times.count, z.count == times.count else { return nil }
            var when: [Double] = [], places: [SIMD3<Double>] = []
            for (i, time) in times.enumerated() {
                // X is at 0°E, Y at 90°E and Z at the North Pole.
                let p = SIMD3(y[i], z[i], x[i]) / SatelliteTrack.earth, distance = (p * p).sum().squareRoot()
                guard let text = plain(time) as? String, let date = try? Date(text, strategy: format), (1.02...1.4).contains(distance) else { continue }
                let seconds = date.timeIntervalSince1970
                guard seconds > when.last ?? -.infinity else { continue }
                when.append(seconds)
                places.append(p)
            }
            guard when.count > 1 else { return nil }
            seen.insert(id)
            return SatelliteTrack(id: id, times: when, places: places)
        }
        guard !tracks.isEmpty else { throw FeedError.badReply("The reply had no satellites") }
        return tracks
    }
    private static let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    /// Every value comes as a pair, the name of its Java class and then the value.
    private static func plain(_ value: Any?) -> Any? {
        guard let pair = value as? [Any], pair.count == 2, pair[0] is String else { return value }
        return pair[1]
    }
}

/// The last good positions, kept on disk. Asks NASA only while satellites are on, and says nothing when that fails.
@MainActor
final class SatelliteStore {
    static var defaultFile: URL { .applicationSupportDirectory.appending(path: "SeaSaltBackground/satellites.json") }
    /// Asked for again with half a day left, because the center is down for maintenance one day a month.
    static let spare = 12 * 3_600.0
    /// After a failure: with positions still here, and without.
    static let retry = 3_600.0, retryEmpty = 900.0

    private let file: URL
    private let fetch: @Sendable (Date) async throws -> Data
    private var task: Task<Void, Never>?
    /// Set when the center asks for fewer requests.
    private var quietUntil: Date?
    private(set) var tracks: [SatelliteTrack] = [] {
        didSet { if tracks != oldValue { onChange() } }
    }
    var onChange: () -> Void = {}

    init(file: URL? = nil, fetch: @escaping @Sendable (Date) async throws -> Data = { try await SatelliteFeed.fetch(now: $0) }) {
        self.file = file ?? Self.defaultFile
        self.fetch = fetch
    }

    func run(_ on: Bool) {
        guard on != (task != nil) else { return }
        task?.cancel()
        task = nil
        guard on else { return }
        task = Task { [weak self] in
            await self?.load()
            while !Task.isCancelled {
                guard let wait = await self?.refresh() else { return }
                // This clock goes on while the Mac sleeps.
                try? await Task.sleep(for: .seconds(wait), clock: .continuous)
            }
        }
    }

    func load() async {
        guard tracks.isEmpty else { return }
        let file = file
        if let kept = await Task.detached(operation: { try? SatelliteFeed.decode(Data(contentsOf: file)) }).value, !Task.isCancelled { tracks = kept }
    }

    nonisolated private static func has(_ tracks: [SatelliteTrack], at now: Date) -> Bool { tracks.contains { $0.place(at: now.timeIntervalSince1970) != nil } }

    /// Seconds until the positions here are to be asked for again. 0 without any for now, and never under an hour after they came.
    private func freshFor(_ now: Date) -> Double {
        guard Self.has(tracks, at: now), let first = tracks.map({ $0.times[0] }).min(), let last = tracks.map({ $0.times.last! }).max() else { return 0 }
        return max(max(last - Self.spare, first + SatelliteFeed.before + Self.retry) - now.timeIntervalSince1970, 0)
    }

    /// Once a day. A failure keeps what is here. Returns the seconds to wait before the next.
    func refresh(now: Date = .now) async -> Double {
        let fresh = freshFor(now)
        if fresh > 0 { return fresh }
        if let quietUntil, now < quietUntil { return quietUntil.timeIntervalSince(now) }
        let file = file, fetch = fetch
        let work = Task.detached { () throws -> [SatelliteTrack]? in
            let data = try await fetch(now), new = try SatelliteFeed.decode(data)
            guard !Task.isCancelled, Self.has(new, at: now) else { return nil }
            try? data.write(to: file, options: .atomic)
            return new
        }
        let result = await withTaskCancellationHandler { await work.result } onCancel: { work.cancel() }
        if case .failure(let busy as SatelliteFeed.Busy) = result {
            quietUntil = now + busy.seconds
            return busy.seconds
        }
        if case .success(let new?) = result, !Task.isCancelled {
            tracks = new
            return max(freshFor(now), 60)
        }
        return Self.has(tracks, at: now) ? Self.retry : Self.retryEmpty
    }
}
