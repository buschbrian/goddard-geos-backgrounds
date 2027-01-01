import AppKit
import Testing
@testable import SeaSaltBackground

private let sizes = [CGSize(width: 1280, height: 800), CGSize(width: 1800, height: 1169), CGSize(width: 3440, height: 1440)]
private func layout(_ size: CGSize) -> Layout { Layout(size: size, free: CGRect(x: 0, y: 70, width: size.width, height: size.height - 104)) }

/// From every side and latitude there are a few names, none meet, and all stay on the globe.
@MainActor @Test func cityNamesStayApartAndOnTheGlobe() {
    for size in sizes {
        let layout = layout(size), middle = CGPoint(x: layout.center.x / layout.zoom, y: layout.center.y / layout.zoom), radius = layout.radius / layout.zoom
        for (tilt, cities) in Tilt.allCases.flatMap({ tilt in CityDensity.allCases.map { (tilt, $0) } }) {
            let places = PlacesLayer(pixelsPerPoint: 1, look: Style(tilt: tilt), cities: cities)
            places.place(layout)
            for longitude in stride(from: 0.0, to: 360, by: 3) {
                places.update(longitude: longitude)
                let all = places.shown
                #expect(all.filter { $0.opacity > 0.9 }.count >= ([.own, .few].contains(cities) ? 0 : 2), "\(tilt) \(cities) \(longitude): \(all.map(\.name))")
                if cities.isCrowded { #expect(all.allSatisfy { a in a.opacity == 1 || hypot(max(abs(a.box.minX - middle.x), abs(a.box.maxX - middle.x)), max(abs(a.box.minY - middle.y), abs(a.box.maxY - middle.y))) > radius - 20 || hypot(a.anchor.x - middle.x, a.anchor.y - middle.y) > radius * 0.9 }, "\(tilt) \(cities) \(longitude): a name half faded away from the edge") }
                for (i, a) in all.enumerated() {
                    for (x, y) in [(a.box.minX, a.box.minY), (a.box.maxX, a.box.minY), (a.box.minX, a.box.maxY), (a.box.maxX, a.box.maxY)] {
                        #expect(hypot(x - middle.x, y - middle.y) < radius, "\(a.name) at \(longitude)")
                    }
                    for b in all[(i + 1)...] where a.opacity > 0.3 && b.opacity > 0.3 { #expect(!a.box.intersects(b.box), "\(a.name) and \(b.name) at \(longitude)") }
                }
            }
        }
    }
}

/// Names fade as the globe turns. At the Fast speed a frame turns it by a tenth of a degree.
@MainActor @Test(arguments: [CityDensity.standard, .many, .most]) func cityNamesNeverBlink(_ cities: CityDensity) {
    let places = PlacesLayer(pixelsPerPoint: 1, cities: cities)
    places.place(layout(sizes[1]))
    var before: [String: Double] = [:]
    for i in 0...3600 {
        places.update(longitude: Double(i) / 10, at: Double(i) / 60)
        let now = Dictionary(uniqueKeysWithValues: places.shown.map { ($0.name, $0.opacity) })
        if i > 0 { for name in Set(before.keys).union(now.keys) { #expect(abs(before[name, default: 0] - now[name, default: 0]) < (cities.isCrowded ? 0.15 : 0.35), "\(name) at \(Double(i) / 10)") } }
        before = now
    }
    #expect(before.count > 3)
}

/// A dot is where the shader draws that place, and a reported event has the room it needs.
@MainActor @Test func aCityIsWhereItIsAndGivesWayToEvents() throws {
    let places = PlacesLayer(pixelsPerPoint: 1, look: Style(tilt: .equator)), layout = layout(sizes[1])
    places.place(layout)
    places.update(longitude: 36.81)
    let nairobi = try #require(places.shown.first { $0.name == "Nairobi" })
    #expect(abs(nairobi.anchor.x - layout.center.x / layout.zoom) < 0.1 && nairobi.opacity == 1)
    places.update(longitude: 36.81, events: [nairobi])
    #expect(!places.shown.contains { $0.name == "Nairobi" })
    #expect(Set(Place.all.map(\.name)).count == Place.all.count)
}

@MainActor @Test func moreCitiesAddToTheOnesBefore() {
    let lists = CityDensity.allCases.map { $0.places.map(\.name) }
    #expect(lists.map(\.count) == [0, 16, 38, 199, 561])
    for (less, more) in zip(lists, lists.dropFirst()) { #expect(Array(more.prefix(less.count)) == less) }
    #expect(Set(lists[4]).count == lists[4].count && CityDensity.most.places.allSatisfy { abs($0.latitude) <= 90 && abs($0.longitude) <= 180 })
    let seen = CityDensity.allCases.map { cities in
        let places = PlacesLayer(pixelsPerPoint: 1, cities: cities)
        places.place(layout(sizes[1]))
        return stride(from: 0.0, to: 360, by: 30).map { places.update(longitude: $0); return places.shown.count }.reduce(0, +)
    }
    #expect(seen == seen.sorted() && Set(seen).count == 5 && seen[0] == 0, "\(seen)")
}

/// Every other name gives way to it, a person's own too, and its color reads on every page and over its own rim.
@MainActor @Test func homeComesBeforeEveryOtherCity() {
    for cities in CityDensity.allCases {
        let places = PlacesLayer(pixelsPerPoint: 1, look: Style(tilt: .north), own: [Place("Murray", 40.67, -111.89), Place("Millcreek", 40.69, -111.88, isHome: true)], cities: cities)
        places.place(layout(sizes[1]))
        places.update(longitude: -111)
        let names = places.shown.filter { $0.opacity > 0.9 }.map(\.name)
        #expect(names.first == "Millcreek" && !names.contains("Murray") && !names.contains("Salt Lake City") && (names.count == 1) == (cities == .own), "\(cities): \(names)")
    }
    for theme in Theme.allCases { #expect(theme.contrast(theme.home.components!) >= 4.5, "\(theme)") }
}

/// A home is shown in full at some time in each turn, on every screen and wherever it is, whatever the view was before, also with a long name, large words and a small globe.
@MainActor @Test func theViewShowsHome() {
    #expect(Tilt.south.showing(latitude: 40.69) == .north && Tilt.north.showing(latitude: 40.69) == .north && Tilt.south.showing(latitude: -33.9) == .south)
    for size in sizes + [CGSize(width: 1080, height: 1920), CGSize(width: 1920, height: 1080)] {
        for latitude in stride(from: -90.0, through: 90, by: 5) {
            for (view, arrangement) in Set(Tilt.allCases.map { $0.showing(latitude: latitude) }).flatMap({ view in [Arrangement(), Arrangement(text: .large), Arrangement(globe: .small)].map { (view, $0) } }) {
                let places = PlacesLayer(pixelsPerPoint: 1, look: Style(tilt: view), own: [Place("San Fernando del Valle", latitude, 20, isHome: true)], cities: .own)
                places.place(Layout(size: size, free: CGRect(x: 0, y: 70, width: size.width, height: size.height - 104), arrangement: arrangement))
                places.update(longitude: 20)
                #expect(places.shown.first?.opacity == 1, "\(size) \(latitude) \(view) \(arrangement): \(places.shown.first?.opacity ?? 0)")
            }
        }
    }
}

/// While they fade too, at 60 and at 120 frames a second and the Normal speed: 360 degrees in 240 seconds.
@MainActor @Test func namesThatTakeTurnsNeverCross() {
    for (cities, rate) in [(CityDensity.many, 60.0), (.most, 60), (.most, 120)] {
        let places = PlacesLayer(pixelsPerPoint: 1, cities: cities)
        places.place(layout(sizes[1]))
        for i in 0..<Int(240 * rate) {
            places.update(longitude: Double(i) / rate * 1.5, at: Double(i) / rate)
            let all = places.shown.filter { $0.opacity > 0.15 }
            for (i, a) in all.enumerated() { for b in all[(i + 1)...] where a.box.intersects(b.box) { Issue.record("\(a.name) \(a.opacity) and \(b.name) \(b.opacity), \(cities)") } }
        }
    }
}

/// Millcreek is beside Salt Lake City, which gives way to it.
@MainActor @Test func yourOwnCityComesFirst() {
    for own in [[], [Place("Millcreek", 40.69, -111.88)]] {
        let places = PlacesLayer(pixelsPerPoint: 1, look: Style(tilt: .north), own: own)
        places.place(layout(CGSize(width: 1800, height: 1169)))
        places.update(longitude: -111)
        let names = places.shown.filter { $0.opacity > 0.9 }.map(\.name)
        #expect(names.contains("Millcreek") == !own.isEmpty && names.contains("Salt Lake City") == own.isEmpty, "\(names)")
    }
}
