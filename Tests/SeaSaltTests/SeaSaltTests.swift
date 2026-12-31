import Foundation
import Metal
import SaltCore
import Testing
@testable import SeaSaltBackground

private let step = ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-15T13:30:00Z")!)!

private func reply(_ species: Species = .salt, days: Double = step.serverDays, change: (inout [Float]) -> Void = { _ in }) -> Data {
    var values = (0..<Int(SALT_CELLS)).map { Float($0 % 1000) / 1000 }
    change(&values)
    var d = Data("Dataset {\n Float32 \(species.variable)[time = 1][lat = 721][lon = 1152];\n} x;\nData:\n".utf8)
    func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.bigEndian) { d.append(contentsOf: $0) } }
    put(UInt32(SALT_CELLS)); put(UInt32(SALT_CELLS))
    var raw = values.map { $0.bitPattern.bigEndian }
    raw.withUnsafeMutableBytes { d.append(contentsOf: $0) }
    put(UInt32(1)); put(UInt32(1)); put(days.bitPattern)
    return d
}

@Test func decodesValuesInPlace() throws {
    let field = try NASAFeed.decode(reply(), of: .salt, expecting: step)
    let halves = field.withUnsafeBytes { Array($0.bindMemory(to: Float16.self)) }
    #expect(halves.count == Int(SALT_CELLS))
    #expect(halves[0] == 0)
    #expect(abs(Float(halves[721]) - 0.721) < 0.0005)
}

@Test func rejectsBadFields() {
    #expect(throws: FeedError.self) { try NASAFeed.decode(reply { $0[5] = 1e15 }, of: .salt, expecting: step) }
    #expect(throws: FeedError.self) { try NASAFeed.decode(reply { $0[5] = .nan }, of: .salt, expecting: step) }
    #expect(throws: FeedError.self) { try NASAFeed.decode(reply(days: step.serverDays + 0.125), of: .salt, expecting: step) }
    #expect(throws: FeedError.self) { try NASAFeed.decode(reply().prefix(5000), of: .salt, expecting: step) }
    #expect(throws: FeedError.self) { try NASAFeed.decode(Data("<html>busy</html>".utf8), of: .salt, expecting: step) }
}

@Test func matchesServerCalendar() {
    // Time value NASA returned for this field, whose contents match the original 13:30 file.
    #expect(step.serverDays == 739966.5625)
    #expect(step.fileName == "20261215_1330.f16")
}

@Test func readsCatalog() throws {
    let das = "Attributes {\n    time {\n        String grads_size \"2453\";\n        String grads_min \"01:30z27feb2026\";\n        String grads_step \"180mn\";\n    }\n}"
    let catalog = try Catalog(das: das)
    #expect(catalog.newest.label == "30 Dec 2026  13:30 UTC")
    #expect(catalog.first.distance(to: step) == 2332)
    #expect(throws: FeedError.self) { try Catalog(das: "Attributes {}") }
}

@Test func blendsOnlyNeighbors() {
    let w = FieldWindow(newest: step)
    #expect(w.steps.count == 136)
    for phase in stride(from: 0.0, through: 1.0, by: 0.001) {
        let p = w.bracket(at: phase)
        #expect(p.a.distance(to: p.b) == 1 && p.a >= w.oldest && p.b <= w.newest && (0...1).contains(p.mix))
    }
    #expect(w.bracket(at: 1).b == w.newest && w.bracket(at: 1).mix == 1)
}

@Test func scaleIsFixedSquareRoot() {
    #expect(salt_scale_position(SALT_LAYER_SEA_SALT, 0) == 0)
    #expect(abs(salt_scale_position(SALT_LAYER_SEA_SALT, 0.01) - 0.2) < 1e-6)
    #expect(salt_scale_position(SALT_LAYER_SEA_SALT, 0.25) == 1 && salt_scale_position(SALT_LAYER_SEA_SALT, 3) == 1)
    var zero = [Float](repeating: 9, count: 4)
    salt_color(SALT_LAYER_SEA_SALT, 0, &zero)
    #expect(zero[3] == 0)
}

@MainActor @Test func newDataWaitsForTheLoopToEnd() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try FieldStore(folder: folder)
    let blank = Data(count: FieldStore.fileSize)
    let old = FieldWindow(newest: step), new = FieldWindow(newest: step.advanced(by: 1))
    for s in old.steps { try store.save(blank, for: s) }
    let engine = Engine(stores: [store])
    #expect(engine.window == old)
    // One field NASA never repairs must not hold back the rest.
    engine.offer(new, for: .salt)
    _ = engine.advance(to: 0)
    #expect(engine.window == old)
    engine.seek(0.9999)
    _ = engine.advance(to: 10)
    #expect(engine.advance(to: 10.2).phase < 0.01)
    #expect(engine.window == new)
    #expect(!store.available.contains(old.oldest), "fields older than 17 days are cleared")
    // Too many holes: keep showing the complete days.
    engine.offer(FieldWindow(newest: new.newest.advanced(by: 20)), for: .salt)
    engine.seek(0.9999)
    _ = engine.advance(to: 20)
    _ = engine.advance(to: 20.2)
    #expect(engine.window == new)
}

/// Only fails in optimized builds, so run the tests with ./test.sh.
@Test func downloadsKeepTheirOwnDate() async {
    let steps = Array(FieldWindow(newest: step).steps)
    var seen: Set<String> = []
    await withTaskGroup(of: Download.self) { group in
        for s in steps {
            group.addTask {
                await Download(s) {
                    try await Task.sleep(for: .milliseconds(5))
                    return Data($0.fileName.utf8)
                }
            }
        }
        for await d in group {
            #expect(try! d.result.get() == Data(d.step.fileName.utf8))
            seen.insert(d.step.fileName)
        }
    }
    #expect(seen == Set(steps.map(\.fileName)))
}

@Test func followsAMovingStorm() {
    func storm(at column: Float) -> NSData {
        var cells = [Float16](repeating: 0.01, count: Int(SALT_CELLS))
        for y in 0..<Int(SALT_ROWS) {
            for x in 0..<Int(SALT_COLUMNS) {
                var dx = abs(Float(x) - column)
                dx = min(dx, Float(SALT_COLUMNS) - dx)
                let dy = Float(y) - 300
                cells[y * Int(SALT_COLUMNS) + x] += Float16(0.2 * exp(-(dx * dx + dy * dy) / 450))
            }
        }
        return cells.withUnsafeBytes { NSData(bytes: $0.baseAddress!, length: $0.count) }
    }
    // Crosses the date line, where the grid wraps.
    let motion = MotionCache.compute(SALT_LAYER_SEA_SALT, storm(at: 1148), storm(at: 4))
    let values = motion.bytes.assumingMemoryBound(to: Float16.self)
    let center = 2 * (150 * Int(SALT_MOTION_COLUMNS))
    #expect(abs(Float(values[center]) - 8) < 1)
    #expect(abs(Float(values[center + 1])) < 0.5)
    #expect((0..<Int(SALT_MOTION_VALUES)).allSatisfy { values[$0].isFinite })
}

@MainActor @Test func keepsWhatItHasUntilTheNextWindowIsBetter() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try FieldStore(folder: folder)
    let partial = FieldWindow(newest: step), later = FieldWindow(newest: step.advanced(by: 60))
    for s in partial.steps.dropFirst(20) { try store.save(Data(count: FieldStore.fileSize), for: s) }
    let engine = Engine(stores: [store])
    engine.offer(later, for: .salt)
    #expect(engine.window == partial)
    for s in store.missing(in: later) { try store.save(Data(count: FieldStore.fileSize), for: s) }
    engine.offer(later, for: .salt)
    #expect(engine.window == later)
}

private func stats(_ change: (inout [Float16]) -> Void) -> SaltStats {
    var cells = [Float16](repeating: 0, count: Int(SALT_CELLS))
    change(&cells)
    var out = SaltStats()
    salt_stats(cells.withUnsafeBytes { Array($0.bindMemory(to: UInt16.self)) }, &out)
    return out
}

@Test func statisticsWeightByLatitude() {
    let flat = stats { c in for i in c.indices { c[i] = 0.5 } }
    #expect(abs(flat.mean - 0.5) < 1e-6 && abs(flat.shareAbove - 1) < 1e-6)
    // North of 30N is a quarter of a sphere's area, though a third of the rows.
    let cap = stats { c in for i in (481 * 1152)..<c.count { c[i] = 1 } }
    #expect(abs(cap.mean - 0.25) < 0.002)
    #expect(abs(cap.shareAbove - 0.25) < 0.002)
    let one = stats { $0[360 * 1152 + 576 + 4] = 2 }
    #expect(one.max == 2 && one.maxLatitude == 0 && one.maxLongitude == 1.25)
}

@Test func panelsStayClearOfTheGlobe() {
    for size in [CGSize(width: 1512, height: 982), CGSize(width: 1800, height: 1169), CGSize(width: 3440, height: 1440), CGSize(width: 1080, height: 1920)] {
        let l = Layout(size: size, free: CGRect(x: 0, y: 70, width: size.width, height: size.height - 104))
        #expect((l.data == nil) == (size.height > size.width))
        for r in [l.data, l.statistics, l.sources].compactMap({ $0 }) {
            let x = min(max(l.center.x, r.minX), r.maxX), y = min(max(l.center.y, r.minY), r.maxY)
            #expect(hypot(x - l.center.x, y - l.center.y) > l.radius)
            #expect(r.maxY <= size.height - 34)
        }
        // The taller scale of two layers.
        let two = [l.scale(bars: 2), l.statistics(bars: 2)].compactMap { $0 }
        for r in two {
            let x = min(max(l.center.x, r.minX), r.maxX), y = min(max(l.center.y, r.minY), r.maxY)
            #expect(hypot(x - l.center.x, y - l.center.y) > l.radius && r.maxY <= size.height - 34)
        }
        #expect(two.count < 2 || !two[0].intersects(two[1]))
        #expect(l.scale(bars: 1) == l.scale && l.statistics(bars: 1) == l.statistics)
    }
}

@MainActor @Test func pathsAreReadyAndNeverCrossTheLoop() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try FieldStore(folder: folder)
    let window = FieldWindow(newest: step)
    for s in window.steps { try store.save(Data(count: FieldStore.fileSize), for: s) }
    let engine = Engine(stores: [store])
    // The first interval already has its path.
    let first = engine.advance(to: 0)
    #expect(first.path?.across != nil && first.path?.before == nil && first.path?.after != nil)
    engine.seek(0.5)
    let middle = engine.advance(to: 1)
    #expect(middle.path?.across != nil && middle.path?.before != nil && middle.path?.after != nil)
    engine.seek(0.9999)
    #expect(engine.advance(to: 2).path?.after == nil)
}

@MainActor @Test func twoScreensKeepTheSameClock() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let engine = Engine(stores: [try FieldStore(folder: folder)])
    _ = engine.advance(to: 100)
    for i in 1...600 {
        let time = 100 + Double(i) / 60
        #expect(abs(engine.advance(to: time).phase - (time - 100) / 240) < 1e-9)
        #expect(abs(engine.advance(to: time - 0.006).phase - (time - 100.006) / 240) < 1e-9)
    }
}

/// Draws through the shader: at a field's own time the picture must not depend on motion or the other field.
@MainActor @Test func eachFieldIsExactAtItsOwnTime() throws {
    func storm(at column: Float) -> Data {
        var cells = [Float16](repeating: 0.01, count: Int(SALT_CELLS))
        for y in 330..<430 {
            for x in 0..<Int(SALT_COLUMNS) {
                let dx = Float(x) - column, dy = Float(y) - 380
                cells[y * Int(SALT_COLUMNS) + x] += Float16(0.2 * exp(-(dx * dx + dy * dy) / 450))
            }
        }
        return cells.withUnsafeBytes { Data($0) }
    }
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try FieldStore(folder: folder)
    let a = step, b = step.advanced(by: 1)
    try store.save(storm(at: 570), for: a)
    try store.save(storm(at: 582), for: b)
    let motion = MotionCache.compute(SALT_LAYER_SEA_SALT, store.field(a)!, store.field(b)!)
    let bent = NSMutableData(data: motion as Data)
    memset(bent.mutableBytes, 0x44, bent.length)   // a large, wrong neighbor movement
    let painter = try Painter(earth: URL(filePath: "Resources/black-marble-2016.jpg"), widestGlobe: 400)
    let size = CGSize(width: 400, height: 400)
    let layout = Layout(size: size, free: CGRect(origin: .zero, size: size))
    func picture(_ pair: (ModelStep, ModelStep, Double), _ path: Engine.Path?) -> Data {
        let moment = Engine.Moment(phase: 0, window: nil, label: nil, longitude: 0, saltOpacity: 1, pair: pair, path: path)
        return painter.snapshot(moment, store: store, layout: layout, size: size, scale: 1, labels: nil)!.dataProvider!.data! as Data
    }
    let path = Engine.Path(before: bent, across: motion, after: bent)
    #expect(picture((a, b, 0), path) == picture((a, a, 0), nil))
    #expect(picture((a, b, 1), path) == picture((b, b, 0), nil))
    #expect(picture((a, b, 0.5), path) != picture((a, b, 0.5), nil))
}

@Test func eachLayerHasItsOwnScale() throws {
    for species in Species.allCases {
        #expect(species.ticks.first == 0 && species.ticks.last == species.top && species.ticks == species.ticks.sorted())
        #expect(salt_scale_position(species.core, species.top) == 1)
        _ = try NASAFeed.decode(reply(species), of: species, expecting: step)
    }
    // A reply with another variable is refused.
    #expect(throws: FeedError.self) { try NASAFeed.decode(reply(.salt), of: .dust, expecting: step) }
}

@MainActor private func filled(_ species: Species, in folder: URL, value: Float16 = 0.1) throws -> FieldStore {
    let store = try FieldStore(species: species, folder: folder.appending(path: species.folderName))
    let field = [Float16](repeating: value, count: Int(SALT_CELLS)).withUnsafeBytes { Data($0) }
    for s in FieldWindow(newest: step).steps { try store.save(field, for: s) }
    return store
}

@MainActor @Test func layersTakeTurnsAtTheEndOfTheLoop() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let salt = try filled(.salt, in: folder)
    let empty = try FieldStore(species: .dust, folder: folder.appending(path: "none"))
    // A layer still loading does not get a turn.
    let waiting = Engine(stores: [salt, empty], show: .turns)
    waiting.seek(0.9999)
    _ = waiting.advance(to: 0)
    #expect(waiting.advance(to: 0.2).species == .salt)

    let engine = Engine(stores: [salt, try filled(.dust, in: folder)], show: .turns)
    engine.seek(0.5)
    #expect(engine.advance(to: 0).species == .salt)
    for (i, expected) in [Species.dust, .salt, .dust].enumerated() {
        engine.seek(0.9999)
        _ = engine.advance(to: Double(i) * 10)
        let moment = engine.advance(to: Double(i) * 10 + 0.2)
        #expect(moment.species == expected && moment.saltOpacity < 0.05)
    }
}

@MainActor @Test func aChosenLayerWaitsForTheOldOneToFade() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let engine = Engine(stores: [try filled(.salt, in: folder), try filled(.dust, in: folder)])
    engine.seek(0.5)
    var last = engine.advance(to: 0)
    engine.show = .dust
    for i in 1...300 {
        let moment = engine.advance(to: Double(i) / 60)
        if moment.species != last.species { #expect(last.saltOpacity < 0.02 && moment.saltOpacity < 0.05) }
        last = moment
    }
    #expect(last.species == .dust && last.saltOpacity > 0.95)
}

/// The renderer keeps recent fields. The same hour in another layer must not reuse them.
@MainActor @Test func layersNeverShareAPicture() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let salt = try filled(.salt, in: folder), dust = try filled(.dust, in: folder, value: 0.4)
    let earth = URL(filePath: "Resources/black-marble-2016.jpg")
    let size = CGSize(width: 200, height: 200), layout = Layout(size: size, free: CGRect(origin: .zero, size: size))
    func picture(_ painter: Painter, _ store: FieldStore) -> Data {
        let moment = Engine.Moment(species: store.species, phase: 0, longitude: 0, saltOpacity: 1, pair: (step, step, 0))
        return painter.snapshot(moment, store: store, layout: layout, size: size, scale: 1, labels: nil)!.dataProvider!.data! as Data
    }
    let shared = try Painter(earth: earth, widestGlobe: 200), alone = try Painter(earth: earth, widestGlobe: 200)
    _ = picture(shared, salt)
    #expect(picture(shared, dust) == picture(alone, dust))
}

private func storm(at column: Float, row: Float, strength: Float, base: Float16 = 0) -> [Float16] {
    var cells = [Float16](repeating: base, count: Int(SALT_CELLS))
    for y in 250..<480 {
        for x in 0..<Int(SALT_COLUMNS) {
            let dx = Float(x) - column, dy = Float(y) - row
            cells[y * Int(SALT_COLUMNS) + x] += Float16(strength * exp(-(dx * dx + dy * dy) / 900))
        }
    }
    return cells
}

/// Two fields of salt and two of dust, overlapping, and a painter to draw them with.
@MainActor private struct Together {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let salt: FieldStore, dust: FieldStore, none: FieldStore
    let a = step, b = step.advanced(by: 1)
    let size = CGSize(width: 400, height: 400)

    init() throws {
        let folder = folder
        func make(_ species: Species, _ name: String, _ fields: [[Float16]]) throws -> FieldStore {
            let store = try FieldStore(species: species, folder: folder.appending(path: name))
            for (i, cells) in fields.enumerated() { try store.save(cells.withUnsafeBytes { Data($0) }, for: step.advanced(by: i)) }
            return store
        }
        salt = try make(.salt, "salt", [storm(at: 560, row: 360, strength: 0.4, base: 0.02), storm(at: 572, row: 360, strength: 0.4, base: 0.02)])
        dust = try make(.dust, "dust", [storm(at: 610, row: 350, strength: 1.5), storm(at: 600, row: 356, strength: 1.5)])
        let blank = [Float16](repeating: 0, count: Int(SALT_CELLS))
        none = try make(.dust, "none", [blank, blank])
    }

    func painter() throws -> Painter { try Painter(earth: URL(filePath: "Resources/black-marble-2016.jpg"), widestGlobe: 400, format: .bgra8Unorm) }

    func path(_ store: FieldStore) -> Engine.Path {
        let motion = MotionCache.compute(store.species.core, store.field(a)!, store.field(b)!)
        return Engine.Path(before: nil, across: motion, after: nil)
    }

    func picture(_ painter: Painter, _ first: FieldStore, _ second: FieldStore?, pair: (ModelStep, ModelStep, Double), moving: Bool = true) -> [UInt8] {
        let moment = Engine.Moment(species: first.species, phase: 0, longitude: 0, saltOpacity: 1, pair: pair, path: moving ? path(first) : nil,
                                   second: second?.species, secondPath: moving ? second.map(path) : nil, top: Species.sharedTop)
        let layout = Layout(size: size, free: CGRect(origin: .zero, size: size))
        return [UInt8](painter.snapshot(moment, store: first, second: second, layout: layout, size: size, scale: 1, labels: nil)!.dataProvider!.data! as Data)
    }
}

private func difference(_ a: [UInt8], _ b: [UInt8]) -> Int { zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? .max }

@MainActor @Test func twoLayersDoNotDependOnOrder() throws {
    let t = try Together(), painter = try t.painter()
    defer { try? FileManager.default.removeItem(at: t.folder) }
    let both = t.picture(painter, t.salt, t.dust, pair: (t.a, t.b, 0.4))
    // One level of 255 allows for rounding.
    #expect(difference(both, t.picture(painter, t.dust, t.salt, pair: (t.a, t.b, 0.4))) <= 1)
    #expect(difference(both, t.picture(painter, t.salt, nil, pair: (t.a, t.b, 0.4))) > 30)
    #expect(difference(both, t.picture(painter, t.dust, nil, pair: (t.a, t.b, 0.4))) > 30)
}

@MainActor @Test func anEmptyLayerChangesNothing() throws {
    let t = try Together(), painter = try t.painter()
    defer { try? FileManager.default.removeItem(at: t.folder) }
    let alone = t.picture(painter, t.salt, nil, pair: (t.a, t.b, 0.4))
    #expect(difference(alone, t.picture(painter, t.salt, t.none, pair: (t.a, t.b, 0.4))) <= 1)
    #expect(difference(alone, t.picture(painter, t.none, t.salt, pair: (t.a, t.b, 0.4))) <= 1)
}

@MainActor @Test func bothLayersAreExactAtTheirOwnTime() throws {
    let t = try Together(), painter = try t.painter()
    defer { try? FileManager.default.removeItem(at: t.folder) }
    #expect(t.picture(painter, t.salt, t.dust, pair: (t.a, t.b, 0)) == t.picture(painter, t.salt, t.dust, pair: (t.a, t.a, 0), moving: false))
    #expect(t.picture(painter, t.salt, t.dust, pair: (t.a, t.b, 1)) == t.picture(painter, t.salt, t.dust, pair: (t.b, t.b, 0), moving: false))
    // The second layer moved between those times.
    #expect(difference(t.picture(painter, t.none, t.dust, pair: (t.a, t.a, 0), moving: false), t.picture(painter, t.none, t.dust, pair: (t.b, t.b, 0), moving: false)) > 5)
}

/// Two equal layers cover 1 - (1 - a)(1 - a), so the second adds (1 - a) of what the first added.
@MainActor @Test func coverageCombinesAsIfIndependent() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try FieldStore(folder: folder)
    try store.save([Float16](repeating: 0.05, count: Int(SALT_CELLS)).withUnsafeBytes { Data($0) }, for: step)
    let painter = try Painter(earth: URL(filePath: "Resources/black-marble-2016.jpg"), widestGlobe: 400, format: .bgra8Unorm)
    let size = CGSize(width: 400, height: 400), layout = Layout(size: size, free: CGRect(origin: .zero, size: size))
    /// Mean green in linear light over open ocean at the middle of the globe.
    func green(opacity: Double, second: Bool) -> Double {
        let moment = Engine.Moment(phase: 0, longitude: -15, saltOpacity: opacity, pair: (step, step, 0), second: second ? .salt : nil, top: Species.sharedTop)
        let p = [UInt8](painter.snapshot(moment, store: store, second: second ? store : nil, layout: layout, size: size, scale: 1, labels: nil)!.dataProvider!.data! as Data)
        let y = 400 - Int(layout.center.y), x = Int(layout.center.x)
        var sum = 0.0
        for dy in -15..<15 { for dx in -15..<15 {
            let c = Double(p[((y + dy) * 400 + x + dx) * 4 + 1]) / 255
            sum += c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        } }
        return sum / 900
    }
    var color = [Float](repeating: 0, count: 4)
    salt_color(SALT_LAYER_SEA_SALT, 0.05 * Species.salt.top / Species.sharedTop, &color)
    let none = green(opacity: 0, second: false), one = green(opacity: 1, second: false), two = green(opacity: 1, second: true)
    #expect(abs((two - one) / (one - none) - Double(1 - color[3])) < 0.04)
}

/// Asked directly for two layers at different times, the renderer draws neither.
@MainActor @Test func theRendererRefusesDifferentTimes() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    var message = [CChar](repeating: 0, count: 512)
    let renderer = try #require(salt_renderer_create(Unmanaged.passUnretained(device).toOpaque(), UInt64(MTLPixelFormat.bgra8Unorm.rawValue), &message, 512))
    defer { salt_renderer_destroy(renderer) }
    #expect(salt_renderer_set_earth(renderer, [UInt8](repeating: 20, count: 64 * 32 * 4), 64, 32))
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 100, height: 100, mipmapped: false)
    d.usage = .renderTarget
    d.storageMode = .shared
    let texture = try #require(device.makeTexture(descriptor: d))
    let cells = [Float16](repeating: 0.3, count: Int(SALT_CELLS))
    func draw(_ a: Int64, _ b: Int64, opacity: Float = 1) -> [UInt8] {
        cells.withUnsafeBytes { raw in
            let field = raw.bindMemory(to: UInt16.self).baseAddress
            var first = SaltFrame()
            (first.centerX, first.centerY, first.radius, first.saltOpacity) = (50, 50, 45, opacity)
            (first.fieldA, first.fieldB, first.idA, first.idB, first.scaleTop) = (field, field, 10, 11, 0.5)
            var second = first
            (second.layer, second.idA, second.idB) = (SALT_LAYER_DUST, a, b)
            withUnsafePointer(to: &second) { first.second = $0; salt_renderer_draw(renderer, Unmanaged.passUnretained(texture as AnyObject).toOpaque(), &first) }
            var out = [UInt8](repeating: 0, count: 40_000)
            texture.getBytes(&out, bytesPerRow: 400, from: MTLRegionMake2D(0, 0, 100, 100), mipmapLevel: 0)
            return out
        }
    }
    let bare = draw(10, 11, opacity: 0)
    #expect(draw(10, 11) != bare)
    #expect(draw(9, 10) == bare && draw(10, 12) == bare)
}

/// Offline, a look at both layers must not cost the older one the days it has.
@MainActor @Test func lookingAtBothKeepsAStaleLayersDays() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let salt = try filled(.salt, in: folder), dust = try filled(.dust, in: folder)
    let old = FieldWindow(newest: step), new = FieldWindow(newest: step.advanced(by: 60))
    for s in salt.missing(in: new) { try salt.save(Data(count: FieldStore.fileSize), for: s) }
    let engine = Engine(stores: [salt, dust], show: .together)
    #expect(engine[.salt].window == engine[.dust].window)
    #expect(dust.missing(in: old).isEmpty)
    engine.paused = true
    engine.show = .dust
    #expect(engine.advance(to: 0).window == old)
    #expect(dust.missing(in: old).isEmpty)
}

@MainActor @Test func anOfferThatChangesNothingDoesNotRestartTheLoop() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let salt = try filled(.salt, in: folder), dust = try filled(.dust, in: folder)
    let old = FieldWindow(newest: step)
    let engine = Engine(stores: [salt, dust], show: .together)
    dust.prune(before: old.oldest.advanced(by: 8))
    engine.seek(0.5)
    engine.offer(FieldWindow(newest: step.advanced(by: 8)), for: .dust)
    #expect(engine[.salt].window == engine[.dust].window)
    #expect((engine.phase == 0.5) == (engine.window == old))
}

/// Fields and motion for a run of steps, swapped order and single views between, must match a renderer that never saw the others.
@MainActor @Test func twoLayersKeepTheirOwnTextures() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let salt = try FieldStore(species: .salt, folder: folder.appending(path: "a")), dust = try FieldStore(species: .dust, folder: folder.appending(path: "b"))
    let steps = (0..<9).map { step.advanced(by: $0) }
    for (i, s) in steps.enumerated() {
        try salt.save(storm(at: 540 + 9 * Float(i), row: 360, strength: 0.3).withUnsafeBytes { Data($0) }, for: s)
        try dust.save(storm(at: 620 - 7 * Float(i), row: 340, strength: 0.4).withUnsafeBytes { Data($0) }, for: s)
    }
    let motions = [MotionCache(store: salt), MotionCache(store: dust)]
    func path(_ i: Int, _ cache: MotionCache) -> Engine.Path {
        Engine.Path(before: i > 0 ? cache.now(steps[i - 1]) : nil, across: cache.now(steps[i]), after: i < 7 ? cache.now(steps[i + 1]) : nil)
    }
    let size = CGSize(width: 200, height: 200), layout = Layout(size: size, free: CGRect(origin: .zero, size: size))
    let earth = URL(filePath: "Resources/black-marble-2016.jpg"), shared = try Painter(earth: earth, widestGlobe: 200, format: .bgra8Unorm)
    func picture(_ painter: Painter, _ i: Int, swapped: Bool, single: Bool) -> Data {
        let stores = swapped ? [dust, salt] : [salt, dust], paths = (swapped ? motions.reversed() : motions).map { path(i, $0) }
        let moment = Engine.Moment(species: stores[0].species, phase: 0, longitude: 0, saltOpacity: 1, pair: (steps[i], steps[i + 1], 0.5), path: paths[0],
                                   second: single ? nil : stores[1].species, secondPath: single ? nil : paths[1], top: Species.sharedTop)
        return painter.snapshot(moment, store: stores[0], second: single ? nil : stores[1], layout: layout, size: size, scale: 1, labels: nil)!.dataProvider!.data! as Data
    }
    for i in 0..<8 {
        for (swapped, single) in [(false, false), (true, false), (i % 2 == 0, true), (false, false)] {
            #expect(picture(shared, i, swapped: swapped, single: single) == picture(try Painter(earth: earth, widestGlobe: 200, format: .bgra8Unorm), i, swapped: swapped, single: single))
        }
    }
}

/// Where one layer has no field, the renderer draws neither.
@MainActor @Test func aLayerWithoutItsFieldHidesBoth() throws {
    let t = try Together(), painter = try t.painter()
    defer { try? FileManager.default.removeItem(at: t.folder) }
    let lagging = try FieldStore(species: .dust, folder: t.folder.appending(path: "lagging"))
    try lagging.save(Data(count: FieldStore.fileSize), for: t.a)
    let bare = t.picture(painter, lagging, nil, pair: (t.a, t.b, 0.4), moving: false)
    #expect(t.picture(painter, t.salt, lagging, pair: (t.a, t.b, 0.4), moving: false) == bare)
    #expect(t.picture(painter, lagging, t.salt, pair: (t.a, t.b, 0.4), moving: false) == bare)
}

@MainActor @Test func twoLayersShowOnlyDaysBothHave() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let salt = try filled(.salt, in: folder), dust = try filled(.dust, in: folder)
    let old = FieldWindow(newest: step), new = FieldWindow(newest: step.advanced(by: 1))
    let field = Data(count: FieldStore.fileSize)
    let engine = Engine(stores: [salt, dust], show: .together)
    func finishLoop(_ time: Double) -> Engine.Moment {
        engine.seek(0.9999)
        _ = engine.advance(to: time)
        return engine.advance(to: time + 0.2)
    }
    engine.seek(0.5)
    let moment = engine.advance(to: 0)
    #expect(moment.layers == [.salt, .dust] && moment.path?.across != nil && moment.secondPath?.across != nil)

    // Salt is ahead. Both wait on the old days.
    try salt.save(field, for: new.newest)
    engine.offer(new, for: .salt)
    #expect(finishLoop(10).window == old)
    #expect(engine[.salt].window == old && engine[.dust].window == old)
    #expect(salt.available.contains(old.oldest))
    // Then both move together.
    try dust.save(field, for: new.newest)
    engine.offer(new, for: .dust)
    #expect(engine.window == old)
    #expect(finishLoop(20).window == new)
    #expect(engine[.salt].window == new && engine[.dust].window == new)
}

@MainActor @Test func aFieldMissingFromOneLayerHidesBoth() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let salt = try filled(.salt, in: folder), whole = try filled(.dust, in: folder)
    let gap = FieldWindow(newest: step).bracket(at: 0.5).a
    try FileManager.default.removeItem(at: whole.folder.appending(path: gap.fileName))
    let engine = Engine(stores: [salt, try FieldStore(species: .dust, folder: whole.folder)], show: .together)
    engine.seek(0.5)
    #expect(engine.advance(to: 0).pair == nil)
    engine.seek(0.4)
    #expect(engine.advance(to: 1).pair != nil)
}

@MainActor @Test func choosingTwoLayersFadesAndLinesUpTheirDays() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let salt = try filled(.salt, in: folder), dust = try filled(.dust, in: folder)
    // Dust was last looked at one field ago.
    let new = FieldWindow(newest: step.advanced(by: 1))
    try salt.save(Data(count: FieldStore.fileSize), for: new.newest)
    salt.prune(before: new.oldest)
    let engine = Engine(stores: [salt, dust])
    #expect(engine.window == new && engine[.dust].window == FieldWindow(newest: step))
    engine.seek(0.5)
    var last = engine.advance(to: 0), time = 0.0
    for (show, layers) in [(Show.together, [Species.salt, .dust]), (.dust, [.dust]), (.together, [.salt, .dust]), (.turns, [.salt])] {
        engine.show = show
        for _ in 1...300 {
            time += 1.0 / 60
            let moment = engine.advance(to: time)
            if moment.layers != last.layers { #expect(last.saltOpacity < 0.02 && moment.saltOpacity < 0.05) }
            if moment.second != nil {
                #expect(engine[.salt].window == engine[.dust].window)
                #expect(moment.pair.map { p in [salt, dust].allSatisfy { $0.available.contains(p.a) && $0.available.contains(p.b) } } ?? true)
            }
            last = moment
        }
        #expect(last.layers == layers && last.saltOpacity > 0.95)
    }
}

/// Prints what two layers cost beside one, on real fields. Set COST_FIELDS to a folder that holds fields and dust, and COST_SHOW to
/// salt, dust or together. One at a time, so that memory is not counted twice.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["COST_FIELDS"] != nil)) func costOfTwoLayers() async throws {
    let folder = URL(filePath: ProcessInfo.processInfo.environment["COST_FIELDS"]!)
    let clock = ContinuousClock()
    func footprint() -> Double {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return Double(info.phys_footprint) / 1_048_576
    }
    func milliseconds(_ body: () -> Void) -> Double { let d = clock.measure(body); return Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000 }
    let size = CGSize(width: 1800, height: 1169), layout = Layout(size: size, free: CGRect(x: 0, y: 70, width: 1800, height: 1065))
    if let show = ProcessInfo.processInfo.environment["COST_SHOW"].flatMap(Show.init) {
        let stores = try show.species.map { try FieldStore(species: $0, folder: folder.appending(path: $0.folderName)) }
        let before = footprint()
        let painter = try Painter(earth: URL(filePath: "Resources/black-marble-2016.jpg"), widestGlobe: 2130, format: .bgra8Unorm)
        let engine = Engine(stores: stores, show: show)
        var hitches: [Double] = [], draws: [Double] = [], bare: [Double] = [], cpu = 0.0
        for i in 0..<12 {
            engine.seek(0.1 + Double(i) * 0.07)
            let start = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            var moment: Engine.Moment!
            // A jump, so nothing is ready: the longest wait there can be.
            for s in stores { engine[s.species].motions.clear() }
            hitches.append(milliseconds { moment = engine.advance(to: Double(i)) })
            cpu += Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - start) / 1e6
            for _ in 0..<8 {
                var none = moment!
                none.saltOpacity = 0
                bare.append(milliseconds { _ = painter.snapshot(none, store: engine.store, layout: layout, size: size, scale: 2, labels: nil) })
                draws.append(milliseconds { _ = painter.snapshot(moment, store: engine.store, second: moment.second.map { engine[$0].store }, layout: layout, size: size, scale: 2, labels: nil) })
            }
        }
        draws.sort(); hitches.sort(); bare.sort()
        print("COST \(show.rawValue): wait median \(hitches[6]) max \(hitches[11]) ms, cpu \(cpu / 12) ms, draw median \(draws[48]) ms with readback, \(bare[48]) ms with no layer, footprint +\(footprint() - before) MB")
        // Then as it plays, at the default and the fastest speed.
        for seconds in [240.0, 24] {
            // Lets the jumps above finish first.
            try await Task.sleep(for: .seconds(3))
            engine.secondsPerTurn = seconds
            engine.seek(0.3)
            _ = engine.advance(to: 1000)
            try await Task.sleep(for: .seconds(1))
            var waits: [Double] = []
            let begin = clock.now, used = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            while begin.duration(to: .now) < .seconds(12) {
                let t = begin.duration(to: .now)
                waits.append(milliseconds { _ = engine.advance(to: 1000 + Double(t.components.seconds) + Double(t.components.attoseconds) / 1e18) })
                try await Task.sleep(for: .milliseconds(16))
            }
            let share = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - used) / 12e9
            print("COST \(show.rawValue) at \(seconds) s a turn: longest wait \(waits.max()!) ms, over 8 ms \(waits.filter { $0 > 8 }.count) of \(waits.count), cpu \(share * 100)% of a core, footprint +\(footprint() - before) MB")
            var heap = malloc_statistics_t()
            malloc_zone_statistics(nil, &heap)
            print("COST \(show.rawValue) in use: textures \(Double(painter.device.currentAllocatedSize) / 1_048_576) MB, heap \(Double(heap.size_in_use) / 1_048_576) MB")
        }
    }
}
