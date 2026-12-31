import Foundation
import SaltCore
import Testing
@testable import SeaSaltBackground

private let step = ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-15T13:30:00Z")!)!

/// The same hour on the layer's own time grid.
private func own(_ species: Species) -> ModelStep { ModelStep(index: step.index, offset: species.timeOffset) }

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
        #expect(species.ticks.first == species.bottom && species.ticks.last == species.top && species.ticks == species.ticks.sorted())
        #expect(salt_scale_position(species.core, species.top) == 1 && salt_scale_position(species.core, species.bottom) == 0)
        for position in [Float(0), 0.25, 0.7, 1] {
            #expect(abs(salt_scale_position(species.core, salt_scale_value(species.core, position)) - position) < 1e-6)
        }
        _ = try NASAFeed.decode(reply(species, days: own(species).serverDays), of: species, expecting: own(species))
    }
    // A reply with another variable is refused.
    #expect(throws: FeedError.self) { try NASAFeed.decode(reply(.salt), of: .dust, expecting: step) }
}

@MainActor private func filled(_ species: Species, in folder: URL, value: Float16 = 0.1) throws -> FieldStore {
    let store = try FieldStore(species: species, folder: folder.appending(path: species.folderName))
    let field = [Float16](repeating: value, count: Int(SALT_CELLS)).withUnsafeBytes { Data($0) }
    for s in FieldWindow(newest: own(species)).steps { try store.save(field, for: s) }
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

/// Dust is told from salt by lightness as well as hue: warm, and lighter at every step of the scale.
@Test func dustIsPalerThanSalt() {
    #expect(Species.dust.top == 1)
    for position in stride(from: Float(0.2), through: 1, by: 0.1) {
        var salt = [Float](repeating: 0, count: 4), dust = salt
        salt_color(SALT_LAYER_SEA_SALT, Species.salt.top * position * position, &salt)
        salt_color(SALT_LAYER_DUST, Species.dust.top * position * position, &dust)
        func light(_ c: [Float]) -> Float { 0.21 * c[0] + 0.72 * c[1] + 0.07 * c[2] }
        #expect(light(dust) * dust[3] > light(salt) * salt[3])
        #expect(dust[0] > dust[1] && dust[1] > dust[2])
    }
}

@MainActor @Test func vaporKeepsItsOwnTimeGrid() throws {
    let noon = ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-15T12:00:00Z")!, offset: Species.vapor.timeOffset)!
    #expect(noon.fileName == "20261215_1200.f16" && noon.advanced(by: 1).fileName == "20261215_1500.f16")
    #expect(noon.serverDays == 739966.5)
    #expect(ModelStep(date: noon.date) == nil && ModelStep(date: step.date, offset: 0) == nil)
    let url = URL(filePath: "/x/20261215_1200.f16")
    #expect(FieldStore.step(for: url, offset: 0) == noon && FieldStore.step(for: url) == nil)
    let w = FieldWindow(newest: noon)
    #expect(w.steps.count == 136 && w.oldest.offset == 0 && w.bracket(at: 1).b == noon)

    // The server writes whole hours without minutes, and other hours with them.
    func das(_ start: String, _ size: Int) -> String {
        "Attributes {\n    time {\n        String grads_size \"\(size)\";\n        String grads_min \"\(start)\";\n        String grads_step \"180mn\";\n    }\n}"
    }
    let catalog = try Catalog(das: das("00z01dec2017", 26540), offset: 0)
    #expect(catalog.newest.label == "31 Dec 2026  09:00 UTC")
    #expect(try Catalog(das: das("03:00z01dec2017", 1), offset: 0).first.fileName == "20171201_0300.f16")
    #expect(throws: FeedError.self) { try Catalog(das: das("00z01dec2017", 5)) }
    #expect(throws: FeedError.self) { try Catalog(das: das("01:30z01dec2017", 5), offset: 0) }
    #expect(Species.salt.collection == "tavg3_2d_aer_Nx" && Species.vapor.collection == "inst3_2d_asm_Nx")

    // A field from the 3-hour average's time is refused.
    #expect(throws: FeedError.self) { try NASAFeed.decode(reply(.vapor, days: step.serverDays), of: .vapor, expecting: noon) }
}

@Test func eachLayerHasItsOwnLimit() throws {
    func decode(_ species: Species, _ value: Float) throws -> Data {
        try NASAFeed.decode(reply(species, days: own(species).serverDays) { $0[7] = value }, of: species, expecting: own(species))
    }
    let field = try decode(.vapor, 83.77)
    #expect(abs(Float(field.withUnsafeBytes { $0.bindMemory(to: Float16.self)[7] }) - 83.77) <= 0.032)
    #expect(throws: FeedError.self) { try decode(.vapor, 121) }
    #expect(throws: FeedError.self) { try decode(.salt, 51) }
    #expect(salt_scale_position(SALT_LAYER_WATER_VAPOR, 10) == 0)
    #expect(abs(salt_scale_position(SALT_LAYER_WATER_VAPOR, 42.5) - 0.5) < 1e-6)
    var clear = [Float](repeating: 9, count: 4)
    salt_color(SALT_LAYER_WATER_VAPOR, 15, &clear)
    #expect(clear[3] == 0)
}

@Test func vaporWordingIsNotAboutAerosols() {
    let v = Species.vapor
    let words = ([v.title, v.scaleNote, v.variableNote, v.measure.label, v.measure.value, v.cadence, v.collection] + v.method).joined(separator: " ").lowercased()
    for word in ["aerosol", "optical", "550", "salt", "dust"] { #expect(!words.contains(word), "\(word)") }
}
