import AppKit
import Testing
@testable import SeaSaltBackground

private let sizes = [CGSize(width: 1280, height: 800), CGSize(width: 1800, height: 1169), CGSize(width: 3440, height: 1440)]
private func layout(_ size: CGSize) -> Layout { Layout(size: size, free: CGRect(x: 0, y: 70, width: size.width, height: size.height - 104)) }

/// From every side and latitude there are a few names, none meet, and all stay on the globe.
@MainActor @Test func cityNamesStayApartAndOnTheGlobe() {
    for size in sizes {
        let layout = layout(size), middle = CGPoint(x: layout.center.x / layout.zoom, y: layout.center.y / layout.zoom), radius = layout.radius / layout.zoom
        for tilt in Tilt.allCases {
            let places = PlacesLayer(pixelsPerPoint: 1, look: Style(tilt: tilt))
            places.place(layout)
            for longitude in stride(from: 0.0, to: 360, by: 3) {
                places.update(longitude: longitude)
                let all = places.shown
                #expect(all.filter { $0.opacity > 0.9 }.count >= 2, "\(tilt) \(longitude): \(all.map(\.name))")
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
@MainActor @Test func cityNamesNeverBlink() {
    let places = PlacesLayer(pixelsPerPoint: 1)
    places.place(layout(sizes[1]))
    var before: [String: Double] = [:]
    for i in 0...3600 {
        places.update(longitude: Double(i) / 10)
        let now = Dictionary(uniqueKeysWithValues: places.shown.map { ($0.name, $0.opacity) })
        if i > 0 { for name in Set(before.keys).union(now.keys) { #expect(abs(before[name, default: 0] - now[name, default: 0]) < 0.35, "\(name) at \(Double(i) / 10)") } }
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
