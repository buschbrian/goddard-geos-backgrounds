import Foundation
import SaltCore
import Testing
@testable import SeaSaltBackground

private func time(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private func apart(_ a: Double, _ b: Double) -> Double { abs((a - b).remainder(dividingBy: 360)) }

@Test func theSunIsWhereTheAlmanacPutsIt() {
    // The equinoxes and solstices of 2026, to the minute.
    for (moment, latitude) in [("2026-03-20T14:46:00Z", 0.0), ("2026-06-21T08:25:00Z", 23.44), ("2026-09-23T00:05:00Z", 0), ("2026-12-21T20:50:00Z", -23.44)] {
        #expect(abs(Sun(at: time(moment)).latitude - latitude) < 0.05, "\(moment) \(Sun(at: time(moment)))")
    }
    // At noon UTC the equation of time is all that keeps it from longitude 0: 14.2 minutes slow in February, 16.4 fast in November.
    #expect(apart(Sun(at: time("2026-02-11T12:00:00Z")).longitude, 3.55) < 0.1)
    #expect(apart(Sun(at: time("2026-11-03T12:00:00Z")).longitude, -4.11) < 0.1)
    for day in 0..<730 {
        let noon = time("2026-01-01T12:00:00Z").addingTimeInterval(Double(day) * 86_400), sun = Sun(at: noon)
        #expect(abs(sun.longitude) < 4.2 && abs(sun.latitude) < 23.45)
        // 15 degrees west in an hour, across the date line too.
        let hour = Double(day % 24) * 3600, before = Sun(at: noon.addingTimeInterval(hour)), after = Sun(at: noon.addingTimeInterval(hour + 3600))
        #expect(apart(before.longitude - 15, after.longitude) < 0.01 && abs(after.longitude) <= 180)
    }
}

@Test func theSunIsDrawnOnlyWhenItCanBeFollowed() {
    let shown = time("2026-12-19T16:30:00Z"), now = time("2027-01-01T15:00:00Z")
    func drawn(_ daylight: Daylight, _ seconds: Double = 8, reduces: Bool = false) -> Date? { daylight.time(shown: shown, now: now, secondsPerDay: seconds, reducesMotion: reduces) }
    #expect([2, 8, 40].map { drawn(.off, $0) } == [nil, nil, nil])
    #expect([2, 8, 40, .infinity].map { drawn(.shown, $0) } == [nil, shown, shown, shown])
    #expect(drawn(.shown, 40, reduces: true) == nil && Daylight.shown.time(shown: nil, now: now, secondsPerDay: 8, reducesMotion: false) == nil)
    #expect(drawn(.now, 2, reduces: true) == now)
}

@MainActor @Test func theSunFollowsTheTimeShown() async throws {
    try await withEngine([.salt], show: .salt) { engine in
        let window = try #require(engine.window)
        #expect(window.date(at: 0) == window.oldest.date && window.date(at: 1) == window.newest.date)
        engine.seek(100.25 / 239)
        #expect(engine.advance(to: 0).sun == nil, "off unless chosen")
        engine.daylight = .shown
        let moment = engine.advance(to: 0), sun = Sun(at: window.oldest.advanced(by: 100).date.addingTimeInterval(2700)), drawn = try #require(moment.sun)
        #expect(apart(drawn.longitude, sun.longitude) < 0.01 && abs(drawn.latitude - sun.latitude) < 0.01)
        engine.secondsPerDay = 2
        #expect(engine.advance(to: 0).sun == nil)
        engine.paused = true
        #expect(engine.advance(to: 0).sun == nil, "a pause at the Fast speed does not turn the day on")
        engine.secondsPerDay = 8
        #expect(engine.advance(to: 0).sun != nil)
        engine.cutsFlights = true
        #expect(engine.advance(to: 0).sun == nil)
        engine.daylight = .now
        engine.now = { time("2027-01-01T15:00:00Z") }
        #expect(engine.advance(to: 0).sun == Sun(at: time("2027-01-01T15:00:00Z")))
        (engine.paused, engine.cutsFlights, engine.secondsPerDay, engine.daylight) = (false, false, 8, .shown)

        // The loop's last field and its first are 3 hours short of a whole number of days apart. The band glides across.
        engine.seek(0.9995)
        var last = try #require(engine.advance(to: 1).sun), end = Sun(at: .now)
        for i in 1...240 {
            let moment = engine.advance(to: 1 + Double(i) / 60), sun = try #require(moment.sun)
            #expect(apart(sun.longitude, last.longitude) < 6, "frame \(i)")
            (last, end) = (sun, Sun(at: window.date(at: moment.phase)))
        }
        #expect(engine.phase < 0.1 && apart(last.longitude, end.longitude) < 0.1)
    }
}

private let size = CGSize(width: 1200, height: 1200), layout = Layout(size: size, free: CGRect(origin: .zero, size: size))
/// Overhead in the middle of these pictures, and on the other side of the Earth.
private let noon = Sun(latitude: -14, longitude: 20), midnight = Sun(latitude: 14, longitude: -160)

@MainActor private struct Scene {
    let painter: Painter, store: FieldStore
    var view: Flight.View?

    /// With 20 E in the middle, unless the view is of a city. Without a time there is no data.
    func picture(_ sun: Sun?, _ time: ModelStep? = nil) throws -> [UInt8] {
        let moment = Engine.Moment(species: store.species, phase: 0, longitude: view?.place.longitude ?? 20, view: view, saltOpacity: 1, sun: sun, pair: time.map { ($0, $0, 0) })
        return [UInt8](try #require(painter.snapshot(moment, store: store, layout: layout, size: size, scale: 1, labels: nil)).dataProvider!.data! as Data)
    }
    /// Blue, green and red at a place, averaged over 7 by 7 pixels, or the brightest there.
    func color(_ pixels: [UInt8], _ latitude: Double, _ longitude: Double, brightest: Bool = false) -> [Double] {
        let sight = Sight(center: layout.center, radius: layout.radius, longitude: view?.place.longitude ?? 20, latitude: view?.latitude(from: painter.style.tilt) ?? Double(painter.style.tilt.latitude), zoom: view?.zoom ?? 1)
        let at = sight.see(NaturalEvent.point(latitude: latitude, longitude: longitude))!.point, x = Int(at.x), y = Int(size.height - at.y)
        return (0..<3).map { k in
            let all = (y - 3...y + 3).flatMap { row in (x - 3...x + 3).map { Double(pixels[(row * 1200 + $0) * 4 + k]) } }
            return brightest ? all.max()! : all.reduce(0, +) / 49
        }
    }
}

@MainActor private func withScene(_ species: Species = .salt, _ body: @MainActor (Scene) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(Scene(painter: try Painter(earth: URL(filePath: "Resources/black-marble-2016.jpg"), widestGlobe: 1200, format: .bgra8Unorm), store: try FieldStore(species: species, folder: folder)))
}

/// Lights only where the sun is down, on the whole globe and up close.
@MainActor @Test func cityLightsShowOnlyOnTheDarkSide() throws {
    try withScene { scene in
        var scene = scene
        let cairo = Place("Cairo", 30.05, 31.25), desert = (latitude: 25.0, longitude: 28.0)
        for view in [nil, Flight.View(place: cairo, zoom: Flight.closest)] {
            scene.view = view
            let off = try scene.picture(nil), day = try scene.picture(noon), night = try scene.picture(midnight)
            #expect(scene.color(off, 30.05, 31.25, brightest: true)[2] > 200)
            #expect(scene.color(night, 30.05, 31.25, brightest: true)[2] > 200)
            // By day no part of a city is brighter than the desert near it.
            let city = scene.color(day, 30.05, 31.25, brightest: true), land = scene.color(day, desert.latitude, desert.longitude, brightest: true)
            #expect(zip(city, land).allSatisfy { $0 <= $1 + 3 }, "\(city) \(land)")
            // The lights themselves are as bright as with daylight off. Dawn reaches the edge of the globe even at midnight in the middle.
            let changed = stride(from: 0, to: night.count, by: 4).contains { i in
                guard off[i + 2] > 150, abs(Int(night[i + 2]) - Int(off[i + 2])) > 3 else { return false }
                let x = Double(i / 4 % 1200) - layout.center.x, y = Double(i / 4 / 1200) - (size.height - layout.center.y)
                return hypot(x, y) < 0.9 * layout.radius
            }
            #expect(!changed)
        }
    }
}

/// From day to night over open water there is no edge: each pixel is within about a step of the next.
@MainActor @Test func twilightIsSoft() throws {
    try withScene { scene in
        scene.painter.style = Style(globe: .dark, tilt: .equator)
        // The sun sets at 5 W. At 6 S there is only water from 20 W to 10 E.
        let pixels = try scene.picture(Sun(latitude: 0, longitude: -95)), sight = Sight(center: layout.center, radius: layout.radius, longitude: 20, latitude: 0)
        let ends = [-18.0, 9].map { sight.see(NaturalEvent.point(latitude: -6, longitude: $0))!.point }, row = Int(size.height - ends[0].y)
        let blues = (Int(ends[0].x)...Int(ends[1].x)).map { x in (row - 5...row + 5).map { Double(pixels[($0 * 1200 + x) * 4]) }.reduce(0, +) / 11 }
        #expect(blues.count > 200 && blues.first! - blues.last! > 8, "\(blues.count) \(blues.first!) \(blues.last!)")
        // Nothing stands out where the sun sets. It only gets darker.
        #expect(zip(blues, blues.dropFirst()).allSatisfy { abs($0 - $1) < 1.5 } && blues.max()! - blues.first! < 1.5)
    }
}

/// A look changes only the ground. Where the color covers it, day and night are the same to within 2 of 255, and lighter means more on both sides.
@MainActor @Test func theDataHasOneColorByDayAndByNight() throws {
    for species in Species.allCases {
        try withScene(species) { scene in
            let times = (0...8).map { ModelStep(index: 10_000 + $0, offset: species.timeOffset) }
            for (i, time) in times.enumerated() {
                let cells = [Float16](repeating: Float16(salt_scale_value(species.core, Float(i) / 8)), count: Int(SALT_CELLS))
                try scene.store.save(cells.withUnsafeBytes { Data($0) }, for: time)
            }
            // The Sahara and the Atlantic, both without lights.
            for (latitude, longitude) in [(23.0, 10.0), (-10.0, -5.0)] {
                let day = scene.color(try scene.picture(noon, times[8]), latitude, longitude), night = scene.color(try scene.picture(midnight, times[8]), latitude, longitude)
                #expect(zip(day, night).allSatisfy { abs($0 - $1) <= 2 }, "\(species) \(latitude): \(day) \(night)")
                var last = 0.0
                for time in times {
                    let c = scene.color(try scene.picture(noon, time), latitude, longitude).map { toLinear(Float($0 / 255)) }
                    let light = Double(0.0722 * c[0] + 0.7152 * c[1] + 0.2126 * c[2])
                    #expect(light > last, "\(species) \(latitude) at \(time.index - 10_000) of 8")
                    last = light
                }
            }
        }
    }
}

/// The Day theme is sunlit all round.
@MainActor @Test func theDayThemeHasNoNight() throws {
    try withScene { scene in
        for globe in Globe.allCases {
            scene.painter.style = Style(theme: .day, globe: globe)
            let night = try scene.picture(midnight), off = try scene.picture(nil)
            #expect(night == off)
        }
    }
}

/// Perceived lightness from 0 to 100, and the two axes of hue, of an average in blue, green and red.
func lab(_ c: [Double]) -> SIMD3<Double> {
    let b = Double(toLinear(Float(c[0] / 255))), g = Double(toLinear(Float(c[1] / 255))), r = Double(toLinear(Float(c[2] / 255)))
    func f(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : 7.787 * t + 16.0 / 116 }
    let x = f((0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.9505), y = f(0.2126 * r + 0.7152 * g + 0.0722 * b), z = f((0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.089)
    return SIMD3(116 * y - 16, 500 * (x - y), 200 * (y - z))
}
private func difference(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { let d = a - b; return (d * d).sum().squareRoot() }

/// The same ground by day and by night: by day at least half again as light, and no ground at night as light as any by day.
@MainActor @Test func theDaySideIsLighterGround() throws {
    try withScene { scene in
        var scene = scene, darkestDay = 100.0, lightestNight = 0.0, days: [Double] = []
        // Away from towns: two deserts, two forests, the Kalahari, and then from the north the ice of Greenland and the Taiga.
        for (view, land, sea) in [(nil, [(23.0, 10.0), (21.0, 28.0), (-2.0, 23.0), (1.5, 25.0), (-22.0, 21.0)], (-20.0, -5.0)),
                                  (Flight.View(place: Place("Greenland", 72, -40), zoom: 1), [(72, -40), (54, -72)], (50, -35))] as [(Flight.View?, [(Double, Double)], (Double, Double))] {
            scene.view = view
            let middle = view?.place.longitude ?? 20, tilt = view?.place.latitude ?? -14
            let day = try scene.picture(Sun(latitude: tilt, longitude: middle)), night = try scene.picture(Sun(latitude: -tilt, longitude: middle - 180))
            for (latitude, longitude) in land + [sea] {
                let d = lab(scene.color(day, latitude, longitude))[0], n = lab(scene.color(night, latitude, longitude))[0]
                #expect(d > 1.5 * n && d < 19, "\(latitude) \(longitude): \(d) \(n)")
                if (latitude, longitude) != sea { (darkestDay, lightestNight) = (min(darkestDay, d), max(lightestNight, n)); days.append(d) }
            }
        }
        #expect(lightestNight < darkestDay, "\(lightestNight) \(darkestDay)")
        #expect(days.max()! - days.min()! > 4, "the terrain is not flat")
    }
}

/// Faint data is as distinct by day as on the globe without a sun, and never darker than the ground.
@MainActor @Test func faintDataStandsOutByDay() throws {
    for species in Species.allCases {
        try withScene(species) { scene in
            let times = (0...12).map { ModelStep(index: 20_000 + $0, offset: species.timeOffset) }
            for (i, time) in times.enumerated() {
                let cells = [Float16](repeating: Float16(salt_scale_value(species.core, Float(i) / 32)), count: Int(SALT_CELLS))
                try scene.store.save(cells.withUnsafeBytes { Data($0) }, for: time)
            }
            for palette in Palette.allCases {
                scene.painter.style = Style(palette: palette)
                let day = try times.map { try scene.picture(noon, $0) }, off = try times.map { try scene.picture(nil, $0) }
                // The Atlantic, the Sahara and the Congo.
                for (latitude, longitude) in [(-10.0, -5.0), (23, 10), (-2, 23)] {
                    let byDay = day.map { lab(scene.color($0, latitude, longitude)) }, without = off.map { lab(scene.color($0, latitude, longitude)) }
                    let kept = (4...12).map { difference(byDay[$0], byDay[0]) / difference(without[$0], without[0]) }.min()!
                    let dip = byDay.map { $0[0] - byDay[0][0] }.min()!, usual = without.map { $0[0] - without[0][0] }.min()!
                    if latitude == -10 { #expect(kept > 0.85, "\(species) \(palette): \(kept)") }
                    #expect(dip > (palette == .soft ? usual - 0.1 : -0.25), "\(species) \(palette) \(latitude): \(dip) \(usual)")
                }
            }
        }
    }
}

/// Under a layer that covers the whole globe the air outside its edge tells day from night, and no data changes.
@MainActor @Test func aCoveredGlobeTellsDayFromNight() throws {
    try withScene(.allAerosols) { scene in
        scene.painter.style = Style(globe: .dark, tilt: .equator)
        let time = ModelStep(index: 30_000)
        try scene.store.save([Float16](repeating: Float16(Species.allAerosols.top), count: Int(SALT_CELLS)).withUnsafeBytes { Data($0) }, for: time)
        /// The light, how far from the middle in radii, and how far toward the east, of every pixel.
        func lights(_ pixels: [UInt8]) -> [(light: Double, away: Double, east: Double)] {
            (0..<1200 * 1200).map { i in
                let x = (Double(i % 1200) + 0.5 - layout.center.x) / layout.radius, y = (size.height - Double(i / 1200) - 0.5 - layout.center.y) / layout.radius, r = hypot(x, y)
                return (0.0722 * Double(pixels[i * 4]) + 0.7152 * Double(pixels[i * 4 + 1]) + 0.2126 * Double(pixels[i * 4 + 2]), r, x / r)
            }
        }
        // The sun is up in the west of the picture and sets in the middle.
        let on = lights(try scene.picture(Sun(latitude: 0, longitude: -70), time)), off = lights(try scene.picture(nil, time))
        let most = zip(on, off).filter { $0.0.away < 0.985 }.map { abs($0.light - $1.light) }.max()!
        #expect(most <= 2, "\(most)")
        /// The mean just outside the globe, within 60 degrees of east or west.
        func ring(_ side: Double) -> Double {
            let all = on.filter { $0.away > 1.005 && $0.away < 1.05 && $0.east * side > 0.5 }.map(\.light)
            return all.reduce(0, +) / Double(all.count)
        }
        #expect(ring(-1) > 4 * ring(1) && ring(-1) > 60, "\(ring(-1)) \(ring(1))")
        // It ends before the words beside the globe.
        let far = zip(on, off).filter { $0.0.away > 1.13 }.map { abs($0.light - $1.light) }.max()!
        #expect(far < 8, "\(far)")
        // At noon in the middle the whole edge glows, and at midnight none of it.
        let day = lights(try scene.picture(Sun(latitude: 0, longitude: 20), time)), night = lights(try scene.picture(Sun(latitude: 0, longitude: -160), time))
        let edge = day.indices.filter { day[$0].away > 1.01 && day[$0].away < 1.02 }
        #expect(edge.map { day[$0].light }.min()! > 2 * edge.map { night[$0].light }.max()!)
    }
}

/// Up close the sun stands where the clock says. At Millcreek 00:20 UTC is just after sunset, and 15:51 UTC about sunrise.
@MainActor @Test func aVisitHasTheRightHour() throws {
    try withScene { scene in
        var scene = scene
        scene.view = Flight.View(place: Place("Millcreek", 40.69, -111.88), zoom: Flight.closest)
        @MainActor func west(_ text: String) throws -> (light: Double, pixels: [UInt8]) {
            let pixels = try scene.picture(Sun(at: time(text)))
            return (lab(scene.color(pixels, 39.5, -116.5))[0], pixels)
        }
        let morning = try west("2027-01-01T15:51:00Z"), noon = try west("2027-01-01T19:30:00Z"), dusk = try west("2027-01-01T00:20:00Z"), night = try west("2027-01-01T07:00:00Z")
        #expect(noon.light > 1.5 * night.light && morning.light > night.light && morning.light <= noon.light + 0.5)
        // Denver's lights at each hour.
        @MainActor func denver(_ pixels: [UInt8]) -> Double { scene.color(pixels, 39.74, -104.99, brightest: true)[2] }
        #expect(denver(night.pixels) > 200 && denver(dusk.pixels) > 150 && denver(noon.pixels) < 70 && denver(morning.pixels) < 110, "\([night, dusk, noon, morning].map { denver($0.pixels) })")
    }
}
