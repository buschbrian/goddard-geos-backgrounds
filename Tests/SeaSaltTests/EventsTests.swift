import AppKit
import SaltCore
import Testing
@testable import SeaSaltBackground

private let newest = ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-31T07:30:00Z")!)!
private let window = FieldWindow(newest: newest)
private func seconds(_ text: String) -> Double { ISO8601DateFormatter().date(from: text)!.timeIntervalSince1970 }
private func phase(_ text: String) -> Double { (seconds(text) - window.oldest.date.timeIntervalSince1970) / Double(window.intervals * ModelStep.seconds) }
private func moment(_ species: Species, _ at: String, longitude: Double, opacity: Double = 1) -> Engine.Moment {
    Engine.Moment(species: species, phase: phase(at), window: window, longitude: longitude, saltOpacity: opacity)
}

/// One entry as EONET sends it. Reports are a date, a longitude and a latitude.
private func entry(_ id: String, _ title: String, _ category: String, _ reports: [(String, Double, Double)], hectares: Double = 6_000, source: String = "https://example.org/", from: String = "x") -> String {
    let geometry = reports.map { #"{"magnitudeValue": \#(hectares), "magnitudeUnit": "hectare", "date": "\#($0.0)", "type": "Point", "coordinates": [\#($0.1), \#($0.2)]}"# }
    return #"{"id": "\#(id)", "title": "\#(title)", "categories": [{"id": "\#(category)", "title": "x"}], "sources": [{"id": "\#(from)", "url": "\#(source)"}], "geometry": [\#(geometry.joined(separator: ","))]}"#
}
private func read(_ entries: [String]) throws -> [NaturalEvent] {
    try EventFeed.decode(Data("{\"events\": [\(entries.joined(separator: ","))]}".utf8), now: ISO8601DateFormatter().date(from: "2026-12-31T20:00:00Z")!)
}
private let size = CGSize(width: 1200, height: 1200)
private let layout = Layout(size: size, free: CGRect(origin: .zero, size: size))
@MainActor private func names(_ events: [NaturalEvent], _ tilt: Tilt = .equator, theme: Theme = .night) -> EventsLayer {
    let layer = EventsLayer(pixelsPerPoint: layout.zoom, look: Style(theme: theme, tilt: tilt))
    layer.events = events
    layout.cover(layer, size: size)
    layer.place(layout)
    return layer
}

/// A field with one cell above 0 is drawn by the shader. The ring must be on it.
@MainActor @Test func aRingIsExactlyOnItsPlace() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let at = "2026-12-20T13:30:00Z", step = ModelStep(date: ISO8601DateFormatter().date(from: at)!)!
    for (tilt, places) in [(Tilt.south, [(-10.0, -165.0), (-45, -120), (30, 170)]), (.north, [(40, -165), (-5, -110), (60, 150)]), (.arctic, [(80, 20)])] {
        for (latitude, longitude) in places {
            // A new one each time, since it keeps a field by its date.
            let painter = try Painter(earth: URL(filePath: "Resources/black-marble-2016.jpg"), widestGlobe: 1200, format: .bgra8Unorm)
            painter.style = Style(globe: .dark, tilt: tilt)
            let store = try FieldStore(folder: folder.appending(path: "\(tilt) \(latitude)"))
            var cells = [Float16](repeating: 0, count: Int(SALT_CELLS))
            cells[Int((latitude + 90) / 0.25) * Int(SALT_COLUMNS) + Int((longitude + 180) / 0.3125)] = 0.25
            try store.save(cells.withUnsafeBytes { Data($0) }, for: step)
            var now = moment(.salt, at, longitude: -150)
            now.pair = (step, step, 0)
            func picture() -> Data { painter.snapshot(now, store: store, layout: layout, size: size, scale: 1, labels: nil)!.dataProvider!.data! as Data }
            let with = picture()
            now.saltOpacity = 0
            let without = picture()
            now.saltOpacity = 1
            var sum = 0.0, x = 0.0, y = 0.0
            for i in 0..<1_440_000 {
                let d = abs(Double(with[i * 4 + 1]) - Double(without[i * 4 + 1]))
                if d > 3 { sum += d; x += d * (Double(i % 1200) + 0.5); y += d * (1200 - Double(i / 1200) - 0.5) }
            }
            #expect(sum > 0)
            let layer = names(try read([entry("a", "X", "severeStorms", [("2026-12-20T07:30:00Z", longitude, latitude), ("2026-12-20T19:30:00Z", longitude, latitude)])]), tilt)
            layer.update(now, at: nil)
            let ring = try #require(layer.shown.first).anchor
            let off = hypot(ring.x * layout.zoom - x / sum, ring.y * layout.zoom - y / sum)
            #expect(off < 1.5, "\(tilt) \(latitude) \(longitude): \(off) px")
        }
    }
}

@Test func theFarSideIsNeverSeen() {
    let sight = Sight(center: .zero, radius: 100, longitude: 30, latitude: -14)
    let middle = sight.see(NaturalEvent.point(latitude: -14, longitude: 30))!
    #expect(hypot(middle.point.x, middle.point.y) < 1e-9 && abs(middle.facing - 1) < 1e-9)
    #expect(sight.see(NaturalEvent.point(latitude: 14, longitude: -150)) == nil)
    for latitude in stride(from: -90.0, through: 90, by: 3) {
        for longitude in stride(from: -180.0, to: 180, by: 3) {
            let p = NaturalEvent.point(latitude: latitude, longitude: longitude)
            if let seen = sight.see(p) {
                #expect(hypot(seen.point.x, seen.point.y) <= 100.0001 && (0...1.0001).contains(seen.facing))
                #expect(sight.see(-p) == nil)
            }
        }
    }
}

@Test func anEventIsShownOnlyWhenItWasReported() throws {
    let events = try read([
        entry("storm", "Tropical Cyclone A", "severeStorms", [("2026-12-20T00:00:00Z", 10, 0), ("2026-12-20T12:00:00Z", 14, 0), ("2026-12-22T00:00:00Z", 20, 0), ("2026-12-22T06:00:00Z", 22, 0)]),
        entry("fire", "Wildfire in B", "wildfires", [("2026-12-20T19:00:00Z", 30, 5)]),
        entry("once", "Tropical Cyclone C", "severeStorms", [("2026-12-20T00:00:00Z", 10, 0)]),
        entry("leap", "Tropical Cyclone D", "severeStorms", [("2026-12-20T00:00:00Z", 10, 0), ("2026-12-20T06:00:00Z", 90, 0)]),
    ])
    #expect(events.map(\.id) == ["storm", "fire"], "one report has no track, and no storm crosses 80° in 6 hours")
    func longitude(_ event: NaturalEvent, _ at: String) -> Double? { event.place(at: seconds(at)).map { atan2($0.point.x, $0.point.z) * 180 / .pi } }
    #expect(abs(longitude(events[0], "2026-12-20T06:00:00Z")! - 12) < 0.01)
    #expect(longitude(events[0], "2026-12-19T23:59:00Z") == nil)
    #expect(longitude(events[0], "2026-12-20T12:01:00Z") == nil, "36 hours without a report")
    #expect(abs(longitude(events[0], "2026-12-22T05:59:59Z")! - 22) < 0.01)
    #expect(longitude(events[0], "2026-12-22T06:01:00Z") == nil)
    #expect(longitude(events[1], "2026-12-19T23:59:00Z") == nil && longitude(events[1], "2026-12-21T00:01:00Z") == nil)
    #expect(events[1].place(at: seconds("2026-12-20T12:00:00Z"))!.strength == 1)
    #expect(events[1].place(at: seconds("2026-12-20T00:30:00Z"))!.strength < 0.2)
}

@Test func badRepliesAreRefusedAndBadEntriesDropped() throws {
    for bad in ["", "<html>busy</html>", "{}", "{\"events\": []}", "{\"events\": 5}", "{\"events\": [5, null, {}]}"] {
        #expect(throws: FeedError.self) { try EventFeed.decode(Data(bad.utf8)) }
    }
    #expect(throws: FeedError.self) { try EventFeed.decode(Data(count: EventFeed.largest + 1)) }
    let day = "2026-12-20T19:00:00Z"
    let events = try read([
        entry("good", "Wildfire in Côte d&#039;Ivoire 1034586", "wildfires", [(day, -3.7, 8.9)], source: "https://www.gdacs.org/report.aspx?eventtype=WF&eventid=1034586"),
        "null", "{\"id\": 5}",
        entry("place", "Wildfire in A", "wildfires", [(day, 200, 0)]),
        entry("date", "Wildfire in B", "wildfires", [("yesterday", 0, 0)]),
        entry("later", "Wildfire in C", "wildfires", [("2027-02-01T00:00:00Z", 0, 0)]),
        entry("small", "Wildfire in D", "wildfires", [(day, 0, 0)], hectares: 4_000),
        entry("other", "Iceberg A81", "seaLakeIce", [(day, 0, 0)]),
        entry("blank", " ", "wildfires", [(day, 0, 0)]),
        entry("good", "Wildfire twice", "wildfires", [(day, 0, 0)]),
        entry("long", String(repeating: "Long name ", count: 30), "wildfires", [(day, 0, 0)], hectares: 90_000),
        entry("number", "Tropical Cyclone 08", "severeStorms", [("2026-12-20T00:00:00Z", 10, 0), ("2026-12-20T06:00:00Z", 11, 0)]),
        entry("area", "Wildfire in E", "wildfires", [(day, 0, 0)]).replacingOccurrences(of: #""type": "Point", "coordinates": [0.0, 0.0]"#, with: #""type": "Polygon", "coordinates": [[[0, 0], [1, 1], [1, 0], [0, 0]]]"#),
    ])
    #expect(events.map(\.id) == ["number", "long", "good"])
    #expect(events[0].name == "Tropical Cyclone 08", "only the source's own case number goes")
    #expect(events[1].name.count <= EventFeed.longestName && events[1].name.hasSuffix("…"))
    let two = try read([entry("two", "Wildfire in Central African Republic, Democratic Republic of the Congo", "wildfires", [(day, 0, 0)])])
    #expect(two[0].name == "Wildfire in Central African Republic…")
    #expect(events[2].name == "Wildfire in Côte d'Ivoire")
}

@Test func theCreditNamesWhoReported() throws {
    func credit(_ sources: [String], room: Int = 100) throws -> String {
        EventFeed.credit(try read(sources.enumerated().map { entry("\($0)", "Fire", "wildfires", [("2026-12-20T00:00:00Z", 0, 0)], from: $1) })) { $0.count <= room }
    }
    #expect(try credit(["IRWIN", "GDACS", "GDACS"]) == "Events: GDACS, IRWIN via NASA EONET, approximate")
    #expect(try credit(["IRWIN", "GDACS", "GDACS"], room: 46) == "Events: GDACS, IRWIN, NASA EONET, approximate")
    #expect(try credit(["IRWIN", "GDACS", "JTWC"], room: 46) == "Events: GDACS, IRWIN, JTWC via NASA EONET")
    #expect(try credit(["A", "B", "C", "D", "E"]) == "Events: A, B, C and 2 more via NASA EONET, approximate")
    #expect(try credit(["not an abbreviation"]) == "Events: NASA EONET reports, approximate")
}

private actor Server {
    var replies: [Data?], asked = 0
    init(_ replies: [Data?]) { self.replies = replies }
    func next() throws -> Data {
        asked += 1
        guard let reply = replies.removeFirst() else { throw URLError(.notConnectedToInternet) }
        return reply
    }
}

@MainActor @Test func theLastListIsKeptWhenNASADoesNotAnswer() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let list = Data("{\"events\": [\(entry("a", "Storm A", "severeStorms", [("2026-12-20T00:00:00Z", 0, 0), ("2026-12-21T00:00:00Z", 0, 0)])), \(entry("b", "Fire B", "wildfires", [("2026-12-20T00:00:00Z", 0, 0)]))]}".utf8)
    let server = Server([list, nil, Data("<html>".utf8)])
    let store = EventStore(file: file) { try await server.next() }
    await store.refresh()
    #expect(store.events.map(\.id) == ["a", "b"])
    await store.refresh()
    #expect(await server.asked == 1, "asks again only after six hours")
    for hours in [7.0, 14] { await store.refresh(now: .now + hours * 3_600) }
    #expect(await server.asked == 3)
    #expect(store.events.map(\.id) == ["a", "b"])
    #expect(try Data(contentsOf: file) == list)
    let offline = EventStore(file: file) { throw URLError(.notConnectedToInternet) }
    await offline.load()
    #expect(offline.events.map(\.id) == ["a", "b"])
    // The menu says when a layer has none in the days shown.
    #expect(offline.has([.carbon], in: window) && !offline.has([.carbon], in: window, secondsPerDay: 2), "too fast to read")
    #expect(EventStore(file: file).has([.rain], in: window), "not known before there is a list")
    #expect(offline.has([.rain], in: window) && !offline.has([.sulfateNitrate], in: window))
    #expect(!offline.has([.rain], in: FieldWindow(newest: newest.advanced(by: 200))))
}

@MainActor @Test func aNameBelongsToItsLayerAndLeavesWithIt() throws {
    let at = "2026-12-20T12:00:00Z"
    let layer = names(try read([
        entry("s", "Storm", "severeStorms", [("2026-12-20T00:00:00Z", 0, 30), ("2026-12-21T00:00:00Z", 0, 30)]),
        entry("f", "Fire", "wildfires", [("2026-12-20T00:00:00Z", 0, 0)]), entry("v", "Volcano", "volcanoes", [("2026-12-20T00:00:00Z", 0, -30)]),
    ]))
    for (species, expected) in [(Species.salt, ["Storm"]), (.rain, ["Storm"]), (.carbon, ["Fire"]), (.sulfateNitrate, []), (.dust, []), (.allAerosols, ["Storm", "Fire"])] {
        layer.update(moment(species, at, longitude: 0), at: nil)
        #expect(layer.shown.map(\.name) == expected)
        #expect(layer.shown.allSatisfy { $0.opacity == 1 })
    }
    layer.update(moment(.allAerosols, at, longitude: 0, opacity: 0.25), at: nil)
    #expect(layer.shown.allSatisfy { $0.opacity == 0.25 })
    layer.update(moment(.allAerosols, at, longitude: 180), at: nil)
    #expect(layer.shown.isEmpty)
    // A day passes in 2 seconds at the fastest speed. A storm's track is still long enough to read.
    layer.update(moment(.allAerosols, at, longitude: 0), at: nil, secondsPerDay: 2)
    #expect(layer.shown.map(\.name) == ["Storm"])
}

/// A crowded loop, drawn as the desktop draws it.
@MainActor @Test func namesNeverTouchLeaveTheGlobeOrFlicker() throws {
    var random = SystemRandomNumberGenerator(), entries: [String] = []
    for i in 0..<240 {
        entries.append(entry("f\(i)", "Wildfire in Place \(i)", "wildfires", [("2026-12-\(15 + i % 16)T19:00:00Z", .random(in: -180...180, using: &random), .random(in: -40...60, using: &random))], hectares: Double(5_000 + i)))
    }
    for i in 0..<6 { entries.append(entry("s\(i)", "Tropical Cyclone \(i)", "severeStorms", (0..<17).map { ("2026-12-\(15 + $0)T00:00:00Z", Double(i * 60 - 180) + Double($0), Double($0) - 20) })) }
    let layer = names(try read(entries), .south)
    let radius = layout.radius / layout.zoom, center = CGPoint(x: layout.center.x / layout.zoom, y: layout.center.y / layout.zoom)
    var before: [String: EventsLayer.Shown] = [:], came = 0, most = 0, short = 0, since: [String: Double] = [:]
    for frame in 0..<14_400 {
        let time = Double(frame) / 60, phase = time / 240
        layer.update(Engine.Moment(species: .allAerosols, phase: phase, window: window, longitude: -150 - 360 * phase, saltOpacity: 1), at: time)
        let shown = layer.shown.filter { $0.opacity > 0 }
        most = max(most, shown.count)
        for (i, a) in shown.enumerated() {
            for corner in [CGPoint(x: a.box.minX, y: a.box.minY), CGPoint(x: a.box.maxX, y: a.box.minY), CGPoint(x: a.box.minX, y: a.box.maxY), CGPoint(x: a.box.maxX, y: a.box.maxY)] {
                #expect(hypot(corner.x - center.x, corner.y - center.y) < radius)
            }
            for b in shown[..<i] { #expect(!a.box.intersects(b.box)) }
            for mark in a.marks { #expect(!mark.intersects(a.box), "\(a.name) is over its own mark or track") }
            if let last = before[a.name] {
                #expect(abs(a.opacity - last.opacity) < 0.08 && hypot(a.box.minX - last.box.minX, a.box.minY - last.box.minY) < 1.5)
            } else {
                came += 1
                since[a.name] = time
                #expect(a.opacity < 0.08, "fades in")
            }
        }
        for (name, last) in before where !shown.contains(where: { $0.name == name }) {
            #expect(last.opacity < 0.08, "fades out")
            if time - since[name]! < 1 { short += 1 }
        }
        before = Dictionary(uniqueKeysWithValues: shown.map { ($0.name, $0) })
    }
    #expect(most == EventsLayer.most && came > 40)
    #expect(Double(short) < Double(came) * 0.1, "\(short) of \(came) stayed for less than a second")
}

/// Two places draw together as they near the edge of the globe.
@MainActor @Test func aNameLeavesBeforeItTouchesAnother() throws {
    let layer = names(try read(["A", "B"].enumerated().map { i, name in
        entry(name, "Cyclone \(name)", "severeStorms", (15...30).map { ("2026-12-\($0)T00:00:00Z", Double(i) * 12, 0) })
    }))
    var counts: [Int] = [], last = 1.0
    for frame in 0..<1_200 {
        let turn = Double(frame) / 1_200 * 75
        layer.update(moment(.rain, "2026-12-20T12:00:00Z", longitude: 6 - turn), at: Double(frame) / 60)
        let shown = layer.shown.filter { $0.opacity > 0 }
        if shown.count == 2 { #expect(!shown[0].box.intersects(shown[1].box)) }
        if frame > 60, let second = layer.shown.first(where: { $0.name == "Cyclone B" }) {
            #expect(last - second.opacity < 0.08, "fades, never cut off")
            last = second.opacity
        }
        if counts.last != shown.count { counts.append(shown.count) }
    }
    #expect(counts.prefix(3) == [0, 2, 1] && counts.count <= 6 && counts.last! <= 1, "\(counts): one moves its name once at most, then goes on without it, and the other goes at the edge")
}

/// Text and rim must be far apart in lightness in every theme, since either may match the field behind them.
@Test func namesAreReadableInEveryTheme() {
    func light(_ c: CGColor) -> Double {
        let p = c.components!.prefix(3).map { Double($0) }.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * p[0] + 0.7152 * p[1] + 0.0722 * p[2]
    }
    for theme in Theme.allCases {
        let a = light(theme.ink(1)), b = light(theme.pageColor)
        #expect((max(a, b) + 0.05) / (min(a, b) + 0.05) > 7)
    }
    for zoom in [0.85, 1.6] { #expect(MapClass.storm.font.pointSize * zoom > 11) }
}

/// The work added to each frame, with a real reply: EVENTS_FILE=reply.json
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["EVENTS_FILE"] != nil)) func costOfNames() throws {
    let events = try EventFeed.decode(Data(contentsOf: URL(filePath: ProcessInfo.processInfo.environment["EVENTS_FILE"]!)))
    for species in [Species.rain, .carbon, .allAerosols] {
        let layer = names(events, .south)
        var costs: [Double] = [], named = 0, most = 0, all: Set<String> = []
        for frame in 0..<28_800 {
            let time = Double(frame) / 120, phase = time / 240
            let start = DispatchTime.now().uptimeNanoseconds
            layer.update(Engine.Moment(species: species, phase: phase, window: window, longitude: -150 - 360 * phase, saltOpacity: 1), at: time)
            costs.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
            let readable = layer.shown.filter { $0.opacity > 0.5 }
            if !readable.isEmpty { named += 1 }
            most = max(most, readable.count)
            readable.forEach { all.insert($0.name) }
        }
        let later = costs.dropFirst(120).max()!
        costs.sort()
        print("COST events \(species.rawValue): median \(costs[14_400]) ms, 99.9% \(costs[28_771]) ms, max \(costs.last!) ms, \(later) after the first second. Some name on \(named * 100 / 28_800)% of the loop, \(all.count) names, at most \(most) at once")
    }
}

/// One request to NASA: EVENTS_LIVE=1
@Test(.enabled(if: ProcessInfo.processInfo.environment["EVENTS_LIVE"] != nil)) func asksNASAForEvents() async throws {
    let reply = try await EventFeed.fetch(), events = try EventFeed.decode(reply)
    let kinds = [NaturalEvent.Kind.storm, .fire].map { kind in events.count { $0.kind == kind } }
    print("LIVE \(reply.count) bytes, storms and fires: \(kinds)")
}
