import Foundation

/// A scientific satellite, and what there is a source for about it. From the file made by tools/satellites.py.
struct Satellite: Decodable, Sendable {
    /// Low orbits are drawn at their height. The others are too far out for that, and are drawn at the point beneath them.
    enum Orbit: String, Decodable { case low, high }

    /// Its name at the Satellite Situation Center, its name, and the one on the globe.
    let id: String, name: String, short: String
    let mission: String?, family: String?
    let operators: [String]
    /// As 2017-11-18.
    let launched: String?, launchSource: URL?
    let isEarthScience: Bool
    /// Nil away from the Earth, and then where it is.
    let orbit: Orbit?, `where`: String?
    /// What it is for, in one sentence.
    let card: String
    /// Only where the source says something other than that it works.
    let status: String?
    /// Whether NASA lists it, by name, series or constellation, among what GEOS-FP takes in, and it still works:
    /// GEOS FP File Specification 2.0, "Observing System" (version 5.43.0).
    let feeds: Bool
    let source: URL

    /// Every one in the file. Those around the Earth come first, in the order in which they get their names and their turns.
    static let table: [Satellite] = {
        let file = Bundle.main.url(forResource: "satellites", withExtension: "json") ?? URL(filePath: "Resources/satellites.json")
        return (try? JSONDecoder().decode([Satellite].self, from: Data(contentsOf: file))) ?? []
    }()
    static let all = table.filter { $0.orbit != nil }
    // Apart, because two closures in one declaration became the same one (Swift 6.4.4).
    static let away = table.filter { $0.orbit == nil }

    /// The status up to its details: "Past mission".
    var shortStatus: String? {
        status.map { words in
            let first = words.prefix { $0 != "(" && $0 != ";" }.trimmingCharacters(in: .whitespaces)
            return first.prefix(1).uppercased() + first.dropFirst()
        }
    }
    /// "18 Nov 2017"
    var launchDay: String? { launched.flatMap { try? Date($0 + "T00:00:00Z", strategy: .iso8601) }.map(Self.dayFormat.string) }
    private static let dayFormat = ModelStep.format("d MMM yyyy")
}

/// What is said about one satellite and where it is.
struct SatelliteCard {
    let satellite: Satellite, place: String

    /// The place is as in a SatelliteTrack.
    init(_ satellite: Satellite, at place: SIMD3<Double>) {
        self.satellite = satellite
        self.place = "\(satellite.orbit == .low ? "Low" : "High") orbit, \(Self.place(place))"
    }

    /// Its name and mission, who runs it and since when, what it is for, where it is, and how that is known. A fact without a source is left out.
    /// Where there are fewer lines than it takes, whole facts are left out, never that a satellite is not simply at work. The layers measure the words.
    @MainActor func lines(name: TextLine, text: TextLine, width: CGFloat, most: Int = Layout.cardLines - 1) -> [String] {
        func first(_ choices: [String], _ line: TextLine) -> String { choices.first { line.width(of: $0) <= width } ?? choices.last! }
        // Only where it says more than the name does.
        let mission = satellite.mission?.replacing(#/ \(.*\)/#, with: "").trimmingCharacters(in: .whitespaces)
        let title = first((mission.map { satellite.name.contains($0) ? [] : ["\(satellite.name), \($0)"] } ?? []) + [satellite.name], name)
        let all = satellite.operators, launch = satellite.launchDay.map { "Launched \($0)" }
        let owners = [all.joined(separator: ", ")] + (1..<max(all.count, 1)).reversed().map { "\(all.prefix($0).joined(separator: ", ")) and \(all.count - $0) more" }
        let since = first(owners.map { [$0, launch ?? ""].filter { !$0.isEmpty }.joined(separator: ". ") }, text)
        let last = [satellite.shortStatus, "Position: NASA SSCWeb"].compactMap { $0 }.joined(separator: ". ")
        let facts = [[title], since.isEmpty ? [] : [since], text.broken(satellite.card, to: width), [place], [last]]
        var kept: Set<Int> = [], room = most
        for i in satellite.status == nil ? [0, 1, 2, 3, 4] : [0, 4, 1, 2, 3] where facts[i].count <= room {
            kept.insert(i)
            room -= facts[i].count
        }
        return kept.sorted().flatMap { facts[$0] }
    }

    /// "824 km up, over 12° N, 44° W". The height is above the Earth's ellipsoid.
    static func place(_ p: SIMD3<Double>) -> String {
        let distance = (p * p).sum().squareRoot(), up = p.y / distance, latitude = asin(up), (a, b) = (6_378.137, 6_356.752)
        let ground = a * b / ((b * cos(latitude)) * (b * cos(latitude)) + (a * up) * (a * up)).squareRoot()
        func degrees(_ value: Double, _ names: (String, String)) -> String {
            let whole = Int(abs(value).rounded())
            return whole == 0 || whole == 180 ? "\(whole)°" : "\(whole)° \(value > 0 ? names.0 : names.1)"
        }
        let height = Int((distance * SatelliteTrack.earth - ground).rounded())
        return "\(height.formatted(.number.locale(Locale(identifier: "en_US")))) km up, over \(degrees(latitude * 180 / .pi, ("N", "S"))), \(degrees(atan2(p.x, p.z) * 180 / .pi, ("E", "W")))"
    }
}

/// Where one satellite is, a point every few minutes. Nothing is known before the first point or after the last.
struct SatelliteTrack: Equatable, Sendable, Codable {
    /// The mean radius of the Earth, in km.
    static let earth = 6_371.0

    let id: String
    /// Seconds since 1970, rising.
    let times: [Double]
    /// As NaturalEvent.point, but above a globe of radius 1.
    let places: [SIMD3<Double>]
    /// Points farther apart than this have a gap between them: half as much again as the usual step.
    let longest: Double

    init(id: String, times: [Double], places: [SIMD3<Double>]) {
        (self.id, self.times, self.places) = (id, times, places)
        longest = 1.5 * (zip(times.dropFirst(), times).map { $0 - $1 }.min() ?? 0)
    }

    /// What a track read from disk must be: two points or more, in order, each above the ground and no farther out than those read.
    var isSound: Bool {
        times.count > 1 && places.count == times.count && times.allSatisfy(\.isFinite) && zip(times, times.dropFirst()).allSatisfy(<)
            && places.allSatisfy { (1...61).contains(($0 * $0).sum().squareRoot()) }
    }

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
        guard times[high] - times[low] <= longest else { return nil }
        let t = (time - times[low]) / (times[high] - times[low])
        func length(_ p: SIMD3<Double>) -> Double { (p * p).sum().squareRoot() }
        // By angle, so that it moves evenly between points minutes apart.
        let (ra, rb) = (length(a), length(b)), angle = acos(min(max((a * b).sum() / (ra * rb), -1), 1))
        let p = angle < 1e-6 ? a / ra : (a / ra * sin((1 - t) * angle) + b / rb * sin(t * angle)) / sin(angle)
        return p * (ra * (1 - t) + rb * t)
    }
}

/// NASA's Satellite Situation Center, https://sscweb.gsfc.nasa.gov/WebServices/REST/. No key.
enum SatelliteFeed {
    /// The center asks for fewer requests, and says for how many seconds.
    struct Busy: Error { let seconds: Double }
    /// What to ask for in one request: some satellites, one in so many of their points, and until when.
    struct Batch: Equatable, Sendable { let ids: [String], every: Int, end: Date }

    /// Around now: enough before it for the trails, and a little more than a day after it.
    static let before = 600.0, after = 28 * 3_600.0
    /// Of the center's points, mostly one a minute: one in so many, and how many satellites to a request.
    /// At 2 minutes the arc between the points of a low orbit is within 3 km of the points left out.
    private static let low = (every: 2, count: 10), high = (every: 4, count: 12)
    static let largest = 20_000_000, largestList = 2_000_000
    private static let base = "https://sscweb.gsfc.nasa.gov/WS/sscr/2/"

    static func batches(_ ends: [String: Date], now: Date) -> [Batch] {
        var out: [Batch] = []
        for (orbit, size) in [(Satellite.Orbit.low, low), (.high, high)] {
            // Nothing is asked for past the end of the center's own list.
            let wanted = Satellite.all.filter { $0.orbit == orbit }.compactMap { one in ends[one.id].map { (id: one.id, end: min($0, now + after)) } }
            for end in Set(wanted.map(\.end)).sorted(by: >) {
                let ids = wanted.filter { $0.end == end }.map(\.id)
                for start in stride(from: 0, to: ids.count, by: size.count) { out.append(Batch(ids: Array(ids[start..<min(start + size.count, ids.count)]), every: size.every, end: end)) }
            }
        }
        return out
    }

    static let listAddress = base + "observatories"
    static func address(_ batch: Batch, now: Date) -> String {
        let times = [now - before, batch.end].map(timeFormat.string).joined(separator: ",")
        return base + "locations/\(batch.ids.joined(separator: ","))/\(times)/geo/?resolutionFactor=\(batch.every)"
    }
    private static let timeFormat = ModelStep.format("yyyyMMdd'T'HHmmss'Z'")
    private static let headerFormat = ModelStep.format("EEE, d MMM yyyy HH:mm:ss 'GMT'")

    /// The session asks for a compressed reply by itself.
    static func fetch(_ address: String, now: Date, session: URLSession = NASAFeed.session) async throws -> Data {
        var request = URLRequest(url: URL(string: address)!, timeoutInterval: 60)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request), http = response as? HTTPURLResponse
        defer { bytes.task.cancel() }
        if http?.statusCode == 429 || http?.statusCode == 503, let wait = http?.value(forHTTPHeaderField: "Retry-After") {
            // A number of seconds or a date. A mistake there must not end the layer for good.
            if let seconds = Double(wait) ?? headerFormat.date(from: wait)?.timeIntervalSince(now), seconds.isFinite { throw Busy(seconds: min(max(seconds, 60), 7 * 86_400)) }
        }
        guard http?.statusCode == 200 else { throw FeedError.badReply("The satellite server returned an error") }
        let most = address == listAddress ? largestList : largest
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            // Stopped as it arrives, so that a reply without end is not held.
            if data.count > most { throw FeedError.badReply("The satellite server's reply is too long") }
        }
        return data
    }

    /// Those of ours that the center has positions of for now, and until when.
    static func ends(_ data: Data, now: Date) throws -> [String: Date] {
        guard data.count <= largest, let root = try? JSONSerialization.jsonObject(with: data), let list = plain((plain(root) as? [String: Any])?["Observatory"]) as? [Any]
        else { throw FeedError.badReply("The list of satellites could not be read") }
        var out: [String: Date] = [:]
        for entry in list {
            guard let one = plain(entry) as? [String: Any], let id = one["Id"] as? String, Satellite.all.contains(where: { $0.id == id }),
                  let start = date(one["StartTime"]), let end = date(one["EndTime"]), start <= now, now < end else { continue }
            out[id] = end
        }
        guard !out.isEmpty else { throw FeedError.badReply("The list had none of the satellites") }
        return out
    }

    /// Satellites that were not asked for, and satellites and points that cannot be right, are left out. A reply with none at all is refused.
    static func decode(_ data: Data, of asked: [String]? = nil) throws -> [SatelliteTrack] {
        guard data.count <= largest, let root = try? JSONSerialization.jsonObject(with: data), let reply = plain(root) as? [String: Any],
              let result = plain(reply["Result"]) as? [String: Any], let list = plain(result["Data"]) as? [Any] else { throw FeedError.badReply("The satellites could not be read") }
        var seen: Set<String> = []
        let tracks = list.compactMap { entry -> SatelliteTrack? in
            guard let one = plain(entry) as? [String: Any], let id = one["Id"] as? String, let satellite = Satellite.all.first(where: { $0.id == id }), !seen.contains(id), asked?.contains(id) != false,
                  let times = plain(one["Time"]) as? [Any], let systems = plain(one["Coordinates"]) as? [Any],
                  let at = systems.lazy.compactMap({ plain($0) as? [String: Any] }).first(where: { $0["CoordinateSystem"] as? String == "GEO" }),
                  let x = plain(at["X"]) as? [Double], let y = plain(at["Y"]) as? [Double], let z = plain(at["Z"]) as? [Double],
                  x.count == times.count, y.count == times.count, z.count == times.count else { return nil }
            var when: [Double] = [], places: [SIMD3<Double>] = []
            // To the edge of what still goes around the Earth and not around the Sun.
            let heights = satellite.orbit == .low ? 1.02...1.4 : 1.02...60
            for (i, time) in times.enumerated() {
                // X is at 0°E, Y at 90°E and Z at the North Pole.
                let p = SIMD3(y[i], z[i], x[i]) / SatelliteTrack.earth, distance = (p * p).sum().squareRoot()
                guard let seconds = date(time)?.timeIntervalSince1970, heights.contains(distance), seconds > when.last ?? -.infinity else { continue }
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
    private static func date(_ value: Any?) -> Date? { (plain(value) as? String).flatMap { try? Date($0, strategy: format) } }

    /// Every value comes as a pair, the name of its Java class and then the value.
    private static func plain(_ value: Any?) -> Any? {
        guard let pair = value as? [Any], pair.count == 2, pair[0] is String else { return value }
        return pair[1]
    }
}

/// The last good positions, kept on disk. Asks NASA only while satellites are on.
@MainActor
final class SatelliteStore: OverlayStore {
    static var defaultFile: URL { .applicationSupportDirectory.appending(path: "SeaSaltBackground/satellites.plist") }
    /// Asked for again with half a day left, because the center is down for maintenance on one day a month.
    static let spare = 12 * 3_600.0
    /// After a failure: with positions still here, and without.
    static let retry = 3_600.0, retryEmpty = 900.0

    /// What is on disk. Due is when to ask again.
    struct Kept: Codable, Equatable { var due = Date.distantPast, tracks: [SatelliteTrack] = [] }

    private let file: URL
    private let fetch: @Sendable (String, Date) async throws -> Data
    private var task: Task<Void, Never>?
    /// No request before this, whatever the switch does and whatever positions there are.
    private var notBefore: Date?
    private var kept = Kept() {
        didSet { if kept.tracks != oldValue.tracks { onChange() } }
    }
    var tracks: [SatelliteTrack] { kept.tracks }
    /// Until the first answer, nothing is said about positions that are missing.
    private(set) var hasAnswer = false {
        didSet { if hasAnswer != oldValue { onChange() } }
    }
    var onChange: () -> Void = {}
    /// Whether the last request failed with nothing back from the center.
    private(set) var isUnanswered = false {
        didSet { if isUnanswered != oldValue { onChange() } }
    }

    /// Fetch is given an address and the time.
    init(file: URL? = nil, fetch: @escaping @Sendable (String, Date) async throws -> Data = { try await SatelliteFeed.fetch($0, now: $1) }) {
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
        if let old = await Task.detached(operation: { try? PropertyListDecoder().decode(Kept.self, from: Data(contentsOf: file)) }).value, !Task.isCancelled,
           old.tracks.allSatisfy(\.isSound), Set(old.tracks.map(\.id)).count == old.tracks.count { kept = old }
    }

    func has(at now: Date) -> Bool { tracks.contains { $0.place(at: now.timeIntervalSince1970) != nil } }

    /// Seconds until the positions are to be asked for again. 0 without any for now.
    private func freshFor(_ now: Date) -> Double {
        has(at: now) ? min(max(kept.due.timeIntervalSince(now), 0), SatelliteFeed.after) : 0
    }

    /// One request after the other: the center's list of satellites, then their positions. What a failure leaves out is asked for an hour later,
    /// and keeps the positions it had. Returns the seconds to wait before the next.
    func refresh(now: Date = .now) async -> Double {
        let fresh = freshFor(now)
        if fresh > 0 { return fresh }
        if let notBefore, now < notBefore { return notBefore.timeIntervalSince(now) }
        // A request that the switch cuts off counts as one.
        notBefore = now + Self.retryEmpty
        let fetch = fetch, until = now + (SatelliteFeed.after - Self.spare)
        // Those that a try before this one already brought, and that last past the next check.
        let here = Set(tracks.filter { $0.times.last! > until.timeIntervalSince1970 && $0.place(at: now.timeIntervalSince1970) != nil }.map(\.id))
        let work = Task.detached { () -> (new: [SatelliteTrack], problem: Error?) in
            var new: [SatelliteTrack] = []
            do {
                let ends = try SatelliteFeed.ends(await fetch(SatelliteFeed.listAddress, now), now: now).filter { !here.contains($0.key) }
                for batch in SatelliteFeed.batches(ends, now: now) {
                    try Task.checkCancellation()
                    new += try SatelliteFeed.decode(await fetch(SatelliteFeed.address(batch, now: now), now), of: batch.ids).filter { $0.place(at: now.timeIntervalSince1970) != nil }
                }
                return (new, nil)
            } catch { return (new, error) }
        }
        let (new, problem) = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard !Task.isCancelled else { return Self.retry }
        let ids = Set(new.map(\.id))
        var next = kept
        // Those that are over go, so that one the center drops does not stay in the file.
        next.tracks = tracks.filter { !ids.contains($0.id) && $0.times.last! > now.timeIntervalSince1970 } + new
        var wait = Self.retry
        if problem == nil, next.tracks.contains(where: { $0.place(at: now.timeIntervalSince1970) != nil }) {
            wait = SatelliteFeed.after - Self.spare
            // One that the center left out and that runs out before then brings one check an hour ahead of its end.
            let left = next.tracks.filter { !ids.contains($0.id) }.map { $0.times.last! - now.timeIntervalSince1970 }.filter { $0 > Self.retry && $0 < wait }.min()
            if let left { wait = max(left - Self.retry, Self.retry) }
        }
        if let busy = problem as? SatelliteFeed.Busy { wait = busy.seconds }
        next.due = now + wait
        kept = next
        isUnanswered = problem.map { !($0 is FeedError || $0 is SatelliteFeed.Busy) } ?? false
        hasAnswer = true
        let isEmpty = !has(at: now)
        let pause = isEmpty && !(problem is SatelliteFeed.Busy) ? Self.retryEmpty : wait
        notBefore = now + pause
        if !new.isEmpty || problem == nil {
            let file = file
            await Task.detached {
                let coder = PropertyListEncoder()
                coder.outputFormat = .binary
                try? coder.encode(next).write(to: file, options: .atomic)
            }.value
        }
        return pause
    }
}
