import Foundation
import simd

/// A natural event as NASA's EONET lists it: its source's name, and the places and dates of its reports. A report, not model output.
struct NaturalEvent: Equatable, Sendable {
    /// In the order they are chosen. Dust storms are left out: EONET has listed none since 2018.
    enum Kind: Int, Sendable { case storm, fire }

    struct Fix: Equatable, Sendable {
        /// Seconds since 1970.
        let time: Double
        /// A point on a globe of radius 1: x at 90°E, y at the North Pole, z at 0°E.
        let place: SIMD3<Double>
        /// As reported with this fix: a storm's wind in knots, or a fire's area in hectares. Nil when the report gives none.
        var size: Double? = nil
    }

    /// Reports that follow each other. Nothing is known before the first or after the last.
    struct Span: Equatable, Sendable {
        let start: Double, end: Double
        let fixes: [Fix]
    }

    let id: String
    let name: String
    let kind: Kind
    /// The largest burned area reported, to choose between fires.
    let hectares: Double
    let spans: [Span]
    /// Who reported it, as EONET abbreviates them, such as GDACS.
    let sources: [String]

    static let day = 86_400.0
    /// A label comes and goes over this much of the data's time, always inside the time of the reports.
    static let fade = 3 * 3_600.0

    /// An event with only a date is on screen for a day. At the fastest speed that is too short to read.
    func isReadable(_ secondsPerDay: Double) -> Bool { kind == .storm || secondsPerDay >= 5 }

    static func point(latitude: Double, longitude: Double) -> SIMD3<Double> {
        let a = latitude * .pi / 180, o = longitude * .pi / 180
        return SIMD3(cos(a) * sin(o), sin(a), cos(a) * cos(o))
    }

    /// Knots of sustained wind from which a tropical cyclone is of hurricane strength.
    static let hurricane = 64.0
    /// Hectares from which a fire has the middle and the large mark.
    static let fireSizes = [10_000.0, 50_000]
    /// How much of a storm's track stays behind it.
    static let tail = 5 * day
    /// Reports further apart than this have a gap between them. The centers report a storm every 6 hours, as all 103 steps in EONET's reply of
    /// December 31, 2026 were, so one missing report leaves a gap, and the line is thin there.
    static let cadence = 9 * 3_600.0

    private func span(at time: Double) -> Span? { spans.first { $0.start <= time && time <= $0.end } }

    /// What the reports up to that time say of it, and nothing they do not say. Between two reports of a storm the earlier one counts.
    func mark(at time: Double) -> Mark {
        switch kind {
        case .storm:
            let fixes = span(at: time)?.fixes.filter { $0.time <= time } ?? []
            return .storm(fixes.last?.size.map { $0 >= Self.hurricane ? .hurricane : .below } ?? .unknown, isSouth: (fixes.last?.place.y ?? 0) < 0)
        case .fire:
            // Of all its reports so far, also those from before a day without one.
            return .fire(spans.flatMap(\.fixes).filter { $0.time <= time }.compactMap(\.size).max().map { area in Self.fireSizes.count { area >= $0 } })
        }
    }

    /// The storm's reported places up to that time, the newest first, and how old each is from 0 to 1.
    func track(at time: Double) -> [(place: SIMD3<Double>, age: Double)] {
        guard kind == .storm, let span = span(at: time) else { return [] }
        return span.fixes.filter { $0.time <= time && time - $0.time < Self.tail }.suffix(40).reversed().map { ($0.place, (time - $0.time) / Self.tail) }
    }

    /// The reported places that are at least this far apart on a globe of radius 1, counted from the first.
    func beads(apart: Double) -> [SIMD3<Double>] {
        spans.flatMap(\.fixes).reduce(into: []) { all, fix in if all.allSatisfy({ simd_distance($0, fix.place) >= apart }) { all.append(fix.place) } }
    }

    /// The track as a line: from each reported place to the next, along the great circle, and from the last to where the storm is shown.
    /// Never past that time. The path between two reports is not known. Across a gap, which is at most a day long, the storm is shown on the
    /// same straight path, and that part of the line is apart from the rest.
    func line(at time: Double, acrossGaps: Bool = false) -> [(from: SIMD3<Double>, to: SIMD3<Double>)] {
        guard kind == .storm, let i = spans.firstIndex(where: { $0.start <= time && time <= $0.end }), let now = place(at: time)?.point else { return [] }
        let fixes = spans[i].fixes, oldest = time - Self.tail
        return zip(fixes, fixes.dropFirst()).flatMap { a, b -> [(from: SIMD3<Double>, to: SIMD3<Double>)] in
            guard a.time < time, b.time > oldest, (b.time - a.time > Self.cadence) == acrossGaps else { return [] }
            // The end of the tail moves along the line, so that it never jumps.
            let from = a.time < oldest ? Self.between(a, b, oldest) : a.place, to = b.time > time ? now : b.place
            let n = max(Int(ceil(simd_distance(from, to) / 0.05)), 1), all = (0...n).map { i in simd_normalize(simd_mix(from, to, SIMD3(repeating: Double(i) / Double(n)))) }
            return zip(all, all.dropFirst()).map { ($0, $1) }
        }
    }
    /// On the great circle between two reports.
    private static func between(_ a: Fix, _ b: Fix, _ time: Double) -> SIMD3<Double> {
        let t = (time - a.time) / (b.time - a.time)
        return simd_normalize(a.place * (1 - t) + b.place * t)
    }

    /// The kind and the name of a title such as "Tropical Cyclone Jenna" or "Wildfire in Ghana". The words are the source's own.
    var words: (kind: String, name: String) {
        let kinds = kind == .storm
            ? ["Post-Tropical Cyclone", "Potential Tropical Cyclone", "Tropical Cyclone", "Subtropical Storm", "Tropical Storm", "Tropical Depression", "Super Typhoon", "Typhoon", "Hurricane", "Cyclone", "Severe Storm"]
            : ["Prescribed Fire", "Wildfire in", "Wildfire"]
        for kind in kinds where name.hasPrefix(kind + " ") {
            return ((kind.hasSuffix(" in") ? String(kind.dropLast(3)) : kind).uppercased(), String(name.dropFirst(kind.count + 1)))
        }
        // Without one, EONET's own category.
        return (kind == .storm ? "SEVERE STORM" : "WILDFIRE", name)
    }

    /// On one line or two, as even as they can be, and shorter where that is too little: by whole places, then by words.
    static func fold(_ name: String, to most: CGFloat, width: (String) -> CGFloat) -> [String] {
        func folded(_ text: String) -> [String]? {
            if width(text) <= most { return [text] }
            let cuts = text.indices.filter { text[$0] == " " }.map { [String(text[..<$0]), String(text[text.index(after: $0)...])] }.filter { $0.allSatisfy { width($0) <= most } }
            // After a comma where it can.
            return (cuts.filter { $0[0].hasSuffix(",") } + cuts).first { pair in
                let rivals = cuts.filter { $0[0].hasSuffix(",") == pair[0].hasSuffix(",") }
                return rivals.allSatisfy { max(width(pair[0]), width(pair[1])) <= max(width($0[0]), width($0[1])) }
            }
        }
        if let whole = folded(name) { return whole }
        for mark in [",", " "] as [Character] {
            var rest = name[...]
            while let cut = rest.lastIndex(of: mark) {
                rest = rest[..<cut]
                if let short = folded(rest.trimmingCharacters(in: [" ", ",", "…"]) + "…") { return short }
            }
        }
        var rest = name
        while !rest.isEmpty, width(rest + "…") > most { rest.removeLast() }
        return [rest + "…"]
    }

    /// Where the event is reported to be, and how strongly to show it. Nil at any time without a report.
    func place(at time: Double) -> (point: SIMD3<Double>, strength: Double)? {
        guard let span = span(at: time) else { return nil }
        let strength = min(min(time - span.start, span.end - time) / Self.fade, 1)
        let i = max((span.fixes.firstIndex { $0.time > time } ?? span.fixes.count) - 1, 0), a = span.fixes[i]
        guard kind == .storm, i + 1 < span.fixes.count else { return (a.place, strength) }
        return (Self.between(a, span.fixes[i + 1], time), strength)
    }

    /// A storm moves along its reports where they are at most a day apart. A fire has a date and a place only,
    /// so it is shown on that date.
    static func spans(_ kind: Kind, _ fixes: [Fix]) -> [Span] {
        var groups: [[Fix]] = []
        for fix in fixes.sorted(by: { $0.time < $1.time }) {
            let time = kind == .storm ? fix.time : (fix.time / day).rounded(.down) * day
            var fix = Fix(time: time, place: fix.place, size: fix.size)
            guard let last = groups.last?.last else { groups.append([fix]); continue }
            if fix.time == last.time {
                if kind == .fire { fix.size = [last.size, fix.size].compactMap { $0 }.max() }
                groups[groups.count - 1][groups[groups.count - 1].count - 1] = fix
            } else if fix.time - last.time <= day, kind != .storm || (fix.place * last.place).sum() > 0.9 {
                // More than 25° in a day is not a storm's movement but a mistake.
                groups[groups.count - 1].append(fix)
            } else {
                groups.append([fix])
            }
        }
        if kind == .storm { groups.removeAll { $0.count < 2 } }
        return groups.map { Span(start: $0[0].time, end: $0.last!.time + (kind == .storm ? 0 : day), fixes: $0) }
    }
}

extension Species {
    /// What can explain something seen in this layer.
    var events: Set<NaturalEvent.Kind> {
        switch self {
        case .salt, .vapor, .rain, .observedRain, .clouds: [.storm]
        case .carbon, .carbonMonoxide: [.fire]
        case .allAerosols: [.storm, .fire]
        // Its volcanic part is an average of past years, so an eruption does not explain it.
        case .dust, .sulfateNitrate, .ozone: []
        }
    }
}

/// NASA's Earth Observatory Natural Event Tracker, https://eonet.gsfc.nasa.gov/docs/v3. No key.
enum EventFeed {
    /// The loop is 30 days, and its newest field may be a day or two old.
    static let address = "https://eonet.gsfc.nasa.gov/api/v3/events?status=all&days=33&category=severeStorms,wildfires"
    /// The reply was 0.2 MB on December 31, 2026.
    static let largest = 4_000_000
    /// GDACS lists fires from 5,000 hectares. Smaller ones, often planned burns, are too small to explain a field of 17-mile cells.
    static let smallestFire = 5_000.0
    static let longestName = 60

    private struct Reply: Decodable { let events: [Lossy<Item>] }
    /// One bad entry must not lose the rest.
    private struct Lossy<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) { value = try? T(from: decoder) }
    }
    private struct Item: Decodable {
        struct Tag: Decodable { let id: String }
        struct Source: Decodable { let id: String?, url: String? }
        struct Geometry: Decodable { let date: String, type: String, coordinates: [Double], magnitudeValue: Double?, magnitudeUnit: String? }
        let id: String, title: String, categories: [Tag], sources: [Lossy<Source>]?, geometry: [Lossy<Geometry>]
    }

    /// Entries without a usable name, place or date are left out. A reply with none at all is refused.
    static func decode(_ data: Data, now: Date = .now) throws -> [NaturalEvent] {
        guard data.count <= largest, let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw FeedError.badReply("The list of events could not be read") }
        var seen: Set<String> = []
        let events = reply.events.prefix(5_000).compactMap { entry -> NaturalEvent? in
            guard let item = entry.value else { return nil }
            let kinds = item.categories.compactMap { ["severeStorms": NaturalEvent.Kind.storm, "wildfires": .fire][$0.id] }
            guard let kind = kinds.first, let name = name(item.title, sources: item.sources?.compactMap { $0.value?.url } ?? []), !seen.contains(item.id) else { return nil }
            var hectares = 0.0
            let fixes = item.geometry.prefix(1_000).compactMap { entry -> NaturalEvent.Fix? in
                guard let g = entry.value, g.type == "Point", g.coordinates.count >= 2, let date = try? Date(g.date, strategy: .iso8601), date <= now else { return nil }
                let (longitude, latitude) = (g.coordinates[0], g.coordinates[1])
                guard abs(longitude) <= 180, abs(latitude) <= 90 else { return nil }
                // A unit that is not known here is no report of a size.
                let units = kind == .storm ? ["kts": 1] : ["hectare": 1, "acres": 0.404686]
                let size = g.magnitudeValue.flatMap { value in g.magnitudeUnit.flatMap { units[$0] }.map { value * $0 } }.flatMap { $0 > 0 ? $0 : nil }
                if kind == .fire { hectares = max(hectares, size ?? 0) }
                return .init(time: date.timeIntervalSince1970, place: NaturalEvent.point(latitude: latitude, longitude: longitude), size: size)
            }
            let spans = NaturalEvent.spans(kind, fixes)
            guard !spans.isEmpty, kind != .fire || hectares >= smallestFire else { return nil }
            seen.insert(item.id)
            return NaturalEvent(id: item.id, name: name, kind: kind, hectares: hectares, spans: spans,
                                sources: item.sources?.compactMap { $0.value?.id }.filter { $0.wholeMatch(of: /[A-Za-z0-9_]{1,12}/) != nil } ?? [])
        }
        guard !events.isEmpty else { throw FeedError.badReply("The list of events was empty") }
        return events.sorted { ($0.kind.rawValue, -$0.hectares, $0.id) < ($1.kind.rawValue, -$1.hectares, $1.id) }
    }

    /// The source's own name, without the case number that GDACS adds to it.
    private static func name(_ title: String, sources: [String]) -> String? {
        var name = title
        for (code, sign) in [("&#039;", "'"), ("&#39;", "'"), ("&quot;", "\""), ("&amp;", "&")] { name = name.replacingOccurrences(of: code, with: sign) }
        name = name.components(separatedBy: .controlCharacters).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        if let number = name.split(separator: " ").last, number.allSatisfy(\.isNumber), sources.contains(where: { $0.hasSuffix("eventid=" + number) }) {
            name = String(name.dropLast(number.count)).trimmingCharacters(in: .whitespaces)
        }
        guard !name.isEmpty else { return nil }
        guard name.count > longestName else { return name }
        // Ends after a whole place where it can.
        let start = name.prefix(longestName - 1)
        return (start.lastIndex(of: ",").map { start[..<$0] } ?? start).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Names those who reported the events, the most frequent first. The best wording that fits, where names count for more than the other words.
    static func credit(_ events: [NaturalEvent], fits: (String) -> Bool) -> String {
        let counts = events.flatMap(\.sources).reduce(into: [:]) { $0[$1, default: 0] += 1 }
        let names = counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
        for shown in stride(from: min(names.count, 3), to: 0, by: -1) {
            let more = names.count - shown, who = "Events: " + names.prefix(shown).joined(separator: ", ") + (more > 0 ? " and \(more) more" : "")
            if let words = ["\(who) via NASA EONET, approximate", "\(who), NASA EONET, approximate", "\(who) via NASA EONET"].first(where: fits) { return words }
        }
        return "Events: NASA EONET reports, approximate"
    }

    static func fetch() async throws -> Data {
        let (bytes, response) = try await NASAFeed.session.bytes(for: URLRequest(url: URL(string: address)!, timeoutInterval: 60))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw FeedError.badReply("The event server returned an error") }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            // The server gives no length, so stop as it arrives.
            if data.count > largest { throw FeedError.badReply("The list of events is too long") }
        }
        return data
    }
}

/// The last good list, kept on disk. Asks NASA only while events are on, and says nothing when that fails.
@MainActor
final class EventStore: OverlayStore {
    static var defaultFile: URL { .applicationSupportDirectory.appending(path: "SeaSaltBackground/events.json") }
    private static let age = 6 * 3_600.0

    private let file: URL
    private let fetch: @Sendable () async throws -> Data
    private var task: Task<Void, Never>?
    private(set) var events: [NaturalEvent] = [] {
        didSet { if events != oldValue { onChange() } }
    }
    var onChange: () -> Void = {}

    init(file: URL? = nil, fetch: @escaping @Sendable () async throws -> Data = { try await EventFeed.fetch() }) {
        self.file = file ?? Self.defaultFile
        self.fetch = fetch
    }

    func run(_ on: Bool) {
        task?.cancel()
        task = nil
        guard on else { return }
        task = Task { [weak self] in
            await self?.load()
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(3_600))
            }
        }
    }

    func load() async {
        guard events.isEmpty else { return }
        let file = file
        if let kept = await Task.detached(operation: { try? EventFeed.decode(Data(contentsOf: file)) }).value, !Task.isCancelled { events = kept }
    }

    /// Four times a day. A failure keeps the last list and is tried again in an hour.
    func refresh(now: Date = .now) async {
        let written = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        if !events.isEmpty, let written, (0..<Self.age).contains(now.timeIntervalSince(written)) { return }
        let file = file, fetch = fetch
        let work = Task.detached { () -> [NaturalEvent]? in
            guard let data = try? await fetch(), let events = try? EventFeed.decode(data), !Task.isCancelled else { return nil }
            try? data.write(to: file, options: .atomic)
            return events
        }
        let new = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        if let new, !Task.isCancelled { events = new }
    }

    /// Whether there is anything to show. Unknown, so true, until a first list is here.
    func has(_ layers: [Species], in window: FieldWindow?, secondsPerDay: Double = 8) -> Bool {
        guard !events.isEmpty else { return true }
        let kinds = layers.reduce(into: Set()) { $0.formUnion($1.events) }
        guard let window else { return false }
        let start = window.oldest.date.timeIntervalSince1970, end = window.last.date.timeIntervalSince1970
        return events.contains { kinds.contains($0.kind) && $0.isReadable(secondsPerDay) && $0.spans.contains { $0.end > start && $0.start < end } }
    }
}
