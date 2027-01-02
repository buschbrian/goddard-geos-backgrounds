import AppKit
import Metal
import SaltCore
import Testing
@testable import SeaSaltBackground

private let home = Place("Millcreek", 40.69, -111.88, isHome: true), ogden = Place("Ogden", 41.22, -111.97), suva = Place("Suva", -18.13, 178.44)
private func wrapped(_ degrees: Double) -> Double { degrees.remainder(dividingBy: 360) }

/// One frame after another at 120 a second, beside an engine that never flies.
@MainActor private final class Watch {
    let engine: Engine, usual: Engine, rate: Double
    private(set) var time = 0.0, all: [(time: Double, moment: Engine.Moment, usual: Engine.Moment)] = []
    init(_ engine: Engine, _ usual: Engine, rate: Double = 120) {
        (self.engine, self.usual, self.rate) = (engine, usual, rate)
        step()
    }
    func step() {
        all.append((time, engine.advance(to: time), usual.advance(to: time)))
        time += 1 / rate
    }
    func run(_ seconds: Double) { for _ in 0..<Int(seconds * rate) { step() } }
    var last: Engine.Moment { all.last!.moment }
    /// The largest change of speed between two frames, in degrees a second and as a part of the zoom.
    var jolt: (longitude: Double, latitude: Double, zoom: Double) {
        func worst(_ value: (Engine.Moment) -> Double, _ gap: (Double, Double) -> Double) -> Double {
            let v = all.map { value($0.moment) }
            return (2..<v.count).map { abs(gap(v[$0], v[$0 - 1]) - gap(v[$0 - 1], v[$0 - 2])) * rate }.max() ?? 0
        }
        return (worst(\.longitude) { wrapped($0 - $1) }, worst({ $0.view?.latitude(from: .south) ?? -14 }, -), worst({ log($0.view?.zoom ?? 1) }, -))
    }
}

@MainActor private func watch(layers: [Species] = [.salt], at phase: Double = 0.3, _ body: @MainActor (Watch) async throws -> Void) async throws {
    try await withEngine(layers, show: .salt) { engine in
        try await withEngine([.salt], show: .salt) { usual in
            for e in [engine, usual] { e.seek(phase) }
            try await body(Watch(engine, usual))
        }
    }
}

@MainActor @Test(arguments: [0.05, 0.3, 0.55, 0.8]) func aFlightIsSmoothAndEndsWhereTheGlobeWouldBe(_ phase: Double) async throws {
    for place in [home, suva] { try await watch(at: phase) { w in
        w.run(0.5)
        let start = w.last.longitude
        w.engine.fly(to: place)
        w.run(4.1)
        #expect(abs(wrapped(w.last.longitude - place.longitude)) < 1e-6 && w.last.view?.latitude(from: .south) == place.latitude && w.last.view?.zoom == Flight.closest)
        let path = w.all.map { $0.moment.longitude }, way = zip(path, path.dropFirst()).map { wrapped($1 - $0) }.reduce(0, +)
        #expect(abs(way) < 190 && abs(wrapped(start + way - place.longitude)) < 1, "the short way: \(way)")
        w.run(19.5)
        #expect(abs(wrapped(w.last.longitude - place.longitude)) < 1e-6 && w.last.view?.isLeaving == false, "it stays")
        w.run(5)
        #expect(w.engine.flight == nil && w.last.view == nil)
        for (time, now, usual) in w.all {
            #expect(now.phase == usual.phase && now.label == usual.label, "the data goes on at \(time)")
            if now.view == nil { #expect(now.longitude == usual.longitude) }
        }
        #expect(w.jolt.longitude < 2 && w.jolt.latitude < 1 && w.jolt.zoom < 0.03, "\(w.jolt)")
    } }
}

/// Chosen again at any time it slows down, turns and goes back. From one city to another it goes by way of the globe.
@MainActor @Test func aFlightTurnsAroundSmoothly() async throws {
    for seconds in [0.02, 0.7, 1.6, 2.4, 3.8, 9] { try await watch { w in
        w.engine.fly(to: home)
        w.run(seconds)
        w.engine.fly(to: home)
        #expect(w.engine.destination == nil)
        w.run(0.9)
        w.engine.fly(to: home)
        #expect(home.isSame(w.engine.destination))
        w.run(5.5)
        #expect(w.last.view?.zoom == Flight.closest, "\(seconds)")
        w.engine.fly(to: suva)
        #expect(suva.isSame(w.engine.destination))
        w.run(4.1)
        #expect(suva.isSame(w.last.view?.place))
        w.run(4)
        #expect(abs(wrapped(w.last.longitude - suva.longitude)) < 1e-6)
        w.engine.flyBack()
        w.run(4.5)
        #expect(w.engine.flight == nil && w.last.longitude == w.all.last!.usual.longitude)
        #expect(w.jolt.longitude < 5 && w.jolt.latitude < 2 && w.jolt.zoom < 0.1, "\(seconds): \(w.jolt)")
    } }
}

/// The view goes on without a jump while the layer changes, the loop restarts, the data is paused or the Mac sleeps.
@MainActor @Test func nothingElseDisturbsAFlight() async throws {
    try await watch(layers: [.salt, .dust], at: 0.985) { w in
        w.engine.fly(to: home)
        w.run(1)
        w.engine.show = .dust
        w.run(4)
        #expect(w.last.phase < 0.1 && w.last.species == .dust && w.last.view?.zoom == Flight.closest)
        w.engine.jump(to: 0.5)
        w.run(1)
        w.engine.paused = true
        let phase = w.last.phase
        #expect(!w.engine.isStill)
        w.run(24)
        #expect(w.engine.isStill && w.last.phase == phase && w.last.view == nil)
        w.engine.fly(to: home)
        #expect(!w.engine.isStill)
        w.run(3)
        #expect(w.last.saltOpacity == 1)
        #expect(w.jolt.longitude < 4 && w.jolt.zoom < 0.03, "\(w.jolt)")
        // Asleep for an hour, it is where it was.
        let before = w.last.view!.zoom, after = w.engine.advance(to: w.time + 3600).view!.zoom
        #expect(abs(after - before) < 0.1)
    }
    // A first load has no data, and its globe flies all the same.
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let engine = Engine(stores: [try FieldStore(folder: folder)])
    engine.fly(to: home)
    var moment = engine.advance(to: 0)
    for i in 1...600 { moment = engine.advance(to: Double(i) / 120) }
    #expect(moment.isWaiting && abs(wrapped(moment.longitude - home.longitude)) < 1e-6)
}

/// A second screen asks for moments a little earlier and later than the first.
@MainActor @Test func twoScreensSeeOneFlight() async throws {
    try await watch { w in
        w.engine.fly(to: home)
        var last: Engine.Moment?
        for i in 0..<Int(30 * 120) {
            for late in [0.0, 0.004, -0.003] {
                let moment = w.engine.advance(to: w.time + Double(i) / 120 + late)
                if let last { #expect(abs(wrapped(moment.longitude - last.longitude)) < 1.5 && abs((moment.view?.zoom ?? 1) - (last.view?.zoom ?? 1)) < 0.05) }
                last = moment
            }
        }
        #expect(w.engine.flight == nil)
    }
}

/// With Reduce Motion the globe is never seen on the way.
@MainActor @Test func reduceMotionFadesInsteadOfFlying() async throws {
    try await watch { w in
        w.engine.cutsFlights = true
        w.engine.fly(to: home)
        w.run(23)
        #expect(w.engine.flight == nil && w.all.contains { $0.moment.view?.zoom == Flight.closest && $0.moment.view?.opacity == 1 })
        for (a, b) in zip(w.all, w.all.dropFirst()) {
            let now = b.moment.view, before = a.moment.view
            #expect([1, Flight.closest].contains(now?.zoom ?? 1) && [0, 1].contains(now?.share ?? 0))
            #expect(abs((now?.opacity ?? 1) - (before?.opacity ?? 1)) < 0.05)
            if (now?.zoom ?? 1) != (before?.zoom ?? 1) { #expect(now!.opacity < 0.01 || before!.opacity < 0.01) }
        }
    }
}

/// The names keep off one another and fade on the whole flight, and the city visited has its name for the whole stay, whatever is beside it.
/// Turned on during a visit, Reduce Motion holds for the rest of it.
@MainActor @Test func reduceMotionReachesAFlightUnderWay() async throws {
    for (seconds, isBack) in [(2.0, false), (10, false), (2, true)] {
        try await watch { w in
            w.engine.fly(to: home)
            w.run(seconds)
            if isBack { w.engine.flyBack(); w.run(1) }
            w.engine.cutsFlights = true
            #expect(isBack ? w.engine.flight == nil : w.engine.flight?.isCut == true && w.engine.destination?.isSame(home) == true)
            w.run(23)
            #expect(w.engine.flight == nil)
        }
    }
}

@MainActor @Test(arguments: [(CityDensity.standard, home), (.many, home), (.most, home), (.standard, ogden), (.most, ogden)]) func namesHoldOnAFlight(_ cities: CityDensity, _ place: Place) async throws {
    try await watch { w in
        let size = CGSize(width: 1800, height: 1169), layout = Layout(size: size, free: CGRect(x: 0, y: 70, width: size.width, height: size.height - 104))
        let places = PlacesLayer(pixelsPerPoint: 1, own: [ogden, home], cities: cities), middle = CGPoint(x: layout.center.x / layout.zoom, y: layout.center.y / layout.zoom)
        places.place(layout)
        var before: [String: Double]?, most = 0
        @MainActor func look(_ seconds: Double, _ check: ([EventsLayer.Shown]) -> Void = { _ in }) {
            for _ in 0..<Int(seconds * w.rate) {
                w.step()
                places.update(longitude: w.last.longitude, view: w.last.view, at: w.time)
                let all = places.shown, now = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0.opacity) })
                if let before { for name in Set(before.keys).union(now.keys) { #expect(abs(before[name, default: 0] - now[name, default: 0]) < 0.35, "\(name) at \(w.time)") } }
                before = now
                let seen = all.filter { $0.opacity > 0.3 }
                for (i, a) in seen.enumerated() { for b in seen[(i + 1)...] { #expect(!a.box.intersects(b.box), "\(a.name) and \(b.name) at \(w.time)") } }
                check(all)
            }
        }
        look(1)
        w.engine.fly(to: place)
        look(4.5)
        look(19) { all in
            let own = all.first { $0.name == place.name }
            #expect(own?.opacity == 1 && abs((own?.anchor.x ?? 0) - middle.x) < 0.01 && abs((own?.anchor.y ?? 0) - middle.y) < 0.01)
            most = max(most, all.filter { $0.opacity == 1 }.count)
        }
        look(8)
        #expect(w.engine.flight == nil && (cities != .most || most > 5), "\(most)")
        #expect(places.kept(for: w.last.view) == nil)
    }
}

/// A storm reported over the city makes room for its name, and comes back after the visit.
@MainActor @Test func eventsMakeRoomForTheCityVisited() async throws {
    try await watch { w in
        let size = CGSize(width: 1800, height: 1169), layout = Layout(size: size, free: CGRect(x: 0, y: 70, width: size.width, height: size.height - 104))
        let places = PlacesLayer(pixelsPerPoint: 1, own: [home]), names = EventsLayer(pixelsPerPoint: 1)
        let fixes = [0.0, 4e9].map { NaturalEvent.Fix(time: $0, place: NaturalEvent.point(latitude: 41, longitude: -111.5)) }
        names.events = [NaturalEvent(id: "1", name: "A storm", kind: .storm, hectares: 0, spans: [.init(start: 0, end: 4e9, fixes: fixes)], sources: [])]
        places.place(layout)
        names.place(layout)
        var moment = w.last
        moment.longitude = home.longitude
        for view in [nil, Flight.View(place: home), nil] as [Flight.View?] {
            moment.view = view
            for _ in 0..<240 {
                w.step()
                names.update(moment, at: w.time, kept: places.kept(for: view))
                places.update(longitude: moment.longitude, view: view, events: names.shown, at: w.time)
            }
            // The storm stays where it is, and its name goes to another side.
            let storm = try #require(names.shown.first { $0.markOpacity > 0.9 })
            guard view != nil else { continue }
            let city = try #require(places.shown.first { $0.name == "Millcreek" })
            #expect(city.opacity == 1 && (storm.opacity == 0 || !storm.box.intersects(city.box)))
        }
    }
}

private let size = CGSize(width: 1200, height: 1200), layout = Layout(size: size, free: CGRect(origin: .zero, size: size))

@MainActor private func picture(_ painter: Painter, _ view: Flight.View?) throws -> [UInt8] {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let moment = Engine.Moment(phase: 0, longitude: home.longitude, view: view, saltOpacity: 0)
    return [UInt8](try #require(painter.snapshot(moment, store: try FieldStore(folder: folder), layout: layout, size: size, scale: 1, labels: nil)).dataProvider!.data! as Data)
}

/// Borders, names and the globe itself agree up close, and outside the disc nothing changes.
@MainActor @Test func aCloserViewKeepsItsPlacesAndItsDisc() throws {
    let painter = try Painter(earth: URL(filePath: "Resources/black-marble-2016.jpg"), borders: URL(filePath: "Resources/borders-50m.bin"), widestGlobe: 1200, format: .bgra8Unorm)
    let zoom = 3.0, view = Flight.View(place: home, zoom: zoom), width = Int(size.width)
    for theme in [Theme.night, .day] {
        painter.style = Style(theme: theme, tilt: .north)
        painter.showsBorders = true
        let close = try picture(painter, view)
        painter.showsBorders = false
        let bare = try picture(painter, view)
        let sight = Sight(center: layout.center, radius: layout.radius, longitude: home.longitude, latitude: home.latitude, zoom: zoom)
        func differs(_ latitude: Double, _ longitude: Double) -> Int {
            let at = sight.see(NaturalEvent.point(latitude: latitude, longitude: longitude))!.point, x = Int(at.x), y = Int(size.height - at.y)
            return (y - 5...y + 5).map { row in (x - 5...x + 5).filter { let i = (row * width + $0) * 4; return close[i..<i + 4] != bare[i..<i + 4] }.count }.reduce(0, +)
        }
        for longitude in [-100.0, -110, -115] { #expect((11...33).contains(differs(49, longitude)), "\(theme) \(longitude): \(differs(49, longitude))") }
        #expect(differs(44, -105) == 0)
        // The whole globe from the same side.
        let whole = try picture(painter, Flight.View(place: home, zoom: 1)), barely = try picture(painter, Flight.View(place: home, zoom: 1.00001))
        var outside = 0, far = 0
        for i in 0..<whole.count / 4 {
            let r = hypot(Double(i % width) + 0.5 - layout.center.x, Double(i / width) + 0.5 - (size.height - layout.center.y)) / layout.radius
            for k in i * 4..<i * 4 + 3 {
                if r > 1.01, abs(Int(close[k]) - Int(whole[k])) > 1 { outside += 1 }
                if r < 0.95, abs(Int(barely[k]) - Int(whole[k])) > 8 { far += 1 }
            }
        }
        #expect(outside == 0 && far < 50 && close != whole, "\(theme): \(outside) outside, \(far) at the start of a flight")
    }
    // By day dark forest in Oregon is land, and the sea beside it is not.
    func color(_ latitude: Double, _ longitude: Double) throws -> [Int] {
        let at = Sight(center: layout.center, radius: layout.radius, longitude: home.longitude, latitude: home.latitude, zoom: zoom).see(NaturalEvent.point(latitude: latitude, longitude: longitude))!.point
        let all = try picture(painter, view), i = (Int(size.height - at.y) * width + Int(at.x)) * 4
        return all[i..<i + 3].map(Int.init)
    }
    let forest = try color(43.8, -122.3), desert = try color(43.5, -119), sea = try color(40, -126)
    #expect(abs(forest[2] - desert[2]) < 12 && desert[2] - sea[2] > 20, "\(forest) \(desert) \(sea)")
}

@MainActor @Test func theMenuFlies() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let engine = Engine(stores: try Species.allCases.map { try FieldStore(species: $0, folder: folder.appending(path: $0.folderName)) })
    func flights(_ own: [Place]) -> [NSMenuItem] {
        func every(_ items: [NSMenuItem]) -> [NSMenuItem] { items.flatMap { [$0] + every($0.submenu?.items ?? []) } }
        let all = every(MenuContents(engine: engine, own: own).items()), keys = all.map(\.keyEquivalent).filter { !$0.isEmpty }
        #expect(Set(keys).count == keys.count)
        return all.filter { [#selector(App.flyToCity), #selector(App.flyBack)].contains($0.action) }
    }
    #expect(flights([]).isEmpty && flights([ogden]).map(\.title) == ["Fly Here"])
    #expect(flights([ogden, home]).map(\.title) == ["Fly Here", "Fly Here", "Fly Home"] && flights([ogden, home]).map(\.tag) == [0, 1, 1])
    engine.fly(to: home)
    #expect(flights([ogden, home]).map(\.title) == ["Fly Here", "Fly Here", "Fly Home", "Back to the Globe"] && flights([ogden, home]).map(\.state) == [.off, .on, .on, .off])
    engine.flyBack()
    #expect(!flights([home]).contains { $0.state == .on || $0.title == "Back to the Globe" })
}

/// GPU time of a frame at 3600 by 2338 of the whole globe and closer, from real fields: FLIGHT_COST=FOLDER ./test.sh --filter whatAFlightCosts
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["FLIGHT_COST"] != nil)) func whatAFlightCosts() throws {
    let folder = URL(filePath: ProcessInfo.processInfo.environment["FLIGHT_COST"]!), device = try #require(MTLCreateSystemDefaultDevice())
    var message = [CChar](repeating: 0, count: 512)
    let renderer = try #require(salt_renderer_create(Unmanaged.passUnretained(device).toOpaque(), UInt64(MTLPixelFormat.bgr10a2Unorm.rawValue), &message, 512))
    defer { salt_renderer_destroy(renderer) }
    let image = try #require(NSImage(contentsOfFile: "Resources/black-marble-2016.jpg")?.cgImage(forProposedRect: nil, context: nil, hints: nil))
    let earth = CGContext(data: nil, width: 7344, height: 3672, bitsPerComponent: 8, bytesPerRow: 7344 * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    earth.draw(image, in: CGRect(x: 0, y: 0, width: 7344, height: 3672))
    #expect(salt_renderer_set_lights(renderer, earth.data!.assumingMemoryBound(to: UInt8.self), 7344, 3672))
    let rings = [UInt8](try Data(contentsOf: URL(filePath: "Resources/land-50m.bin")))
    #expect(salt_renderer_set_land(renderer, rings, rings.count, 3672, 1836))
    let lines = [UInt8](try Data(contentsOf: URL(filePath: "Resources/borders-50m.bin")))
    #expect(salt_renderer_set_borders(renderer, lines, lines.count))
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgr10a2Unorm, width: 3600, height: 2338, mipmapped: false)
    (d.usage, d.storageMode) = (.renderTarget, .private)
    let texture = try #require(device.makeTexture(descriptor: d))
    for (layers, theme) in [([.salt], .night), ([.salt], .day), ([.rain], .night), ([.salt, .dust], .night)] as [([Species], Theme)] {
        let style = Style(theme: theme)
        salt_renderer_prepare(renderer, style.core(layers: 1).look, style.globe.core, false)
        var kept: [[Data]] = []
        for species in layers {
            let place = folder.appending(path: species.folderName), names = try FileManager.default.contentsOfDirectory(atPath: place.path).filter { $0.hasSuffix(".f16") }.sorted()[120...121]
            let pair = try names.map { try Data(contentsOf: place.appending(path: $0)) }
            var motion = Data(count: Int(SALT_MOTION_VALUES) * 2)
            motion.withUnsafeMutableBytes { m in pair[0].withUnsafeBytes { a in pair[1].withUnsafeBytes { b in
                salt_motion(species.core, a.bindMemory(to: UInt16.self).baseAddress, b.bindMemory(to: UInt16.self).baseAddress, m.bindMemory(to: UInt16.self).baseAddress)
            } } }
            kept.append(pair + [motion])
        }
        var frames = zip(layers, kept).map { species, data in
            var f = SaltFrame()
            f.layer = species.core
            // Kept as long as the test runs.
            let at = data.map { ($0 as NSData).bytes.assumingMemoryBound(to: UInt16.self) }
            (f.fieldA, f.fieldB, f.motion, f.motionBefore, f.motionAfter) = (at[0], at[1], at[2], at[2], at[2])
            (f.idA, f.idB, f.idMotion, f.idBefore, f.idAfter, f.mix, f.saltOpacity) = (1, 2, 1, 1, 1, 0.5, 1)
            (f.centerX, f.centerY, f.radius, f.borderWidth) = (1800, 1169, 1035, 1.2)
            (f.style, f.globe, f.page, f.scaleTop) = (style.core(layers: layers.count), style.globe.core, theme.page, layers.count > 1 ? Species.sharedTop : 0)
            return f
        }
        var times: [[Double]] = [[], [], []]
        withExtendedLifetime(kept) { frames.withUnsafeMutableBufferPointer { frames in
            if frames.count > 1 { frames[0].second = UnsafePointer(frames.baseAddress! + 1) }
            for i in 0..<900 {
                frames[0].zoom = [1, 2, Float(Flight.closest)][i % 3]
                (frames[0].centerLongitude, frames[0].centerLatitude) = i % 3 == 2 ? (-111.88, 40.69) : (Float(i), 30)
                let time = ContinuousClock().measure { salt_renderer_draw(renderer, Unmanaged.passUnretained(texture as AnyObject).toOpaque(), frames.baseAddress!) }
                if i >= 150 { times[i % 3].append(Double(time.components.attoseconds) / 1e15) }
            }
        } }
        print("FLIGHT COST \(layers.map(\.name)) \(theme): whole globe, twice as close, closest", times.map { ($0.sorted()[$0.count / 2] * 100).rounded() / 100 }, "ms")
    }
}
