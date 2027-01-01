import AppKit
import SaltCore
import simd
import Testing
@testable import SeaSaltBackground

/// Every look, and the layers that show events in it. Satellites have a style here and may be over any layer.
private func looks(_ body: (Style, [Species]) -> Void) {
    for theme in Theme.allCases { for palette in Palette.allCases { for show in Show.allCases where show != .turns { body(Style(theme: theme, palette: palette), show.species) } } }
}
private func classes(over layers: [Species]) -> [MapClass] {
    let kinds = layers.reduce(into: Set()) { $0.formUnion($1.events) }
    return [.place, .home, .satellite] + (kinds.contains(.storm) ? [.storm] : []) + (kinds.contains(.fire) ? [.fire] : [])
}

/// As seen without one kind of cone: Machado, Oliveira and Fernandes 2009, in full strength, on linear light.
private let eyes: [(name: String, rows: [SIMD3<Double>])] = [
    ("protanopia", [[0.152286, 1.052583, -0.204868], [0.114503, 0.786281, 0.099216], [-0.003882, -0.048116, 1.051998]]),
    ("deuteranopia", [[0.367322, 0.860646, -0.227968], [0.280085, 0.672501, 0.047413], [-0.011820, 0.042940, 0.968881]]),
    ("tritanopia", [[1.255528, -0.076749, -0.178779], [-0.078411, 0.930809, 0.147602], [0.004733, 0.691367, 0.303900]]),
]
private func seen(_ ink: CGColor, _ rows: [SIMD3<Double>]) -> SIMD3<Double> {
    let c = SIMD3(ink.components!.prefix(3).map { Double(toLinear(Float($0))) })
    return okLab(linear: SIMD3(rows.map { min(max(($0 * c).sum(), 0), 1) }))
}

/// OKLab distances: 0.13 for usual eyes and 0.07 for others, and never hue alone.
@Test func theClassesAreApartInEveryLook() {
    var usual = (1.0, ""), other = (1.0, "")
    looks { look, layers in
        let all = classes(over: layers)
        for (i, a) in all.enumerated() { for b in all[(i + 1)...] {
            let (p, q) = (a.ink(over: layers, in: look), b.ink(over: layers, in: look)), what = "\(a) and \(b), \(look.theme) \(look.palette) \(layers)"
            usual = min(usual, (simd_distance(okLab(p), okLab(q)), what)) { $0.0 < $1.0 }
            for eye in eyes { other = min(other, (simd_distance(seen(p, eye.rows), seen(q, eye.rows)), "\(what), \(eye.name)")) { $0.0 < $1.0 } }
        } }
    }
    print("CLASSES closest \(usual), without one kind of cone \(other)")
    #expect(usual.0 >= 0.13, "\(usual)")
    #expect(other.0 >= 0.07, "\(other)")
    for (i, a) in MapClass.allCases.enumerated() { for b in MapClass.allCases[(i + 1)...] {
        func shape(_ one: MapClass) -> Int { switch one.mark { case .dot: 0; case .storm: 1; case .fire: 2; case .satellite: 3 } }
        // A home is a city, so only its size and its value tell it from the others, beside its color.
        #expect(a.isItalic != b.isItalic || shape(a) != shape(b) || (a, b) == (.place, .home) && a.font.pointSize < b.font.pointSize && a.mark.reach < b.mark.reach, "\(a) and \(b)")
    } }
    #expect(MapClass.allCases.filter(\.isItalic) == [.storm, .fire])
    #expect(MapClass.storm.font.fontDescriptor.symbolicTraits.contains(.italic))
}
private func min(_ a: (Double, String), _ b: (Double, String), by isLess: ((Double, String), (Double, String)) -> Bool) -> (Double, String) { isLess(b, a) ? b : a }

@Test func everyClassReadsOnItsPage() {
    for theme in Theme.allCases { for one in MapClass.allCases { for ink in one.inks(in: theme) {
        #expect(theme.contrast(ink.components!) >= 4.5, "\(one) \(theme): \(theme.contrast(ink.components!))")
        // With 9 to 1 between the line and its casing, one of them has 3 to 1 with whatever is under them.
        if one == .storm { #expect(theme.contrast(MapClass.line(ink, on: theme).components!) >= 9) }
    } } }
}

/// The ink follows only from the look and the layers, and keeps clear of the data's colors.
@Test func theInksKeepAwayFromTheData() {
    var least: [MapClass: (Double, String)] = [:]
    looks { look, layers in
        for one in classes(over: layers) where one != .place && one != .home {
            let ink = one.ink(over: layers, in: look), apart = MapClass.distance(ink, from: layers, in: look)
            #expect(one.inks(in: look.theme).contains(ink) && one.ink(over: layers, in: look) == ink)
            if apart < least[one]?.0 ?? .infinity { least[one] = (apart, "\(look.theme) \(look.palette) \(layers)") }
        }
    }
    print("DATA closest \(least)")
    for (one, worst) in least { #expect(worst.0 >= MapClass.clearance, "\(one) \(worst)") }
}

private func seconds(_ text: String) -> Double { ISO8601DateFormatter().date(from: text)!.timeIntervalSince1970 }
/// One entry as EONET sends it, each report with its own size.
private func read(_ title: String, _ category: String, _ reports: [(date: String, latitude: Double, size: String)], unit: String) throws -> NaturalEvent {
    let geometry = reports.map { #"{"magnitudeValue": \#($0.size), "magnitudeUnit": \#(unit), "date": "\#($0.date)", "type": "Point", "coordinates": [60, \#($0.latitude)]}"# }
    let reply = #"{"events": [{"id": "x", "title": "\#(title)", "categories": [{"id": "\#(category)"}], "geometry": [\#(geometry.joined(separator: ","))]}]}"#
    return try EventFeed.decode(Data(reply.utf8), now: Date(timeIntervalSince1970: seconds("2026-12-31T00:00:00Z")))[0]
}

@Test func aStormIsOnlyAsStrongAsItsReport() throws {
    let days = ["2026-12-10T00:00:00Z", "2026-12-10T06:00:00Z", "2026-12-10T12:00:00Z", "2026-12-10T18:00:00Z"]
    let storm = try read("Tropical Cyclone A", "severeStorms", zip(days, [(-10.0, "null"), (-11, "63"), (-12, "64"), (-13, "35")]).map { ($0, $1.0, $1.1) }, unit: #""kts""#)
    #expect(days.map { storm.mark(at: seconds($0)) } == [.storm(.unknown, isSouth: true), .storm(.below, isSouth: true), .storm(.hurricane, isSouth: true), .storm(.below, isSouth: true)])
    #expect(storm.mark(at: seconds("2026-12-10T11:59:00Z")) == .storm(.below, isSouth: true), "the next report is not known yet")
    #expect(storm.hectares == 0)
    // Without a unit, or in another one, or without the turn of the south.
    for (unit, size) in [("null", "120"), (#""mph""#, "120"), (#""kts""#, "0"), (#""kts""#, "null")] {
        #expect(try read("Tropical Cyclone A", "severeStorms", days.map { ($0, 12, size) }, unit: unit).mark(at: seconds(days[1])) == .storm(.unknown, isSouth: false), "\(unit) \(size)")
    }
}

@Test func aTrackEndsAtTheTimeShown() throws {
    let days = (1...20).map { String(format: "2026-12-%02dT00:00:00Z", $0) }
    let storm = try read("Tropical Cyclone A", "severeStorms", days.enumerated().map { ($1, Double($0), "40") }, unit: #""kts""#), places = Set(storm.spans[0].fixes.map(\.place))
    for hour in stride(from: 0.0, through: 19 * 24, by: 5) {
        let now = seconds(days[0]) + hour * 3_600, track = storm.track(at: now), known = storm.spans[0].fixes.filter { $0.time <= now && $0.time > now - NaturalEvent.tail }
        #expect(track.map(\.place) == known.reversed().map(\.place) && track.allSatisfy { places.contains($0.place) && (0..<1).contains($0.age) }, "hour \(hour)")
        #expect(track.map(\.age) == track.map(\.age).sorted())
    }
    #expect(days.allSatisfy { storm.line(at: seconds($0)).isEmpty }, "reports a day apart are not joined")
    #expect(storm.track(at: seconds(days[0]) - 1).isEmpty && storm.track(at: seconds(days[19]) + 1).isEmpty)
    #expect(try read("Wildfire in A", "wildfires", [(days[0], 0, "9000")], unit: #""hectare""#).track(at: seconds(days[0]) + 3_600).isEmpty)
}

/// The line joins the reports in order, along the great circle, up to the time shown. It is open across a gap.
@Test func aLineJoinsReportsAndStaysOpenAcrossAGap() throws {
    // Every 6 hours, but for one of 12 after the fifth report.
    let hours = [0, 6, 12, 18, 24, 36, 42, 48, 54, 60], start = seconds("2026-12-10T00:00:00Z")
    let storm = try read("Tropical Cyclone A", "severeStorms", hours.enumerated().map { (ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: start + Double($1) * 3_600)), 3 * Double($0), "40") }, unit: #""kts""#)
    let fixes = storm.spans[0].fixes
    #expect(storm.spans.count == 1 && zip(fixes, fixes.dropFirst()).map { ($1.time - $0.time) / 3_600 }.max() == 12)
    func latitude(_ p: SIMD3<Double>) -> Double { asin(p.y) * 180 / .pi }
    for minute in stride(from: 1, through: 60 * 60, by: 7) {
        let now = start + Double(minute) * 60, line = storm.line(at: now), shown = try #require(storm.place(at: now)?.point)
        #expect(line.allSatisfy { latitude($0.to) <= latitude(shown) + 1e-6 && latitude($0.from) < latitude($0.to) }, "no part is after the time shown")
        #expect(line.allSatisfy { latitude($0.to) <= 12 + 1e-6 || latitude($0.from) >= 15 - 1e-6 }, "no part is across the gap")
        #expect(line.allSatisfy { abs(simd_length($0.from) - 1) < 1e-9 && simd_distance($0.from, $0.to) <= 0.051 })
        // It reaches the storm, but not in the gap.
        #expect((line.last.map { simd_distance($0.to, shown) < 1e-9 } ?? false) == !(24 * 60 + 1...36 * 60).contains(minute), "\(minute)")
        // Nothing else is left out.
        let whole = line.map { latitude($0.to) - latitude($0.from) }.reduce(0, +)
        #expect(abs(whole - (min(latitude(shown), 12) + max(latitude(shown) - 15, 0))) < 1e-6, "\(minute)")
    }
}

@Test func aFireIsAsLargeAsItsReport() throws {
    let day = "2026-12-10T19:00:00Z", noon = seconds("2026-12-10T12:00:00Z")
    for (area, unit, size) in [("5000", "hectare", 0), ("9999", "hectare", 0), ("10000", "hectare", 1), ("49999", "hectare", 1), ("50000", "hectare", 2), ("24000", "acres", 0), ("25000", "acres", 1), ("130000", "acres", 2)] {
        #expect(try read("Wildfire in A", "wildfires", [(day, 0, area)], unit: "\"\(unit)\"").mark(at: noon) == .fire(size), "\(area) \(unit)")
    }
    // A later report does not change an earlier day.
    let fire = try read("Wildfire in A", "wildfires", [(day, 0, "6000"), ("2026-12-11T19:00:00Z", 0, "60000")], unit: #""hectare""#)
    #expect(fire.mark(at: noon) == .fire(0) && fire.mark(at: noon + 86_400) == .fire(2))
    #expect([0, 1, 2].map { Mark.fire($0).reach } == [0, 1, 2].map { Mark.fire($0).reach }.sorted())
}

/// The arms turn the other way south of the equator, and each strength looks different.
@MainActor @Test func theStormsTurnTheirOwnWay() throws {
    let art = NameArt(theme: .night, pixelsPerPoint: 4, font: MapClass.storm.font, ink: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    func pixels(_ mark: Mark) throws -> (width: Int, ink: [Bool]) {
        let image = try #require(art.picture(of: mark)), data = image.dataProvider!.data! as Data
        return (image.width, (0..<image.height).flatMap { y in (0..<image.width).map { data[y * image.bytesPerRow + $0 * 4] > 128 } })
    }
    for strength in [Mark.Strength.unknown, .below, .hurricane] {
        let north = try pixels(.storm(strength, isSouth: false)), south = try pixels(.storm(strength, isSouth: true)), n = north.width
        #expect((0..<n * n).count { north.ink[$0] != south.ink[$0 / n * n + n - 1 - $0 % n] } < n * n / 50)
        #expect((0..<n * n).count { north.ink[$0] != south.ink[$0] } > n * n / 20)
        // North of the equator the upper arm, followed outward, goes from the left over the top to the right: its tip is at the upper right.
        let top = try #require((0..<n).first { y in (0..<n).contains { north.ink[y * n + $0] } }), tip = (0..<n).filter { north.ink[top * n + $0] }
        #expect(tip.reduce(0, +) > tip.count * n / 2)
    }
    let centers = try [Mark.Strength.unknown, .below, .hurricane].map { strength in let p = try pixels(.storm(strength, isSouth: false)); return p.ink[p.width / 2 * p.width + p.width / 2] }
    #expect(centers == [false, false, true])
    let forms = try [Mark.Strength.unknown, .below, .hurricane].map { strength in try pixels(.storm(strength, isSouth: false)).ink.count { $0 } }
    #expect(forms == forms.sorted() && Set(forms).count == 3)
    // At the size on screen, by how much of each pixel is ink: the filled symbol has at least 1.4 times the ink of the open one.
    let usual = NameArt(theme: .night, pixelsPerPoint: 2, font: MapClass.storm.font, ink: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    let areas = try [Mark.Strength.below, .hurricane].map { strength in
        let image = try #require(usual.picture(of: .storm(strength, isSouth: false))), data = image.dataProvider!.data! as Data
        return (0..<image.height).flatMap { y in (0..<image.width).map { Double(data[y * image.bytesPerRow + $0 * 4]) / 255 } }.reduce(0, +)
    }
    print("SYMBOLS filled to open \(areas[1] / areas[0])")
    #expect(areas[1] / areas[0] >= 1.4)
}

@Test func aTitleIsSaidOnce() {
    func words(_ title: String, _ kind: NaturalEvent.Kind) -> [String] {
        let words = NaturalEvent(id: "", name: title, kind: kind, hectares: 0, spans: [], sources: []).words
        return [words.kind, words.name]
    }
    #expect(words("Tropical Cyclone Jenna", .storm) == ["TROPICAL CYCLONE", "Jenna"])
    #expect(words("Super Typhoon Ragasa", .storm) == ["SUPER TYPHOON", "Ragasa"])
    #expect(words("Nor'easter", .storm) == ["SEVERE STORM", "Nor'easter"])
    #expect(words("Hurricane", .storm) == ["SEVERE STORM", "Hurricane"])
    #expect(words("Wildfire in South Sudan, Chad", .fire) == ["WILDFIRE", "South Sudan, Chad"])
    #expect(words("Wildfire Marsh 2, Yuma, Arizona", .fire) == ["WILDFIRE", "Marsh 2, Yuma, Arizona"])
    #expect(words("Prescribed Fire RX Upper Shirts, Boise, Idaho", .fire) == ["PRESCRIBED FIRE", "RX Upper Shirts, Boise, Idaho"], "a planned burn is not a wildfire")
}

@MainActor @Test func aLongNameTakesTwoLinesAtMost() {
    let art = NameArt(theme: .night, pixelsPerPoint: 1, font: MapClass.fire.font)
    func fold(_ name: String) -> [String] { NaturalEvent.fold(name, to: EventsLayer.widest, width: art.width) }
    #expect(fold("Ghana") == ["Ghana"])
    #expect(fold("Central African Republic, South Sudan") == ["Central African Republic,", "South Sudan"])
    #expect(fold("Central African Republic, Democratic Republic…").joined(separator: " ").hasSuffix("…"))
    for name in ["Central African Republic, South Sudan, Sudan, Chad, Cameroon", String(repeating: "W", count: 60), "TXBRR-HFR-FY26-RX-Austin Bayou, Brazoria, Texas", "a b c d e f g h i j k l m n o p q r s t u v w x y z"] {
        let lines = fold(name)
        #expect((1...2).contains(lines.count) && lines.allSatisfy { !$0.isEmpty && art.width($0) <= EventsLayer.widest }, "\(lines)")
    }
}

private let window = FieldWindow(newest: ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-31T07:30:00Z")!)!)
private func layout(_ width: CGFloat, _ height: CGFloat) -> Layout { Layout(size: CGSize(width: width, height: height), free: CGRect(x: 0, y: 70, width: width, height: height - 104)) }
private func center(_ layout: Layout) -> CGPoint { CGPoint(x: layout.center.x / layout.zoom, y: layout.center.y / layout.zoom) }
/// A storm with a report every 6 hours for 4 days, on the 10th day of the window, and the moment of the one in the middle.
private func storm(_ id: String, _ place: (Int) -> (latitude: Double, longitude: Double)) -> NaturalEvent {
    let fixes = (0..<17).map { NaturalEvent.Fix(time: window.oldest.date.timeIntervalSince1970 + 86_400 * (10 + Double($0) / 4), place: NaturalEvent.point(latitude: place($0).latitude, longitude: place($0).longitude), size: 50) }
    return NaturalEvent(id: id, name: "Tropical Cyclone \(id)", kind: .storm, hectares: 0, spans: [.init(start: fixes[0].time, end: fixes[16].time, fixes: fixes)], sources: [])
}
private func middle(_ longitude: Double) -> Engine.Moment { Engine.Moment(species: .rain, phase: 12 / (Double(window.intervals) / 8), window: window, longitude: longitude, saltOpacity: 1) }

/// The home keeps its name whatever is reported beside it, and the event finds another place for its own. A mark is never hidden for the home.
/// Cities give way to all of an event.
@MainActor @Test func homeComesBeforeEventsAndEventsBeforeCities() throws {
    let look = Style(tilt: .equator), home = Place("Home", 5, 60, isHome: true)
    for layout in [layout(1512, 982), layout(900, 1440)] { for latitude in stride(from: -4.0, through: 16, by: 1) {
        let places = PlacesLayer(pixelsPerPoint: 1, look: look, own: [home, Place("Town", latitude, 52), Place("Port", latitude + 4, 57)], cities: .own), events = EventsLayer(pixelsPerPoint: 1, look: look)
        places.place(layout)
        events.place(layout)
        events.events = [storm("A") { (latitude, 60 - 4 + Double($0) / 2) }]
        let moment = middle(60)
        events.update(moment, at: nil, kept: places.kept(for: nil, longitude: 60))
        places.update(longitude: 60, events: events.shown)
        let own = try #require(places.shown.first { $0.name == "Home" }), event = try #require(events.shown.first)
        // At 5 it passes over the home itself.
        #expect(own.opacity == 1 && event.markOpacity == 1 && event.opacity == 1, "\(latitude)")
        // The mark is where the ring was: in the middle of its place, as the shader draws it.
        let at = try #require(Sight(center: center(layout), radius: layout.radius / layout.zoom, longitude: 60, latitude: 0).see(NaturalEvent.point(latitude: latitude, longitude: 60))).point
        let side = 2 * (event.marks[0].width / 2 + NameArt.halo), mark = try #require(events.sublayers?.first?.sublayers?.first { !$0.isHidden && $0.contents != nil && $0.bounds.width == side })
        #expect(hypot(mark.position.x - at.x, mark.position.y - at.y) < 0.01 && hypot(event.anchor.x - at.x, event.anchor.y - at.y) < 0.01)
        #expect(event.marks.count > 1 && !event.box.intersects(own.box))
        for city in places.shown where city.name != "Home" && city.opacity > 0 { for box in [event.box] + event.marks { #expect(!box.insetBy(dx: -10, dy: -10).intersects(city.box), "\(city.name) \(latitude)") } }
    } }
    let places = PlacesLayer(pixelsPerPoint: 1, look: look, own: [home])
    places.place(layout(1512, 982))
    #expect(places.kept(for: nil, longitude: 240) == nil && places.kept(for: nil) == nil)
}

/// A name is there in full or not at all, wherever its event is on the globe, alone or beside others, at rest and after the globe has stopped.
@MainActor @Test func aNameNeverRestsHalfFaded() throws {
    for layout in [layout(1512, 982), layout(900, 1440), layout(1024, 640)] { for tilt in Tilt.allCases {
        let middle0 = center(layout), radius = layout.radius / layout.zoom
        var marks = 0, named = 0, lost = 0
        for latitude in stride(from: -85.0, through: 85, by: 5) { for longitude in stride(from: -85.0, through: 85, by: 5) {
            let layer = EventsLayer(pixelsPerPoint: 1, look: Style(tilt: tilt))
            layer.place(layout)
            layer.events = [storm("Somewhere") { (latitude, longitude + Double($0 - 8) / 4) }, storm("B") { (latitude - 6, longitude + 8 + Double($0 - 8) / 4) }]
            for time in [nil, 0, 0.25, 0.5, 0.75, 1, 1.25, 1.5] as [Double?] {
                layer.update(middle(0), at: time)
                guard time == nil || time == 1.5 else { continue }
                for one in layer.shown {
                    #expect(one.opacity == 0 || one.opacity >= 0.95, "\(latitude) \(longitude) \(one.opacity)")
                    guard one.opacity > 0 else { continue }
                    for x in [one.box.minX, one.box.maxX] { for y in [one.box.minY, one.box.maxY] { #expect(hypot(x - middle0.x, y - middle0.y) < radius - 9) } }
                }
                for (_, beads) in layer.tracksShown { for (i, a) in beads.enumerated() { for b in beads[..<i] {
                    #expect(hypot(a.from.x - b.from.x, a.from.y - b.from.y) > (a.width + b.width) / 2 + 2, "no two beads overlap")
                } } }
                if time == nil, let first = layer.shown.first(where: { $0.name == "Tropical Cyclone Somewhere" }) {
                    marks += 1
                    named += first.opacity > 0 ? 1 : 0
                    if first.opacity == 0, hypot(first.anchor.x - middle0.x, first.anchor.y - middle0.y) < radius * 0.9 { lost += 1 }
                }
            }
        } }
        print("NAMES \(tilt) \(layout.radius / layout.zoom): \(named) of \(marks) marks have one, \(lost) without one are not at the edge")
        #expect(Double(named) > Double(marks) * 0.75 && lost < marks / 50)
    } }
}
