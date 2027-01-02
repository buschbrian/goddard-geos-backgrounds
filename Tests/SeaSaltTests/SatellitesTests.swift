import AppKit
import Testing
@testable import SeaSaltBackground

/// The Satellite Situation Center's replies of January 1, 2027: nine satellites each minute for 20 minutes, every one of ours from 17:00 for 40 minutes, and its list.
private let file = URL(filePath: "Tests/Fixtures/satellites-20270101.json"), whole = URL(filePath: "Tests/Fixtures/satellites-all-20270101.json")
private let list = URL(filePath: "Tests/Fixtures/observatories-20270101.json"), evening = start + 7_200
private let start = ISO8601DateFormatter().date(from: "2027-01-01T15:00:00Z")!
private func length(_ p: SIMD3<Double>) -> Double { (p * p).sum().squareRoot() }

/// A reply in the center's form, with satellites that stand still or move east along the equator.
private func reply(_ ids: [String], from first: Date, minutes: Int, every: Int = 1, longitude: Double = 0, perMinute: Double = 0) -> Data {
    func list(_ values: [Any]) -> [Any] { ["java.util.ArrayList", values] }
    let text = Date.ISO8601FormatStyle(includingFractionalSeconds: true), turns = stride(from: 0, through: minutes, by: every).map { (longitude + Double($0) * perMinute) * .pi / 180 }
    let satellites = ids.map { id -> [Any] in
        let at: [String: Any] = ["CoordinateSystem": "GEO", "X": list(turns.map { 7_200 * cos($0) }), "Y": list(turns.map { 7_200 * sin($0) }), "Z": list(turns.map { _ in 0 })]
        let times = stride(from: 0, through: minutes, by: every).map { ["javax.xml.datatype.XMLGregorianCalendar", (first + Double($0) * 60).formatted(text)] }
        return ["SatelliteData", ["Id": id, "Coordinates": list([["CoordinateData", at]]), "Time": list(times)] as [String: Any]]
    }
    return try! JSONSerialization.data(withJSONObject: ["Response", ["Result": ["DataResult", ["Data": list(satellites)]]]] as [Any])
}

@Test func aRealReplyOfSatellitesIsRead() throws {
    let data = try Data(contentsOf: file), tracks = try SatelliteFeed.decode(data)
    #expect(tracks.count == 9)
    // The center's own latitudes and longitudes, as they stand in the reply.
    let text = String(decoding: data, as: UTF8.self)
    func lists(_ name: String) -> [[Double]] { text.matches(of: try! Regex("\"\(name)\":\\[\"java.util.ArrayList\",\\[([^\\]]*)\\]", as: (Substring, Substring).self)).map { $0.1.split(separator: ",").map { Double($0)! } } }
    let latitudes = lists("Latitude"), longitudes = lists("Longitude")
    #expect(latitudes.count == tracks.count && longitudes.count == tracks.count)
    for (n, track) in tracks.enumerated() {
        #expect(track.times == (0...20).map { start.timeIntervalSince1970 + Double($0) * 60 })
        for (i, p) in track.places.enumerated() {
            #expect(length(p / length(p) - NaturalEvent.point(latitude: latitudes[n][i], longitude: longitudes[n][i])) < 1e-5, "\(track.id)")
            #expect((500...900).contains((length(p) - 1) * 6_371), "\(track.id)")
        }
    }
}

@Test func aSatelliteIsShownOnlyBetweenItsPoints() throws {
    // A circle 829 km up, 3.6° a minute.
    let track = try SatelliteFeed.decode(reply(["noaa20"], from: start, minutes: 10, perMinute: 3.6))[0], zero = start.timeIntervalSince1970
    for seconds in stride(from: 0.0, through: 600, by: 7.5) {
        let p = try #require(track.place(at: zero + seconds)), real = NaturalEvent.point(latitude: 0, longitude: seconds * 0.06) * (7_200 / 6_371)
        #expect(length(p - real) * 6_371 < 0.1, "off by \(length(p - real) * 6_371) km")
    }
    #expect(track.place(at: zero) == track.places[0] && track.place(at: zero + 600) == track.places[10])
    #expect(track.place(at: zero - 0.01) == nil && track.place(at: zero + 600.01) == nil)
    // Two minutes without a point are a gap, but the points at its ends are known.
    let gap = SatelliteTrack(id: "x", times: [0, 60, 180, 240], places: Array(track.places[0...3]))
    #expect(gap.place(at: 59) != nil && gap.place(at: 120) == nil && gap.place(at: 180) == track.places[2] && gap.place(at: 200) != nil)
}

@Test func badSatelliteRepliesAreRefused() throws {
    for bad in ["", "<html>busy</html>", "{}", "[]", "[\"Response\", {\"Result\": 5}]", "[\"Response\", {\"Result\": [\"DataResult\", {\"Data\": [\"java.util.ArrayList\", []]}]}]"] {
        #expect(throws: FeedError.self) { try SatelliteFeed.decode(Data(bad.utf8)) }
    }
    #expect(throws: FeedError.self, "not one of ours") { try SatelliteFeed.decode(reply(["gold"], from: start, minutes: 5)) }
    #expect(throws: FeedError.self) { try SatelliteFeed.decode(Data(count: SatelliteFeed.largest + 1)) }
    // A point inside the Earth or far away is a mistake. The rest stays.
    let text = String(decoding: reply(["gold", "noaa20", "noaa20"], from: start, minutes: 5), as: UTF8.self)
    let tracks = try SatelliteFeed.decode(Data(text.replacingOccurrences(of: "[7200,", with: "[72,").utf8))
    #expect(tracks.map(\.id) == ["noaa20"] && tracks[0].times.count == 5)
}

/// The rule against the plain geometry: the line from the camera to the satellite must not pass through the globe.
@Test func whatIsBehindTheEarthIsHidden() {
    var random = SystemRandomNumberGenerator(), hidden = 0
    for zoom in [1, 3.5] {
        let sight = Sight(center: CGPoint(x: 300, y: 200), radius: 100, longitude: 0, latitude: 0, zoom: zoom), camera = SIMD3(0, 0, Sight.distance)
        for _ in 0..<20_000 {
            var p = SIMD3<Double>.random(in: -1...1, using: &random)
            guard length(p) > 0.1 else { continue }
            p *= Double.random(in: 1.05...1.2, using: &random) / length(p)
            let along = p - camera, t = min(max(-(camera * along).sum() / (along * along).sum(), 0), 1), isBlocked = length(camera + along * t) < 1
            #expect((sight.seeAbove(p) == nil) == isBlocked)
            if isBlocked { hidden += 1 }
        }
    }
    #expect(hidden > 5_000)
}

private let size = CGSize(width: 1800, height: 1169)
private let layout = Layout(size: size, free: CGRect(x: 0, y: 70, width: size.width, height: size.height - 104))
@MainActor private func layer(_ tracks: [SatelliteTrack], _ layout: Layout = layout) -> SatellitesLayer {
    let layer = SatellitesLayer(pixelsPerPoint: 1, look: Style(tilt: .equator))
    layer.setTracks(tracks)
    layer.place(layout)
    return layer
}
private func view(_ longitude: Double, of city: Place? = nil) -> Engine.Moment {
    Engine.Moment(phase: 0.5, longitude: longitude, view: city.map { Flight.View(place: $0) }, saltOpacity: 1)
}
@MainActor private func update(_ marks: SatellitesLayer, _ moment: Engine.Moment, now: Date, at time: Double? = nil, _ places: PlacesLayer? = nil) {
    let none = PlacesLayer(pixelsPerPoint: 1)
    none.isHidden = true
    marks.arrange(moment, now: now, at: time, events: nil, places: places ?? none)
}

@MainActor @Test func aSatelliteIsDrawnOnlyOnThisSide() throws {
    // Without words beside it the globe has all its sky.
    let layout = Layout(size: size, free: CGRect(x: 0, y: 70, width: size.width, height: size.height - 104), arrangement: Arrangement(hidden: Set(Panel.allCases)))
    let marks = layer(try SatelliteFeed.decode(reply(["noaa20"], from: start, minutes: 20)), layout)
    let radius = layout.radius / layout.zoom, middle = layout.center.x / layout.zoom
    func look(_ longitude: Double) -> SatellitesLayer.Shown? { update(marks, view(longitude), now: start + 600); return marks.shown.first }
    #expect(abs(look(0)!.anchor.x - middle) < 1e-6 && look(0)!.opacity == 1)
    #expect(look(180) == nil && look(140) == nil && look(-140) == nil)
    // Above the edge it is seen past it, which nothing on the ground is.
    let past = try #require(look(-90))
    #expect(past.anchor.x > middle + radius * 1.1 && past.anchor.x < middle + radius * 1.14)
    // The rest of the trail goes with it.
    update(marks, view(180), now: start + 600)
    #expect((marks.sublayers![0].sublayers! + marks.trails.sublayers!).allSatisfy { $0.isHidden })
    // Closer, the disc is a window.
    update(marks, view(0, of: Place("Here", 0, 0)), now: start + 600)
    #expect(marks.shown.count == 1)
    update(marks, view(40, of: Place("There", 0, 40)), now: start + 600)
    #expect(marks.shown.isEmpty)
}

/// Wallpapers are made again after many a choice, so the marks of an old one must go with it.
@MainActor @Test func marksGoWithTheirLayer() throws {
    weak var mark: AnyObject?
    try autoreleasepool {
        let marks = layer(try SatelliteFeed.decode(reply(["noaa20", "mms1", "mms2"], from: start, minutes: 20)))
        update(marks, view(0), now: start + 600)
        #expect(!marks.shown.isEmpty)
        let all = try #require(Mirror(reflecting: marks).children.first { $0.label == "present" }?.value as? [AnyObject])
        mark = all.first
        #expect(mark != nil)
    }
    CATransaction.flush()
    #expect(mark == nil)
}

/// 7.1 to 7.5 km a second over the ground's own frame, so 2,130 to 2,260 km in five minutes.
@MainActor @Test func satellitesMoveAsFastAsTheyDo() throws {
    let tracks = try SatelliteFeed.decode(Data(contentsOf: file)), now = start.timeIntervalSince1970 + 600
    for track in tracks {
        let way = (0..<300).map { length(track.place(at: now + Double($0) + 1)! - track.place(at: now + Double($0))!) * 6_371 }.reduce(0, +)
        #expect((2_100...2_280).contains(way), "\(track.id): \(way) km")
    }
}

@MainActor @Test func nothingIsKnownOrDrawnWithoutAPositionForNow() throws {
    let marks = layer(try SatelliteFeed.decode(Data(contentsOf: file)))
    #expect(marks.knows(start) && marks.knows(start + 1_200))
    for now in [start - 1, start + 1_201, start + 86_400] {
        update(marks, view(0), now: now)
        #expect(!marks.knows(now) && marks.shown.isEmpty)
    }
    #expect(!layer([]).knows(start))
    marks.setTracks(nil)
    #expect(!marks.knows(start))
}

/// Said only while it is so, and a card only with a position. The words go with the satellites, and come back with them.
@MainActor @Test func theWordsSayWhatIsNowAndWhatIsMissing() {
    let words = SatelliteWords(pixelsPerPoint: 1, look: Style(), layout: layout), one = SatelliteCard(Satellite.all.first { $0.id == "noaa20" }!, at: SIMD3(0, 0, 1.13))
    var moment = view(0)
    moment.label = "16 Dec 2026  13:30 UTC"
    func said(knows: Bool = false, isMissing: Bool = false, showsPanels: Bool = true) -> [String] {
        words.update(moment, at: start + 2_530, knows: knows, isMissing: isMissing, showsPanels: showsPanels, hasEvents: false, describing: "noaa20") { one }
        return words.isHidden ? [] : words.sublayers!.filter { !$0.isHidden }.compactMap { ($0 as? CATextLayer)?.string as? String }
    }
    #expect(said().isEmpty && words.taken.isEmpty && !words.isCard)
    let card = said(knows: true)
    #expect(card.count == 7 && card[0] == "Satellites now, 1 Jan 15:42 UTC. Colors: 16 Dec" && card[1].hasPrefix("NOAA-20") && card[2] == "NOAA, NASA. Launched 18 Nov 2017", "\(card)")
    #expect(card[5] == "Low orbit, 821 km up, over 0°, 0°" && card[6] == "Position: NASA SSCWeb", "\(card)")
    #expect(said(knows: true, showsPanels: false).sorted() == ["Satellites now, 1 Jan 15:42 UTC. Colors: 16 Dec", "Satellites: NASA SSCWeb"] && !words.isCard && words.taken.count == 2)
    #expect(said(isMissing: true) == [SatelliteWords.missing] && said(isMissing: true, showsPanels: false) == [SatelliteWords.missing])
    #expect(SatelliteWords.missing.contains("positions not available") && said().isEmpty)
    // A request that failed brought no word from NASA, so none is put in its mouth.
    #expect(said(isMissing: true) == [SatelliteWords.missing])
    words.isUnanswered = true
    #expect(said(isMissing: true) == [SatelliteWords.unanswered])
    #expect(SatelliteWords.unanswered == "Satellite positions not available" && said().isEmpty)
}

private let window = FieldWindow(newest: ModelStep(date: start - 5_400)!)
/// What is wrong where marks, trails and names meet. Nothing may be on a mark, and a name of a satellite touches no other name.
@MainActor private func problems(_ marks: SatellitesLayer, names: [EventsLayer.Shown], events: [EventsLayer.Shown] = [], gone: Double = 0) -> [String] {
    var out = onSymbols(marks, events)
    func around(_ p: CGPoint, _ r: CGFloat) -> CGRect { CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r) }
    let shown = marks.shown, names = names.filter { $0.opacity > gone }
    for (i, a) in shown.enumerated() {
        for n in names where n.box.union(around(n.anchor, 4)).intersects(around(a.anchor, 5)) { out.append("\(n.name) on \(a.id)") }
        for b in shown where b.id != a.id { if let box = b.box, box.intersects(around(a.anchor, 5)) { out.append("name of \(b.id) on \(a.id)") } }
        if let box = a.box {
            for n in names where n.box.intersects(box) { out.append("\(n.name) on the name of \(a.id)") }
            for b in shown[..<i] { if let other = b.box, other.intersects(box) { out.append("names of \(a.id) and \(b.id)") } }
            for panel in marks.panels where panel.intersects(box) { out.append("name of \(a.id) on the words beside the globe") }
        }
        if a.isHigh, !a.trail.isEmpty { out.append("\(a.id): a trail far out") }
        guard !a.trail.isEmpty else { continue }
        let way = zip(a.trail, a.trail.dropFirst()).map { hypot($0.x - $1.x, $0.y - $1.y) }.reduce(0, +)
        if a.trail[0] != a.anchor || way < SatellitesLayer.leastTrail || way > SatellitesLayer.trailLength + 0.01 { out.append("\(a.id): a trail of \(way)") }
    }
    return out
}

/// Satellites on the symbol of an event that is drawn, whether or not its words are.
@MainActor private func onSymbols(_ marks: SatellitesLayer, _ events: [EventsLayer.Shown]) -> [String] {
    events.filter { $0.markOpacity > 0 }.flatMap { event in marks.shown.flatMap { a -> [String] in
        let half = a.isStrong ? SatelliteStyle.strongHalf : SatelliteStyle.half
        return (event.marks[0].intersects(CGRect(x: a.anchor.x - half, y: a.anchor.y - half, width: 2 * half, height: 2 * half)) ? ["\(a.id) on the symbol of \(event.name)"] : [])
            + (a.box.map(event.marks[0].intersects) ?? false ? ["name of \(a.id) on the symbol of \(event.name)"] : [])
    } }
}

/// Names that could be taken for that of another mark that they do not count, and marks whose own name is missing where another should count them.
@MainActor func astray(_ marks: SatellitesLayer) -> [String] {
    let shown = marks.shown
    func away(_ box: CGRect, _ p: CGPoint) -> CGFloat { hypot(max(box.minX - p.x, 0, p.x - box.maxX), max(box.minY - p.y, 0, p.y - box.maxY)) }
    return shown.flatMap { a -> [String] in
        let counted = shown.filter { $0.leader == a.id }, more = counted.reduce(0) { $0 + $1.members.count } + (a.members.count > 1 && !a.name.contains("×") ? a.members.count - 1 : 0)
        var out = (more == 0 ? a.name.contains("more") : !a.name.hasSuffix(", with \(more) more")) ? ["\(a.name) counts \(more)"] : []
        if a.leader != nil, a.box != nil { out.append("\(a.name) has a name and is counted in another") }
        guard let box = a.box else { return out }
        let own = away(box, a.anchor)
        for b in shown where b.id != a.id {
            let gap = away(box, b.anchor) - own
            // Only the bold name of the filled mark may be nearer to one that it counts.
            if gap < (b.leader != a.id ? 8.99 : a.isStrong ? -.infinity : 4.49) { out.append("\(a.name) is \(Int(own)) from its mark and \(Int(gap)) farther from \(b.id)") }
        }
        return out
    }
}

/// Every satellite in front of the globe is a mark, or counted in one of its family, but for those at the symbol of an event.
@MainActor private func missing(_ marks: SatellitesLayer, _ tracks: [SatelliteTrack], _ events: EventsLayer, _ layout: Layout, longitude: Double, tilt: Tilt, now: Date) -> [String] {
    let center = CGPoint(x: layout.center.x / layout.zoom, y: layout.center.y / layout.zoom), radius = layout.radius / layout.zoom
    let sight = Sight(center: center, radius: radius, longitude: longitude, latitude: Double(tilt.latitude)), all = Set(marks.shown.filter { $0.opacity > 0 }.flatMap(\.members))
    let symbols = events.shown.filter { $0.markOpacity > 0 }.map { $0.marks[0].insetBy(dx: -12, dy: -12) }
    return tracks.filter { track in
        let p = track.place(at: now.timeIntervalSince1970)!
        if let point = sight.seeAbove(Satellite.all.first { $0.id == track.id }!.orbit == .high ? p / length(p) : p)?.point, symbols.contains(where: { $0.contains(point) }) { return false }
        if Satellite.all.first(where: { $0.id == track.id })!.orbit == .high { return (sight.see(p / length(p))?.facing ?? 0) > 0.001 && !all.contains(track.id) }
        guard let (point, _) = sight.seeAbove(p) else { return false }
        return hypot(point.x - center.x, point.y - center.y) < radius && !all.contains(track.id)
    }.map(\.id)
}

/// The whole globe from every side, at many times and tilts, with cities, storms, a closer look and both sides of the screen.
@MainActor @Test func noMarkIsCoveredAndNoNamesTouch() throws {
    let tracks = try SatelliteFeed.decode(Data(contentsOf: whole)), dates = window.oldest.date.timeIntervalSince1970...(window.oldest.date.timeIntervalSince1970 + 40 * 86_400)
    #expect(Set(tracks.map(\.id)) == Set(Satellite.all.map(\.id)))
    // A storm every 20 degrees, known throughout.
    let storms = [-40.0, 0, 40].flatMap { (latitude: Double) in stride(from: -180.0, to: 180, by: 20).map { (longitude: Double) -> NaturalEvent in
        let at = NaturalEvent.point(latitude: latitude, longitude: longitude)
        return NaturalEvent(id: "\(latitude) \(longitude)", name: "Storm \(Int(longitude))", kind: .storm, hectares: 0, spans: [.init(start: dates.lowerBound, end: dates.upperBound, fixes: [.init(time: dates.lowerBound, place: at), .init(time: dates.upperBound, place: at)])], sources: [])
    } }
    var checked = 0, clear = [0, 0, 0], named = [0, 0, 0], low = 0, trails = 0, turn = 0, lit = 0, views = 0
    for tilt in [Tilt.south, .equator, .north, .arctic] {
        for (size, arrangement) in [(size, Arrangement()), (size, Arrangement(swapped: Set(Row.allCases), text: .large)), (CGSize(width: 900, height: 1440), Arrangement())] {
            let layout = Layout(size: size, free: CGRect(x: 0, y: 70, width: size.width, height: size.height - 104), arrangement: arrangement), look = Style(tilt: tilt)
            for hasStorms in [false, true] {
                let marks = SatellitesLayer(pixelsPerPoint: 1, look: look), places = PlacesLayer(pixelsPerPoint: 1, look: look), events = EventsLayer(pixelsPerPoint: 1, look: look), words = SatelliteWords(pixelsPerPoint: 1, look: look, layout: layout)
                for layer in [marks, places, events] { layout.cover(layer, size: size) }
                marks.setTracks(tracks)
                marks.place(layout)
                places.place(layout)
                events.place(layout)
                events.events = hasStorms ? storms : []
                for longitude in stride(from: -180.0, to: 180, by: 30) {
                    for now in [600.0, 1_230, 2_105] {
                        for city in [nil, Place("Here", 20, longitude)] where city == nil || now == 600 {
                            turn = (turn + 7) % Satellite.all.count
                            marks.chosen = Satellite.all[turn].id
                            var moment = view(longitude, of: city)
                            moment.window = window
                            words.update(moment, at: evening + now, knows: true, isMissing: false, showsPanels: true, hasEvents: hasStorms, describing: marks.chosen) { marks.card(at: evening + now) }
                            marks.arrange(moment, now: evening + now, at: nil, words: words.taken, events: events, places: places)
                            #expect(words.isCard && marks.panels.contains(layout.card!))
                            let names = places.shown + events.shown, found = problems(marks, names: names, events: events.shown)
                            #expect(found.isEmpty, "\(tilt) \(longitude) \(now): \(found)")
                            let far = astray(marks)
                            #expect(far.isEmpty, "\(tilt) \(longitude) \(now): \(far)")
                            if city == nil {
                                let none = missing(marks, tracks, events, layout, longitude: longitude, tilt: tilt, now: evening + now)
                                #expect(none.isEmpty, "\(tilt) \(longitude) \(now): no mark for \(none)")
                                views += 1
                                checked += marks.shown.count
                            }
                            for one in marks.shown where one.opacity == 1 {
                                // The one in the spotlight always has its name.
                                if one.id == marks.chosen {
                                    lit += 1
                                    #expect(one.box != nil || city != nil, "\(one.id) in the spotlight, \(tilt) \(longitude) \(now)")
                                }
                                if !one.isHigh { (low, trails) = (low + 1, trails + (one.trail.isEmpty ? 0 : 1)) }
                                let satellite = Satellite.all.first { $0.id == one.id }!, rank = satellite.feeds ? 0 : satellite.isEarthScience ? 1 : 2
                                if !hasStorms, city == nil { (clear[rank], named[rank]) = (clear[rank] + 1, named[rank] + (one.box == nil && !marks.shown.contains { $0.id == one.leader && $0.box != nil } ? 0 : 1)) }
                            }
                        }
                    }
                }
            }
        }
    }
    let share = zip(named, clear).map { Double($0) / Double($1) }
    print("SATELLITES \(checked) marks in \(views) views, names \(named) of \(clear), trails \(trails) of \(low), \(lit) in the spotlight")
    #expect(checked > 2_000 && lit > 50 && trails > low * 3 / 4)
    #expect(share.allSatisfy { $0 > 0.8 }, "\(share)")
}

/// A storm or a fire anywhere near a satellite keeps its whole symbol, in a still and as the satellite passes. The satellite is back after it.
@MainActor @Test func noSatelliteIsOnASymbol() throws {
    let look = Style(tilt: .equator), from = window.oldest.date.timeIntervalSince1970, to = from + 40 * 86_400, radius = layout.radius / layout.zoom
    func event(_ kind: NaturalEvent.Kind, _ latitude: Double, _ longitude: Double) -> NaturalEvent {
        let at = NaturalEvent.point(latitude: latitude, longitude: longitude), size = kind == .storm ? 80.0 : 60_000
        return NaturalEvent(id: "e", name: kind == .storm ? "Tropical Cyclone A" : "Wildfire in A", kind: kind, hectares: 60_000, spans: [.init(start: from, end: to, fixes: [.init(time: from, place: at, size: size), .init(time: to, place: at, size: size)])], sources: [])
    }
    func make(_ tracks: [SatelliteTrack], _ event: NaturalEvent) -> (SatellitesLayer, EventsLayer, PlacesLayer, Engine.Moment) {
        let marks = layer(tracks), events = EventsLayer(pixelsPerPoint: 1, look: look), places = PlacesLayer(pixelsPerPoint: 1, look: look)
        layout.cover(marks, size: size)
        places.isHidden = true
        events.place(layout)
        events.events = [event]
        var moment = view(0)
        (moment.window, moment.species) = (window, event.kind == .storm ? .rain : .carbon)
        return (marks, events, places, moment)
    }
    let still = try SatelliteFeed.decode(reply(["noaa20"], from: start, minutes: 20)) + SatelliteFeed.decode(reply(["aqua"], from: start, minutes: 20, longitude: 40))
    let passing = try SatelliteFeed.decode(reply(["noaa20"], from: start, minutes: 20, longitude: -10, perMinute: 3.6)) + SatelliteFeed.decode(reply(["aqua"], from: start, minutes: 20, longitude: 40))
    let step = 180 / .pi / radius
    var named = 0, wordless = 0
    for kind in [NaturalEvent.Kind.storm, .fire] {
        for chosen in ["noaa20", "aqua"] {
            for x in stride(from: -60.0, through: 60, by: 6) { for y in stride(from: -48.0, through: 48, by: 6) {
                let (marks, events, places, moment) = make(still, event(kind, y * step, x * step))
                marks.chosen = chosen
                marks.arrange(moment, now: start + 600, at: nil, events: events, places: places)
                let shown = try #require(events.shown.first), found = onSymbols(marks, events.shown), one = marks.shown.first { $0.id == "noaa20" }
                #expect(found.isEmpty && shown.markOpacity == 1, "\(kind) \(chosen) \(x) \(y): \(found)")
                if max(abs(x), abs(y)) >= 36 { #expect(one?.opacity == 1 && one?.box != nil, "\(kind) \(chosen) \(x) \(y)") }
                if one?.box != nil { named += 1 }
                if shown.opacity == 0 { wordless += 1 }
            } }
            let (marks, events, places, moment) = make(passing, event(kind, 0.5, 0))
            var before: Double?, gone = 0
            for frame in 0..<3_600 {
                let time = Double(frame) / 10
                marks.arrange(moment, now: start + 60 + time, at: time, events: events, places: places)
                let found = onSymbols(marks, events.shown), strength = marks.shown.first { $0.id == "noaa20" }?.opacity ?? 0
                #expect(found.isEmpty, "\(kind) \(time): \(found)")
                if let before { #expect(abs(before - strength) < 0.1, "\(kind) \(time): jumps") }
                (before, gone) = (strength, gone + (strength == 0 ? 1 : 0))
            }
            #expect(before == 1 && gone > 0 && gone < 1_200 && events.shown.first?.markOpacity == 1, "\(kind): gone for \(gone) frames")
        }
    }
    print("SATELLITES beside a symbol, \(named) named, \(wordless) where the event has no words")
    #expect(wordless > 0)
}

/// Two minutes of turning at the Normal speed with cities, drawn as the desktop draws it.
@MainActor @Test func satelliteNamesGiveWayAndDoNotFlicker() throws {
    let marks = layer(try SatelliteFeed.decode(Data(contentsOf: whole))), places = PlacesLayer(pixelsPerPoint: 1, look: Style(tilt: .equator))
    layout.cover(marks, size: size)
    places.place(layout)
    var since: [String: Double] = [:], before: [String: SatellitesLayer.Shown] = [:], came = 0, short = 0, crossed = 0, unnamed = 0.0, longest = 0.0, described: Set<String> = []
    for frame in 0..<7_200 {
        let time = Double(frame) / 60
        update(marks, view(-1.5 * time), now: evening + 700 + time, at: time, places)
        let found = problems(marks, names: places.shown, gone: 0.99)
        // A name may still be fading as another comes near, for a third of a second.
        let other = found.filter { !$0.hasPrefix("names of") && !$0.contains("on the name of") }
        // So may a name near a mark that comes up from behind the Earth.
        crossed = other.isEmpty ? 0 : crossed + 1
        #expect(crossed <= 21, "\(time): \(other)")
        for city in places.shown {
            let near = marks.shown.contains { city.box.intersects(CGRect(x: $0.anchor.x - 5, y: $0.anchor.y - 5, width: 10, height: 10)) }
            #expect(!near || city.opacity < 0.01, "\(time): \(city.name) under a mark")
        }
        let lit = try #require(marks.described), its = marks.shown.first { $0.id == lit }
        described.insert(lit)
        unnamed = its?.box == nil ? unnamed + 1 / 60 : 0
        longest = max(longest, unnamed)
        for a in marks.shown where a.box != nil && before[a.id]?.box == nil { (came, since[a.id]) = (came + 1, time) }
        for (id, old) in before where old.box != nil && !marks.shown.contains(where: { $0.id == id && $0.box != nil }) { if time - since[id]! < 1 { short += 1 } }
        before = Dictionary(uniqueKeysWithValues: marks.shown.map { ($0.id, $0) })
    }
    print("SATELLITES \(short) of \(came) names stayed for less than a second, \(described.count) in the spotlight, without its name for \(longest) s at most")
    #expect(came > 20 && Double(short) < Double(came) * 0.1, "\(short) of \(came) stayed for less than a second")
    #expect((10...14).contains(described.count) && longest < 0.6)
}

@Test func theSpotlightGoesRoundInOrder() {
    var spotlight = Spotlight()
    let order = ["a", "b", "c", "d"]
    func at(_ now: Double, _ view: Set<String>) -> String? { spotlight.step(view, of: order, at: now); return spotlight.id }
    #expect(at(0, []) == nil && at(1, ["b", "d"]) == "b" && at(12.9, ["b", "c", "d"]) == "b")
    #expect(at(13, ["b", "c", "d"]) == "c" && at(25, ["b", "d"]) == "d" && at(37, ["b", "d"]) == "b")
    #expect(at(40, ["d"]) == "d", "out of view, it gives up its time")
    #expect(at(53, ["d"]) == "d" && at(54, []) == nil && at(55, ["a"]) == "a")
}

/// Where there is room for a few names only, those the model takes in have theirs, wherever they are in the crowd.
@MainActor @Test func theNamesOfThoseTheModelTakesInComeFirst() throws {
    let crowd = ["noaa20", "hinode", "iris", "timed", "reimei", "cassiope", "aerocube6a", "real", "aepex"]
    var without = 0
    for turn in crowd.indices {
        // Three rows, with room for most of the names and not for all.
        let marks = layer(crowd.indices.map { i in
            let at = NaturalEvent.point(latitude: Double(i / 3 - 1) * 5.2, longitude: Double(i % 3 - 1) * 6.4) * 1.13
            return SatelliteTrack(id: crowd[(i + turn) % crowd.count], times: [0, 1_200].map { start.timeIntervalSince1970 + $0 }, places: [at, at])
        })
        layout.cover(marks, size: size)
        marks.chosen = "timed"
        update(marks, view(0), now: start + 600)
        let named = marks.shown.filter { $0.box != nil }.map(\.id)
        #expect(marks.shown.count == 9 && named.contains("noaa20"), "\(named)")
        without += 9 - named.count
    }
    #expect(without > 0)
}

/// Four in one place are one mark, and the one in the spotlight speaks for them.
@MainActor @Test func aFamilyCloseTogetherIsOneMark() throws {
    let ids = ["mms1", "mms2", "mms3", "mms4"], marks = layer(try SatelliteFeed.decode(reply(ids, from: start, minutes: 20)) + SatelliteFeed.decode(reply(["themisapred"], from: start, minutes: 20, longitude: 20)))
    layout.cover(marks, size: size)
    marks.chosen = "themisapred"
    update(marks, view(0), now: start + 600)
    #expect(marks.shown.map(\.name).sorted() == ["MMS ×4", "THEMIS-A"] && marks.shown.first { $0.id == "mms1" }?.members.sorted() == ids)
    marks.chosen = "mms2"
    update(marks, view(0), now: start + 700)
    let one = try #require(marks.shown.first { $0.id == "mms2" })
    #expect(one.name == "MMS 2, with 3 more" && one.members.count == 4 && one.box != nil && one.isHigh && one.trail.isEmpty)
    // Others in the same place count in the one name too.
    let together = layer(try SatelliteFeed.decode(reply(ids + ["themisapred"], from: start, minutes: 20)))
    layout.cover(together, size: size)
    together.chosen = "themisapred"
    update(together, view(0), now: start + 600)
    #expect(together.shown.count { $0.box != nil } == 1 && together.shown.first { $0.id == "themisapred" }?.name == "THEMIS-A, with 4 more")
    // Apart, each has its own.
    let apart = layer(try SatelliteFeed.decode(reply(["mms1"], from: start, minutes: 20)) + SatelliteFeed.decode(reply(["mms2"], from: start, minutes: 20, longitude: 20)))
    update(apart, view(0), now: start + 600)
    #expect(apart.shown.map(\.members.count) == [1, 1])
}

/// Names and marks of satellites against the page, and apart from cities and the home.
@Test func satellitesHaveAnInkOfTheirOwn() {
    func light(_ c: CGColor) -> Double { zip(c.components!, [0.2126, 0.7152, 0.0722]).map { pow(($0 + 0.055) / 1.055, 2.4) * $1 }.reduce(0, +) }
    func contrast(_ a: CGColor, _ b: CGColor) -> Double { let (x, y) = (light(a), light(b)); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }
    for theme in Theme.allCases {
        let ink = SatelliteStyle(theme).ink
        #expect(contrast(ink, theme.pageColor) >= 4.5, "\(theme): \(contrast(ink, theme.pageColor))")
        // On Night and Dusk much bluer than red. The home is the other way around.
        let (red, blue) = (ink.components![0], ink.components![2])
        #expect(blue - red > 0.35 && theme.home.components![0] > theme.home.components![2])
    }
}

@Test func theTableIsWhatTheCenterPlacesAroundTheEarth() throws {
    let ends = try SatelliteFeed.ends(Data(contentsOf: list), now: evening)
    #expect(Satellite.all.count == 53 && Satellite.away.count == 20 && Set(ends.keys) == Set(Satellite.all.map(\.id)))
    #expect(!Satellite.table.contains { ["gold", "suomi", "dscovr"].contains($0.id) } && Satellite.away.allSatisfy { $0.where != nil })
    // The end is that of the center's list, so a list that ends shows nothing.
    #expect(throws: FeedError.self) { try SatelliteFeed.ends(Data(contentsOf: list), now: evening + 3_000 * 86_400) }
    // Facts without a source are left out, and what is not at work says so.
    func one(_ name: String) throws -> Satellite { try #require(Satellite.table.first { $0.name == name }) }
    for name in ["AeroCube-6A", "AeroCube-6B", "Ørsted"] { #expect(try one(name).launched == nil) }
    #expect(try one("GRACE-FO 1").operators == ["NASA"])
    #expect(Set(Satellite.all.filter { $0.status != nil }.map(\.name)) == ["Reimei", "Ørsted", "GOES-16", "GOES-17", "CASSIOPE", "Aqua", "TRACERS 1", "AEPEX"])
    #expect(Satellite.all.filter(\.feeds).count == 9 && !Satellite.all.contains { $0.feeds && $0.status != nil } && Satellite.table.allSatisfy { $0.source.scheme == "https" && !$0.card.isEmpty })
}

@MainActor @Test func aCardHasOnlyWhatIsKnown() throws {
    func text(_ weight: NSFont.Weight) -> TextLine { TextLine(size: Layout.text, weight: weight, scale: 2, theme: .night) }
    func card(_ name: String, latitude: Double = 12, longitude: Double = -44, height: Double = 824, most: Int = 6) throws -> [String] {
        let one = try #require(Satellite.all.first { $0.name == name })
        return SatelliteCard(one, at: NaturalEvent.point(latitude: latitude, longitude: longitude) * ((6_377.2 + height) / 6_371)).lines(name: text(.semibold), text: text(.regular), width: Layout.labelWidth, most: most)
    }
    let noaa = try card("NOAA-20")
    #expect(noaa[1] == "NOAA, NASA. Launched 18 Nov 2017" && noaa[2...3].joined(separator: " ") == "A weather satellite circling over the poles that sees the whole globe twice a day.")
    #expect(noaa.suffix(2) == ["Low orbit, 824 km up, over 12° N, 44° W", "Position: NASA SSCWeb"], "\(noaa)")
    #expect(try card("MMS 1")[0] == "MMS 1, Magnetospheric Multiscale" && card("Swarm A")[0] == "Swarm A")
    let reimei = try card("Reimei", latitude: -0.2, longitude: 179.8, height: 35_786)
    #expect(reimei.last == "Past mission. Position: NASA SSCWeb" && reimei[reimei.count - 2].hasPrefix("Low orbit, 35,78") && reimei[reimei.count - 2].hasSuffix(" km up, over 0°, 180°"))
    #expect(try card("AeroCube-6A")[1] == "The Aerospace Corporation")
    // On a small screen no sentence is cut, and what is not simply at work still says so.
    #expect(try card("NOAA-20", most: 3).dropFirst() == ["NOAA, NASA. Launched 18 Nov 2017", "Low orbit, 824 km up, over 12° N, 44° W"])
    #expect(try card("Aqua", most: 3) == ["Aqua", "NASA. Launched 4 May 2002", "Partly working. Position: NASA SSCWeb"] && card("Aqua", most: 2).last == "Partly working. Position: NASA SSCWeb")
    // Those with many operators say how many more there are.
    #expect(try card("COSMIC-2 A")[1].contains(#/^NOAA.* and \d more\. Launched 25 Jun 2019$/#))
    for (name, words) in ["GOES-16": "On-orbit storage", "Aqua": "Partly working", "TRACERS 1": "Partly working", "CASSIOPE": "Partly working", "Ørsted": "Science mission over", "AEPEX": "Status not confirmed"] { #expect(try card(name).last == words + ". Position: NASA SSCWeb", "\(name)") }
}

/// The card is about the satellite in the spotlight, where it is now.
@MainActor @Test func theCardIsAboutTheSpotlight() throws {
    let marks = layer(try SatelliteFeed.decode(Data(contentsOf: whole)))
    #expect(marks.card(at: evening + 600) == nil)
    update(marks, view(0), now: evening + 600)
    let card = try #require(marks.card(at: evening + 600))
    #expect(card.satellite.id == marks.described && marks.shown.contains { $0.members.contains(card.satellite.id) })
    #expect(marks.card(at: evening + 86_400) == nil)
    marks.chosen = "iss"
    #expect(marks.card(at: evening + 600)?.satellite.name == "International Space Station")
}

/// The points that are left out of a reply, against the arc the app draws in their place.
@Test func theArcIsCloseToThePointsLeftOut() throws {
    var most = 0.0
    for full in try SatelliteFeed.decode(Data(contentsOf: file)) {
        func half<T>(_ all: [T]) -> [T] { all.enumerated().filter { $0.offset % 2 == 0 }.map(\.element) }
        let thin = SatelliteTrack(id: full.id, times: half(full.times), places: half(full.places))
        for (time, place) in zip(full.times, full.places) { most = max(most, length(thin.place(at: time)! - place) * SatelliteTrack.earth) }
    }
    #expect(most < 3, "\(most) km")
}

/// Answers for the center, one address at a time.
private actor Center {
    var asked: [String] = [], atOnce = 0, most = 0, answers: [Result<Data, Error>?] = []
    /// Nil answers as the center does when all is well.
    func plan(_ next: [Result<Data, Error>?]) { answers = next }
    func next(_ address: String, _ now: Date) async throws -> Data {
        asked.append(address)
        atOnce += 1
        most = max(most, atOnce)
        defer { atOnce -= 1 }
        await Task.yield()
        if !answers.isEmpty, let answer = answers.removeFirst() { return try answer.get() }
        if address == SatelliteFeed.listAddress { return listing(until: now + 40 * 86_400) }
        return reply(address.split(separator: "/")[6].split(separator: ",").map(String.init), from: now - SatelliteFeed.before, minutes: 28 * 60 + 10, every: 10)
    }
}
private func listing(until end: Date) -> Data {
    let text = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    let all = (Satellite.all.map(\.id) + ["gold", "ace"]).map { ["ObservatoryDescription", ["Id": $0, "StartTime": ["Calendar", start.addingTimeInterval(-1e8).formatted(text)], "EndTime": ["Calendar", end.formatted(text)]] as [String: Any]] as [Any] }
    return try! JSONSerialization.data(withJSONObject: ["ObservatoryResponse", ["Observatory": ["java.util.ArrayList", all]]] as [Any])
}

@MainActor @Test func satellitesAreAskedForEvery16Hours() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let hour = 3_600.0, offline = Result<Data, Error>.failure(URLError(.notConnectedToInternet)), center = Center(), store = SatelliteStore(file: file) { try await center.next($0, $1) }
    store.run(false)
    await store.load()
    #expect(await center.asked.isEmpty && store.tracks.isEmpty && !store.hasAnswer)
    // Nothing here yet, so it tries again soon.
    await center.plan([offline])
    #expect(await store.refresh(now: start) == SatelliteStore.retryEmpty)
    #expect(store.hasAnswer && !store.has(at: start))
    #expect(await store.refresh(now: start + 900) == 16 * hour)
    let asked = await center.asked.dropFirst()
    #expect(asked.count == 7 && asked.first == SatelliteFeed.listAddress && store.tracks.count == 53 && store.has(at: start + 900))
    #expect(await store.refresh(now: start + 900 + 6 * hour) == 10 * hour)
    #expect(await center.asked.count == 8)
    // Half a day is left to get through failures with. What did come is not asked for again.
    let later = start + 900 + 16 * hour
    await center.plan([nil, nil, nil, offline])
    #expect(await store.refresh(now: later) == SatelliteStore.retry)
    #expect(await center.asked.count == 12 && store.tracks.count == 53 && store.tracks.allSatisfy { $0.place(at: later.timeIntervalSince1970) != nil })
    await center.plan([.failure(SatelliteFeed.Busy(seconds: 7_200))])
    #expect(await store.refresh(now: later + hour) == 7_200, "as long as the center asks")
    #expect(await store.refresh(now: later + hour + 1_000) == 6_200)
    #expect(await center.asked.count == 13, "nothing is asked before then")
    await center.plan([.success(Data("<html>".utf8))])
    #expect(await store.refresh(now: later + 3 * hour) == SatelliteStore.retry)
    #expect(await store.refresh(now: later + 4 * hour) == 16 * hour)
    let rest = await center.asked.dropFirst(14)
    #expect(rest.count == 5 && !rest.joined().contains("noaa20"), "\(rest)")
    #expect(await center.most == 1, "one request at a time")
    // The next start reads what was kept.
    let again = SatelliteStore(file: file) { _, _ in throw URLError(.notConnectedToInternet) }
    await again.load()
    #expect(again.tracks == store.tracks && again.tracks.count == 53)
    // When they run out nothing is known.
    let end = later + 40 * hour
    #expect(await again.refresh(now: end) == SatelliteStore.retryEmpty)
    #expect(!again.has(at: end) && again.tracks.isEmpty)
}

/// A reply is held to the satellites that were asked for, so two batches cannot bring the same one.
@MainActor @Test func aSatelliteOfAnotherBatchIsLeftOut() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let all = Satellite.all.map(\.id)
    let store = SatelliteStore(file: file) { address, now in
        address == SatelliteFeed.listAddress ? listing(until: now + 40 * 86_400) : reply(all + all, from: now - SatelliteFeed.before, minutes: 60, every: 10)
    }
    _ = await store.refresh(now: start)
    #expect(store.tracks.map(\.id).sorted() == all.sorted())
    #expect(throws: FeedError.self) { try SatelliteFeed.decode(reply(["iss"], from: start, minutes: 5), of: ["noaa20"]) }
    // The layer takes a repeat without a fault.
    #expect(layer(store.tracks + store.tracks).knows(start))
}

@MainActor @Test func aKeptFileThatCannotBeRightIsNotRead() async throws {
    let good = try SatelliteFeed.decode(reply(["noaa20"], from: start, minutes: 10))[0], zero = start.timeIntervalSince1970
    func track(_ times: [Double], _ places: [SIMD3<Double>], id: String = "iss") -> SatelliteTrack { SatelliteTrack(id: id, times: times, places: places) }
    let two = Array(good.places[0...1])
    for bad in [track([], []), track([zero + 1e6], [two[0]]), track([zero, zero + 60], [two[0]]), track([zero + 60, zero], two), track([zero, .infinity], two),
                track([zero, zero + 60], [two[0], SIMD3(.nan, 0, 0)]), track([zero, zero + 60], two, id: "noaa20")] {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let coder = PropertyListEncoder()
        coder.outputFormat = .binary
        try coder.encode(SatelliteStore.Kept(due: start + 3_600, tracks: [good, bad])).write(to: file)
        let store = SatelliteStore(file: file) { _, _ in throw URLError(.notConnectedToInternet) }
        await store.load()
        #expect(store.tracks.isEmpty, "\(bad.id) \(bad.times)")
        #expect(await store.refresh(now: start) == SatelliteStore.retryEmpty)
    }
}

/// What is kept from before is asked for again if it ends before the next check, and what the center then leaves out brings one earlier check.
@MainActor @Test func satellitesThatWouldRunOutAreAskedForInTime() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let hour = 3_600.0, offline = Result<Data, Error>.failure(URLError(.notConnectedToInternet)), center = Center(), store = SatelliteStore(file: file) { try await center.next($0, $1) }
    await center.plan([nil, nil, offline])
    #expect(await store.refresh(now: start) == SatelliteStore.retry)
    let first = Set(store.tracks.map(\.id))
    #expect(!first.isEmpty && first.count < Satellite.all.count)
    // 13 hours are left of the first, less than the wait after a success.
    #expect(await store.refresh(now: start + 15 * hour) == 16 * hour)
    let again = await center.asked.dropFirst(3).joined()
    #expect(first.allSatisfy(again.contains), "\(again)")

    // The center now leaves one of them out, with 12 hours of it left.
    let later = start + 31 * hour, missing = store.tracks[0].id
    let others = Satellite.all.map(\.id).filter { $0 != missing }
    let short = SatelliteStore(file: file) { address, now in
        if address == SatelliteFeed.listAddress { return listing(until: now + 40 * 86_400) }
        let ids = address.split(separator: "/")[6].split(separator: ",").map(String.init).filter(others.contains)
        return reply(ids, from: now - SatelliteFeed.before, minutes: 28 * 60 + 10, every: 10)
    }
    await short.load()
    #expect(await short.refresh(now: later) == 11 * hour, "an hour before it ends")
    #expect(short.tracks.contains { $0.id == missing })
    // It is all that is asked for then, so a reply without it is a bad one, with the usual hour after it. By then its track is over.
    #expect(await short.refresh(now: later + 11 * hour) == SatelliteStore.retry)
    #expect(await short.refresh(now: later + 12 * hour) == 16 * hour, "and no more for its sake")
    #expect(!short.tracks.contains { $0.id == missing } && short.tracks.count == others.count)
}

/// Switching off and on begins a new task, which asks no sooner than the one before would have.
@MainActor @Test func aSwitchDoesNotBringARequestSooner() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let center = Center(), store = SatelliteStore(file: file) { try await center.next($0, $1) }
    await center.plan([.failure(URLError(.timedOut))])
    #expect(await store.refresh(now: start) == SatelliteStore.retryEmpty)
    #expect(await store.refresh(now: start + 60) == SatelliteStore.retryEmpty - 60)
    #expect(await center.asked.count == 1)
    // A request that the switch cuts off counts as one.
    let cut = SatelliteStore(file: file) { try await center.next($0, $1) }
    let task = Task { await cut.refresh(now: start) }
    task.cancel()
    _ = await task.value
    let asked = await center.asked.count
    #expect(await cut.refresh(now: start + 60) == SatelliteStore.retryEmpty - 60)
    #expect(await center.asked.count == asked)
}

/// NASA is said to have sent none only when something came back.
@MainActor @Test func aRequestThatFailedIsNotTakenForAnAnswer() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let center = Center(), store = SatelliteStore(file: file) { try await center.next($0, $1) }
    var changes = 0
    store.onChange = { changes += 1 }
    await center.plan([.failure(URLError(.notConnectedToInternet)), .success(Data("<html>".utf8)), .failure(SatelliteFeed.Busy(seconds: 60)), nil, .failure(URLError(.timedOut))])
    _ = await store.refresh(now: start)
    #expect(store.hasAnswer && store.isUnanswered)
    let before = changes
    _ = await store.refresh(now: start + 900)
    #expect(!store.isUnanswered && changes > before)
    _ = await store.refresh(now: start + 1_800)
    #expect(!store.isUnanswered)
    // The list came, and the positions did not.
    _ = await store.refresh(now: start + 1_860)
    #expect(store.isUnanswered && store.tracks.isEmpty)
}

@Test func theRequestsAreFewAndCoarse() throws {
    let ends = Dictionary(uniqueKeysWithValues: Satellite.all.map { ($0.id, $0.id == "iss" ? start + 7_200 : start + 1e6) }), batches = SatelliteFeed.batches(ends, now: start)
    #expect(batches.flatMap(\.ids).sorted() == Satellite.all.map(\.id).sorted() && batches.count == 7)
    for batch in batches { for id in batch.ids {
        let isLow = Satellite.all.first { $0.id == id }!.orbit == .low
        #expect(batch.every == (isLow ? 2 : 4) && batch.end == (id == "iss" ? start + 7_200 : start + SatelliteFeed.after), "never past the center's own end")
    } }
}

/// Answers in place of the Satellite Situation Center.
private final class StandIn: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        // The test says what to answer with in a header of the session.
        let wish = request.value(forHTTPHeaderField: "X-Answer")!.split(separator: "|").map(String.init)
        // Or with so many bytes, in parts.
        if wish[0] == "bytes" {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: [:])!, cacheStoragePolicy: .notAllowed)
            for sent in stride(from: 0, to: Int(wish[1])!, by: 1_000_000) { client?.urlProtocol(self, didLoad: Data(count: min(1_000_000, Int(wish[1])! - sent))) }
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let headers = wish.count > 1 ? ["Retry-After": wish[1]] : [:]
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Int(wish[0])!, httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("\(request.url!.absoluteString) \(request.value(forHTTPHeaderField: "Accept") ?? "")".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Test func theCenterCanAskForFewerRequests() async throws {
    func ask(_ answer: String) async throws -> String {
        let setup = URLSessionConfiguration.ephemeral
        (setup.protocolClasses, setup.httpAdditionalHeaders) = ([StandIn.self], ["X-Answer": answer])
        return String(decoding: try await SatelliteFeed.fetch(SatelliteFeed.address(.init(ids: ["noaa20", "iss"], every: 2, end: start + 7_200), now: start), now: start, session: URLSession(configuration: setup)), as: UTF8.self)
    }
    #expect(try await ask("200") == "https://sscweb.gsfc.nasa.gov/WS/sscr/2/locations/noaa20,iss/20270101T145000Z,20270101T170000Z/geo/?resolutionFactor=2 application/json")
    for (answer, seconds) in [("429|120", 120.0), ("503|7200", 7_200), ("503|Fri, 01 Jan 2027 15:10:00 GMT", 600), ("429|0", 60), ("429|99999999999", 7 * 86_400)] {
        do {
            _ = try await ask(answer)
            Issue.record("\(answer) is no reply")
        } catch { #expect((error as? SatelliteFeed.Busy)?.seconds == seconds, "\(answer): \(error)") }
    }
    for answer in ["429", "503", "500", "404", "503|soon"] { await #expect(throws: FeedError.self) { try await ask(answer) } }
}

@Test func aReplyTooLargeIsStopped() async throws {
    func ask(_ address: String, bytes: Int) async throws -> Int {
        let setup = URLSessionConfiguration.ephemeral
        (setup.protocolClasses, setup.httpAdditionalHeaders) = ([StandIn.self], ["X-Answer": "bytes|\(bytes)"])
        return try await SatelliteFeed.fetch(address, now: start, session: URLSession(configuration: setup)).count
    }
    let places = SatelliteFeed.address(.init(ids: ["iss"], every: 2, end: start + 7_200), now: start)
    for (address, most) in [(SatelliteFeed.listAddress, SatelliteFeed.largestList), (places, SatelliteFeed.largest)] {
        #expect(try await ask(address, bytes: most) == most)
        await #expect(throws: FeedError.self) { try await ask(address, bytes: most + 1) }
    }
}

@MainActor @Test func theAboutWindowSaysWhatSatellitesAre() {
    let text = About.text.string
    for fact in ["not on the date of the globe", "NASA's Satellite Situation Center", "version 5.43.0", "never past the last point", "gathered on 1 January 2027", "GPM, Terra", "Webb", "Past mission", "every 16 hours"] { #expect(text.contains(fact), "\(fact)") }
    for one in Satellite.table { #expect(text.contains(one.name) && text.contains(one.card) == (one.orbit != nil) && one.operators.allSatisfy(text.contains), "\(one.name)") }
    for one in Satellite.away { #expect(text.contains(one.where!), "\(one.name)") }
    for file in ["README.md", "NOTICE"] { #expect((try? String(contentsOf: URL(filePath: file), encoding: .utf8))?.contains("Satellite Situation Center") == true) }
}

/// The work for the names of satellites and cities in each frame, with a real reply: SATELLITES_FILE=reply.json
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["SATELLITES_FILE"] != nil)) func costOfSatellites() throws {
    let begun = DispatchTime.now().uptimeNanoseconds
    let tracks = try SatelliteFeed.decode(Data(contentsOf: URL(filePath: ProcessInfo.processInfo.environment["SATELLITES_FILE"]!)))
    print("COST reading \(Double(DispatchTime.now().uptimeNanoseconds - begun) / 1e6) ms")
    let marks = layer(tracks), places = PlacesLayer(pixelsPerPoint: 1)
    places.place(layout)
    var costs: [Double] = []
    for frame in 0..<14_400 {
        let time = Double(frame) / 120, moment = view(-1.5 * time), now = Date(timeIntervalSince1970: tracks[0].times[0] + 600 + time)
        let start = DispatchTime.now().uptimeNanoseconds
        update(marks, moment, now: now, at: time, places)
        costs.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
    }
    costs.sort()
    print("COST satellites: median \(costs[7_200]) ms, 99.9% \(costs[14_385]) ms, max \(costs.last!) ms")
}

/// One refresh from NASA: SATELLITES_LIVE=1
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["SATELLITES_LIVE"] != nil)) func asksNASAForSatellites() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let store = SatelliteStore(file: file) { address, now in
        let data = try await SatelliteFeed.fetch(address, now: now)
        print("LIVE \(data.count) bytes unpacked: \(address)")
        return data
    }
    let wait = await store.refresh()
    let known = store.tracks.filter { $0.place(at: Date.now.timeIntervalSince1970) != nil }.count
    print("LIVE \(known) known now, again in \(wait) s")
    #expect(known > 0, "nothing usable came back")
}
