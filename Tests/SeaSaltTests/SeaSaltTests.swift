import AppKit
import Metal
import SaltCore
import Testing
@testable import SeaSaltBackground

private let step = ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-15T13:30:00Z")!)!

/// The same hour on the layer's own time grid.
private func own(_ species: Species) -> ModelStep { ModelStep(index: step.index, offset: species.timeOffset) }

/// One grid for each variable the layer sums, as the server sends them. `change` and `late` touch one part only.
private func reply(_ species: Species = .salt, days: Double = step.serverDays, part: Int = 0, late: Double = 0,
                   names: [String]? = nil, axis: (Int, inout [Double]) -> Void = { _, _ in }, change: (inout [Float]) -> Void = { _ in }) -> Data {
    let names = names ?? species.variable.split(separator: ",").map(String.init)
    let shapes = names.map { " Float32 \($0)[time = 1][lat = 721][lon = 1152];\n" }.joined()
    var d = Data("Dataset {\n\(shapes)} x;\nData:\n".utf8)
    func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.bigEndian) { d.append(contentsOf: $0) } }
    for i in names.indices {
        // Rain comes per second and is shown per hour, and carbon monoxide comes in kilograms.
        var values = (0..<Int(SALT_CELLS)).map { Float($0 % 1000) / 1000 / (species == .rain ? 3600 : species == .carbonMonoxide ? 100 : 1) }
        if i == part { change(&values) }
        put(UInt32(SALT_CELLS)); put(UInt32(SALT_CELLS))
        var raw = values.map { $0.bitPattern.bigEndian }
        raw.withUnsafeMutableBytes { d.append(contentsOf: $0) }
        put(UInt32(1)); put(UInt32(1)); put((days + (i == part ? late : 0)).bitPattern)
        for (k, grid) in NASAGrid.axes.enumerated() {
            var places = grid
            if i == part { axis(k, &places) }
            put(UInt32(grid.count)); put(UInt32(grid.count)); places.forEach { put($0.bitPattern) }
        }
    }
    return d
}

/// Where NASA's grid has its rows and columns.
enum NASAGrid {
    static let axes = [(0..<SALT_ROWS.rawInt).map { -90 + 0.25 * Double($0) }, (0..<SALT_COLUMNS.rawInt).map { -180 + 0.3125 * Double($0) }]
}

/// A turned, shifted or cut grid would put every value somewhere else on the globe.
@Test func refusesAnyOtherGridOrTime() throws {
    func fails(_ reply: Data, _ species: Species = .salt) { #expect(throws: FeedError.self) { try NASAFeed.decode(reply, of: species, expecting: step) } }
    for k in 0...1 {
        fails(reply(axis: { if $0 == k { $1.reverse() } }))
        fails(reply(axis: { if $0 == k { $1 = $1.map { $0 + 0.125 } } }))
        fails(reply(axis: { if $0 == k { $1[300] = .nan } }))
        for part in 0...2 { fails(reply(.carbon, part: part, axis: { if $0 == k { $1.reverse() } }), .carbon) }
    }
    fails(reply().dropLast())
    fails(reply(days: .nan))
    _ = try NASAFeed.decode(reply(.carbon), of: .carbon, expecting: step)
}

@Test func decodesValuesInPlace() throws {
    let field = try NASAFeed.decode(reply(), of: .salt, expecting: step)
    let halves = field.withUnsafeBytes { Array($0.bindMemory(to: Float16.self)) }
    #expect(halves.count == Int(SALT_CELLS))
    #expect(halves[0] == 0)
    #expect(abs(Float(halves[721]) - 0.721) < 0.0005)
}

@Test func rejectsBadFields() {
    #expect(throws: FeedError.self) { try NASAFeed.decode(reply(change: { $0[5] = 1e15 }), of: .salt, expecting: step) }
    #expect(throws: FeedError.self) { try NASAFeed.decode(reply(change: { $0[5] = .nan }), of: .salt, expecting: step) }
    #expect(throws: FeedError.self) { try NASAFeed.decode(reply(days: step.serverDays + 0.125), of: .salt, expecting: step) }
    // A minute or a second from its own time. The next number after the right one is the server's rounding.
    for seconds in [60.0, -60, 1] { #expect(throws: FeedError.self) { try NASAFeed.decode(reply(days: step.serverDays + seconds / 86_400), of: .salt, expecting: step) } }
    #expect(throws: Never.self) { try NASAFeed.decode(reply(days: step.serverDays.nextUp), of: .salt, expecting: step) }
    #expect(throws: FeedError.self) { try NASAFeed.decode(reply().prefix(5000), of: .salt, expecting: step) }
    #expect(throws: FeedError.self) { try NASAFeed.decode(Data("<html>busy</html>".utf8), of: .salt, expecting: step) }
}

@Test func addsTheVariablesOfALayer() throws {
    #expect(Species.carbon.variable == "ocexttau,bcexttau,brexttau")
    // The server answers in its own order, not the order asked.
    for names in [["ocexttau", "bcexttau", "brexttau"], ["bcexttau", "brexttau", "ocexttau"]] {
        let field = try NASAFeed.decode(reply(.carbon, names: names), of: .carbon, expecting: step)
        let halves = field.withUnsafeBytes { Array($0.bindMemory(to: Float16.self)) }
        #expect(halves[0] == 0 && halves.count == Int(SALT_CELLS))
        #expect(abs(Float(halves[721]) - 2.163) < 0.001)
    }
}

@Test func refusesAWholeFieldIfAnyPartIsBad() {
    func refused(_ data: Data) { #expect(throws: FeedError.self) { try NASAFeed.decode(data, of: .carbon, expecting: step) } }
    for part in [0, 1, 2] {
        refused(reply(.carbon, part: part, change: { $0[$0.count - 1] = 1e15 }))
        refused(reply(.carbon, part: part, change: { $0[5] = .nan }))
        refused(reply(.carbon, part: part, change: { $0[5] = -0.1 }))
        refused(reply(.carbon, part: part, late: 0.125))
    }
    refused(reply(.carbon, days: step.serverDays + 0.125))
    refused(reply(.carbon, names: ["ocexttau", "bcexttau"]))
    refused(reply(.carbon, names: ["ocexttau", "bcexttau", "duexttau"]))
    refused(reply(.carbon, names: ["ocexttau", "bcexttau", "brexttau", "duexttau"]))
    let whole = reply(.carbon)
    refused(whole.prefix(whole.count * 3 / 4))
}

@Test func matchesServerCalendar() {
    // Time value NASA returned for this field, whose contents match the original 13:30 file.
    #expect(step.serverDays == 739966.5625)
    #expect(step.fileName == "20261215_1330.f16")
}

@Test func readsCatalog() throws {
    let das = "Attributes {\n    time {\n        String grads_size \"2453\";\n        String grads_min \"01:30z27feb2026\";\n        String grads_step \"180mn\";\n    }\n}"
    let catalog = try Catalog(das: das)
    #expect(catalog.newest.label == "30 Dec 2026  12:00–15:00 UTC")
    #expect(catalog.first.distance(to: step) == 2332)
    #expect(throws: FeedError.self) { try Catalog(das: "Attributes {}") }
}

@Test func blendsOnlyNeighbors() {
    let w = FieldWindow(newest: step)
    #expect(w.steps.count == 240)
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
    salt_color(Style().core(layers: 1), SALT_LAYER_SEA_SALT, 0, &zero)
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
    #expect(!store.available.contains(old.oldest), "fields older than 30 days are cleared")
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

/// Downloads go to the newest days only, so a layer still loading must move there with them.
@MainActor @Test func aPartialLayerFollowsTheNewestDays() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try FieldStore(folder: folder)
    let partial = FieldWindow(newest: step), later = FieldWindow(newest: step.advanced(by: 60))
    for s in partial.steps.dropFirst(20) { try store.save(Data(count: FieldStore.fileSize), for: s) }
    let engine = Engine(stores: [store])
    #expect(engine.window == partial)
    engine.offer(later, for: .salt)
    #expect(engine.window == later)
    // A whole one waits for the end of the loop with whole days.
    for s in store.missing(in: later) { try store.save(Data(count: FieldStore.fileSize), for: s) }
    engine.offer(FieldWindow(newest: later.newest.advanced(by: 60)), for: .salt)
    #expect(engine.window == later)
}

extension Layout {
    /// From text points to screen points.
    func onScreen(_ r: CGRect) -> CGRect { r.applying(CGAffineTransform(scaleX: zoom, y: zoom)) }
}

private func stats(_ change: (inout [Float16]) -> Void) -> SaltStats {
    var cells = [Float16](repeating: 0, count: Int(SALT_CELLS))
    change(&cells)
    var out = SaltStats()
    salt_stats_above(cells.withUnsafeBytes { Array($0.bindMemory(to: UInt16.self)) }, 0.1, &out)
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
    for (size, hasPanels) in [(CGSize(width: 1512, height: 982), true), (CGSize(width: 1800, height: 1169), true), (CGSize(width: 1470, height: 956), true),
                              (CGSize(width: 3440, height: 1440), true), (CGSize(width: 1920, height: 1080), true), (CGSize(width: 1080, height: 1920), true),
                              (CGSize(width: 1280, height: 800), true), (CGSize(width: 1440, height: 900), true), (CGSize(width: 1024, height: 768), false), (CGSize(width: 800, height: 600), false)] {
        let l = Layout(size: size, free: CGRect(x: 0, y: 70, width: size.width, height: size.height - 104))
        #expect((l.data != nil) == hasPanels, "\(size)")
        #expect((l.flanks != nil) == (hasPanels && size.width > size.height), "\(size)")
        #expect(l.zoom >= 0.849 && l.zoom <= 1.601)
        // The room of Dataset Details is shared with the legend only while there are neither details nor a satellite's card.
        for (l, bars) in [(l, 1), (l, 2), (l.making(room: true), 1), (l.making(room: true), 2)] {
            let title = l.data.map { l.isStacked && l.titleWidth < Layout.labelWidth ? CGRect(x: $0.minX, y: $0.maxY - 86, width: $0.width, height: 86) : $0 }
            let all = [l.timeline, l.flanks == nil ? l.scale(bars: bars) : nil, l.chart, l.sources, title, l.statistics, l.method, l.flanks?.left, l.flanks?.right].compactMap { $0 }
            for (i, label) in all.enumerated() {
                let r = l.onScreen(label)
                let x = min(max(l.center.x, r.minX), r.maxX), y = min(max(l.center.y, r.minY), r.maxY)
                #expect(hypot(x - l.center.x, y - l.center.y) > l.radius, "\(size) \(i)")
                #expect(r.minX >= 0 && r.maxX <= size.width && r.minY >= 70 && r.maxY <= size.height - 34, "\(size) \(i)")
                #expect(!all[(i + 1)...].contains { $0.intersects(label) }, "\(size) \(i)")
            }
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
    let engine = Engine(stores: [try filled(.salt, in: folder)])
    _ = engine.advance(to: 100)
    for i in 1...600 {
        let time = 100 + Double(i) / 60
        #expect(abs(engine.advance(to: time).phase - (time - 100) / engine.secondsPerTurn) < 1e-9)
        #expect(abs(engine.advance(to: time - 0.006).phase - (time - 100.006) / engine.secondsPerTurn) < 1e-9)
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

/// Two fields whose fine detail does not line up: their blend must keep most of its contrast, or the picture pulses at every field.
@MainActor @Test func theBlendKeepsFineContrast() throws {
    // Waves three cells long, a quarter of a wave apart.
    func waves(_ shift: Float) -> Data {
        var cells = [Float16](repeating: 0, count: Int(SALT_CELLS))
        for i in cells.indices { cells[i] = Float16(0.06 + 0.02 * sin(2 * .pi * (Float(i % Int(SALT_COLUMNS)) / 3 + shift))) }
        return cells.withUnsafeBytes { Data($0) }
    }
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try FieldStore(folder: folder)
    let a = step, b = step.advanced(by: 1)
    try store.save(waves(0), for: a)
    try store.save(waves(0.25), for: b)
    let painter = try Painter(earth: URL(filePath: "Resources/black-marble-2016.jpg"), widestGlobe: 1600, format: .bgra8Unorm)
    let size = CGSize(width: 1600, height: 1600)
    let layout = Layout(size: size, free: CGRect(origin: .zero, size: size))
    func contrast(_ mix: Double) -> Double {
        // Longitude 150W: open ocean, so only the salt varies.
        let moment = Engine.Moment(phase: 0, window: nil, label: nil, longitude: -150, saltOpacity: 1, pair: (a, b, mix), path: nil)
        let data = painter.snapshot(moment, store: store, layout: layout, size: size, scale: 1, labels: nil)!.dataProvider!.data! as Data
        let greens = (700..<900).map { Double(data[(800 * 1600 + $0) * 4 + 1]) }, mean = greens.reduce(0, +) / 200
        return (greens.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / 200).squareRoot()
    }
    let ends = (contrast(0) + contrast(1)) / 2, middle = contrast(0.5) / ends
    // A plain blend gives cos 45°, or 0.71.
    #expect(middle > 0.75 && middle < 0.9, "\(middle)")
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
    let window = FieldWindow(newest: own(species))
    try store.save([Float16](repeating: value, count: Int(SALT_CELLS)).withUnsafeBytes { Data($0) }, for: window.oldest)
    // Copies on the same disk share its space, so this is quick.
    for s in window.steps.dropFirst() {
        try FileManager.default.copyItem(at: store.folder.appending(path: window.oldest.fileName), to: store.folder.appending(path: s.fileName))
    }
    return try FieldStore(species: species, folder: store.folder)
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
        salt_color(Style().core(layers: 1), SALT_LAYER_SEA_SALT, Species.salt.top * position * position, &salt)
        salt_color(Style().core(layers: 1), SALT_LAYER_DUST, Species.dust.top * position * position, &dust)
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
    #expect(w.steps.count == 240 && w.oldest.offset == 0 && w.bracket(at: 1).b == noon)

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
        try NASAFeed.decode(reply(species, days: own(species).serverDays, change: { $0[7] = value }), of: species, expecting: own(species))
    }
    let field = try decode(.vapor, 83.77)
    #expect(abs(Float(field.withUnsafeBytes { $0.bindMemory(to: Float16.self)[7] }) - 83.77) <= 0.032)
    #expect(throws: FeedError.self) { try decode(.vapor, 121) }
    #expect(throws: FeedError.self) { try decode(.salt, 51) }
    #expect(salt_scale_position(SALT_LAYER_WATER_VAPOR, 10) == 0)
    #expect(abs(salt_scale_position(SALT_LAYER_WATER_VAPOR, 42.5) - 0.5) < 1e-6)
    var clear = [Float](repeating: 9, count: 4)
    salt_color(Style().core(layers: 1), SALT_LAYER_WATER_VAPOR, 15, &clear)
    #expect(clear[3] == 0)
}

@Test func vaporWordingIsNotAboutAerosols() {
    let v = Species.vapor
    let words = ([v.plain, v.legend.measure, v.legend.note] + Species.details([v], hasForecast: false).map(\.value) + v.method).joined(separator: " ").lowercased()
    for word in ["aerosol", "optical", "550", "salt", "dust"] { #expect(!words.contains(word), "\(word)") }
}

@Test func theTwoWiderAerosolLayersSayWhatTheyAre() {
    let pair = Species.sulfateNitrate, all = Species.allAerosols
    #expect(pair.variable == "suexttau,niexttau" && all.variable == "totexttau")
    #expect(pair.top == 0.75 && all.top == 1.5 && pair.hasForecast && all.hasForecast)
    #expect(pair.method.first == "Observations correct only the total of all particles")
    // The total is what NASA assimilates, so it must not carry the parts' caveat.
    #expect(all.method.first == "Observations correct this total")
    for layer in Species.allCases {
        #expect(Show(rawValue: layer.rawValue)?.species == [layer])
        #expect(!(layer.method + [layer.name, layer.plain] + Species.details([layer], hasForecast: false).map(\.value)).joined().lowercased().contains("pollution"))
    }
}

/// More always looks like more, in every choice of colors: lighter on the dark globe, darker on the pale one. No layer is fully opaque.
@Test func everyScaleRisesInStrength() {
    func linear(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    func light(_ c: [Float]) -> Float { 0.2126 * linear(c[0]) + 0.7152 * linear(c[1]) + 0.0722 * linear(c[2]) }
    for theme in [Theme.night, .day] {
        for palette in Palette.allCases {
            let style = Style(theme: theme, palette: palette).core(layers: 1), sea = light(theme == .day ? theme.ocean : [0.017, 0.055, 0.107])
            for species in Species.allCases {
                var last: Float = -1
                for i in 0...100 {
                    var c = [Float](repeating: 0, count: 4)
                    salt_color(style, species.core, salt_scale_value(species.core, Float(i) / 100), &c)
                    let away = (light(c) * c[3] + sea * (1 - c[3]) - sea) * (theme == .day ? -1 : 1)
                    #expect(away > last && c[3] < 0.95, "\(theme) \(palette) \(species) at \(i)")
                    last = away
                }
            }
        }
    }
}

/// Past the end of the scale the color goes on the same way, so an extreme never looks weaker than the scale's end.
@MainActor @Test func extremesNeverLookWeaker() throws {
    try withFolder { folder in
        let earth = URL(filePath: "Resources/black-marble-2016.jpg"), painter = try Painter(earth: earth, widestGlobe: 200, format: .bgra8Unorm)
        let size = CGSize(width: 400, height: 400), layout = Layout(size: size, free: CGRect(origin: .zero, size: size))
        // The renderer keeps fields by their time, so each picture needs a time of its own.
        var time = step
        @MainActor func green(_ species: Species, _ value: Float) throws -> Int {
            time = time.advanced(by: 1)
            let store = try FieldStore(species: species, folder: folder.appending(path: UUID().uuidString))
            let cells = [Float16](repeating: Float16(value), count: Int(SALT_CELLS))
            try store.save(cells.withUnsafeBytes { Data($0) }, for: time)
            let moment = Engine.Moment(species: species, phase: 0, longitude: -150, saltOpacity: 1, pair: (time, time, 0))
            let data = painter.snapshot(moment, store: store, layout: layout, size: size, scale: 1, labels: nil)!.dataProvider!.data! as Data
            return Int(data[(Int(size.height - layout.center.y) * 400 + Int(layout.center.x)) * 4 + 1])
        }
        for theme in Theme.allCases {
            for palette in Palette.allCases {
                painter.style = Style(theme: theme, palette: palette, globe: .dark)
                for species in Species.allCases {
                    // Water vapor's scale ends at 70 mm and a field above 120 mm is refused as damaged. NASA's pictures of rain end at 53 mm/h,
                    // ozone past 1,000 Dobson units is refused, and nothing is cloudier than 100%.
                    let far = species.top * (species.isBounded ? 1 : [.vapor, .observedRain, .ozone].contains(species) ? 1.5 : 4)
                    let start = try green(species, 0), end = try green(species, species.top), beyond = try green(species, far)
                    #expect(abs(end - start) > 40, "\(theme) \(palette) \(species): the field is not in the picture")
                    #expect(theme == .day ? beyond <= end : beyond >= end, "\(theme) \(palette) \(species): \(end) then \(beyond)")
                }
            }
        }
    }
}

/// One ramp for every layer cannot tell two apart, so two at once keep a hue each.
@Test func twoLayersNeverShareARamp() {
    for palette in Palette.allCases {
        let style = Style(palette: palette).core(layers: 2)
        #expect(style.palette != SALT_PALETTE_AURORA && style.palette != SALT_PALETTE_EMBER)
        #expect(Style(palette: palette).core(layers: 1).palette == palette.core)
    }
}

@Test func rainIsConvertedToMillimetersPerHour() throws {
    let data = reply(.rain, change: { $0[0] = 2.0 / 3600; $0[1] = 150.0 / 3600; $0[2] = 0 })
    let field = try NASAFeed.decode(data, of: .rain, expecting: step)
    let halves = field.withUnsafeBytes { Array($0.bindMemory(to: Float16.self)) }
    #expect(abs(Float(halves[0]) - 2) < 0.002 && abs(Float(halves[1]) - 150) < 0.1 && halves[2] == 0)
    for bad in [Float(1e15), -1e-9, .infinity, .nan, 0.3] {
        #expect(throws: FeedError.self) { try NASAFeed.decode(reply(.rain, change: { $0[5] = bad }), of: .rain, expecting: step) }
    }
}

/// Clouds, ozone and carbon monoxide: what NASA sends, what is shown, and where each scale runs.
@Test func theNewerLayersHaveTheirOwnUnitsAndScales() throws {
    func decode(_ species: Species, _ value: Float) throws -> Float {
        let field = try NASAFeed.decode(reply(species, days: own(species).serverDays, change: { $0[7] = value }), of: species, expecting: own(species))
        return Float(field.withUnsafeBytes { $0.bindMemory(to: Float16.self)[7] })
    }
    let facts: [(species: Species, variable: String, collection: String, scale: [Float], sent: Float, shown: Float, refused: Float, unit: String)] = [
        (.clouds, "cldtot", "tavg1_2d_rad_Nx", [0, 50, 100], 0.625, 62.5, 1.02, "%"),
        (.ozone, "to3", "inst3_2d_asm_Nx", [200, 350, 500], 287.5, 287.5, 1100, " Dobson units"),
        (.carbonMonoxide, "cocl", "tavg3_2d_chm_Nx", [0.4, 1.45, 2.5], 0.00125, 1.25, 0.11, " g/m²"),
    ]
    for (species, variable, collection, scale, sent, shown, refused, unit) in facts {
        #expect(species.variable == variable && species.collection == collection && species.shareUnit == unit && !species.hasForecast && species.isModel)
        for (value, place) in zip(scale, [Float(0), 0.5, 1]) { #expect(abs(salt_scale_position(species.core, value) - place) < 1e-5, "\(species) at \(value)") }
        #expect(try abs(decode(species, sent) - shown) < shown * 0.001, "\(species)")
        for bad in [refused, 1e15, -0.001, .nan] { #expect(throws: FeedError.self, "\(species) \(bad)") { try decode(species, bad) } }
    }
    #expect(Species.clouds.here(0) == "0" && Species.clouds.here(0.4) == "<1" && Species.clouds.here(63.2) == "63" && Species.clouds.mean(63.24) == "63.2")
    #expect(Species.ozone.here(287.5) == "288" && Species.ozone.mean(287.53) == "287.5" && Species.carbonMonoxide.here(1.254) == "1.25" && Species.carbonMonoxide.mean(0.9314) == "0.931")
}

/// NASA's hourly averages give one field for each step: the middle of its three hours, asked for and named as that hour.
@Test func cloudsAreOneHourOfEachThree() throws {
    func das(_ start: String, _ size: Int, step: Int = 60) -> String {
        "Attributes {\n    time {\n        String grads_size \"\(size)\";\n        String grads_min \"\(start)\";\n        String grads_step \"\(step)mn\";\n    }\n}"
    }
    func catalog(_ start: String, _ size: Int) throws -> Catalog { try Catalog(das: das(start, size), offset: Species.clouds.timeOffset, isHourly: true) }
    // The numbers of NASA's page on January 1, 2027, whose newest hour was 08:30.
    let real = try catalog("00:30z01dec2017", 79641)
    #expect(real.first.fileName == "20171201_0130.f16" && real.newest.fileName == "20270101_0730.f16" && real.index(of: real.first) == 1 && real.index(of: real.newest) == 79639)
    let asked = try NASAFeed.query(real.newest, of: .clouds, in: real).removingPercentEncoding!
    #expect(asked.hasSuffix("/assim/tavg1_2d_rad_Nx.dods?cldtot[79639:79639][0:720][0:1151]"))
    #expect(try catalog("01:30z01dec2017", 1).newest.fileName == "20171201_0130.f16" && catalog("02:30z01dec2017", 3).first.fileName == "20171201_0430.f16")
    #expect(try (2...4).map { try catalog("00:30z01dec2017", $0).count } == [1, 1, 1] && catalog("00:30z01dec2017", 5).count == 2)
    for (start, size) in [("00:30z01dec2017", 1), ("00z01dec2017", 9)] { #expect(throws: FeedError.self) { try catalog(start, size) } }
    #expect(throws: FeedError.self) { try Catalog(das: das("01:30z01dec2017", 9, step: 180), isHourly: true) }
    #expect(throws: FeedError.self) { try Catalog(das: das("01:30z01dec2017", 9)) }
    // The hour before or after is refused, whatever index the server gave it.
    for late in [-1.0 / 24, 1.0 / 24] { #expect(throws: FeedError.self) { try NASAFeed.decode(reply(.clouds, days: step.serverDays + late), of: .clouds, expecting: step) } }
    _ = try NASAFeed.decode(reply(.clouds, days: step.serverDays), of: .clouds, expecting: step)

    #expect(step.label(hours: Species.clouds.hours) == "15 Dec 2026  13:00–14:00 UTC" && step.label(hours: Species.carbonMonoxide.hours) == "15 Dec 2026  12:00–15:00 UTC")
    #expect(own(.ozone).label(hours: Species.ozone.hours) == "15 Dec 2026  12:00 UTC")
    #expect(ModelStep(index: step.index + 3).label(hours: 1) == "15 Dec 2026  22:00–23:00 UTC" && ModelStep(index: step.index + 4).label(hours: 1) == "16 Dec 2026  01:00–02:00 UTC")
    #expect([Species.clouds, .carbonMonoxide, .rain, .ozone].map(\.span) == ["Average over this hour", "Average over these 3 hours", "Average over these 3 hours", "Values at this moment"])
}

/// Two layers on one clock with averages of different lengths. The time on screen changes with the layer, also while paused.
@MainActor @Test func theTimeShownFollowsTheLayersSpan() throws {
    try withFolder { folder in
        let engine = Engine(stores: [try filled(.rain, in: folder), try filled(.clouds, in: folder)], show: .rain)
        engine.seek(0.5)
        engine.paused = true
        let rain = engine.advance(to: 0)
        engine.show = .clouds
        var clouds = engine.advance(to: 1)
        for i in 2...20 { clouds = engine.advance(to: Double(i)) }
        #expect(rain.species == .rain && clouds.species == .clouds && clouds.window?.shown(at: clouds.phase).step == rain.window?.shown(at: rain.phase).step)
        #expect(rain.label?.contains("00–") == true && rain.label != clouds.label)
        let hours = [rain, clouds].map { $0.label!.matches(of: #/(\d\d):00/#).map { Int($0.1)! } }
        #expect(hours[0][1] - hours[0][0] == 3 && hours[1] == [hours[0][0] + 1, hours[0][0] + 2])
    }
}

@Test func rainScaleIsLogarithmic() {
    #expect(Species.rain.bottom == 0.03 && Species.rain.top == 30 && Species.rain.name == "Rain and snow")
    // Equal ratios take equal lengths of the bar.
    let a = salt_scale_position(SALT_LAYER_RAIN, 0.3), b = salt_scale_position(SALT_LAYER_RAIN, 3)
    #expect(abs((b - a) - (salt_scale_position(SALT_LAYER_RAIN, 30) - b)) < 1e-6)
    #expect(salt_scale_position(SALT_LAYER_RAIN, 0) == 0 && salt_scale_position(SALT_LAYER_RAIN, 200) == 1)
    for value in [Float(0.03), 0.1, 0.3, 1, 3, 10, 30] {
        #expect(abs(salt_scale_value(SALT_LAYER_RAIN, salt_scale_position(SALT_LAYER_RAIN, value)) - value) < value * 1e-5)
    }
    // Drizzle shows faintly and fades to nothing at the start of the scale, so showers have no hard edge.
    for theme in [Theme.night, .day] {
        for palette in Palette.allCases {
            func cover(_ value: Float) -> Float {
                var color = [Float](repeating: 1, count: 4)
                salt_color(Style(theme: theme, palette: palette).core(layers: 1), SALT_LAYER_RAIN, value, &color)
                return color[3]
            }
            #expect(cover(0.02) == 0 && cover(0.035) < 0.12, "\(theme) \(palette)")
            #expect(cover(0.07) > 0.05 && cover(0.07) < cover(0.2) - 0.1, "\(theme) \(palette)")
        }
    }
}

@Test func rainAsksItsOwnCollection() throws {
    let das = "Attributes {\n    time {\n        String grads_size \"81\";\n        String grads_min \"22:30z30dec2026\";\n        String grads_step \"180mn\";\n    }\n}"
    let catalog = try Catalog(das: das), served = ForecastRun(name: "20261231_00")!
    let forecast = try NASAFeed.query(served.first, of: .rain, in: catalog, at: NASAFeed.address(of: served, for: .rain))
    #expect(forecast.contains("/fcast/tavg3_2d_smp_Nx/tavg3_2d_smp_Nx.20261231_00.dods?prectot"))
    #expect(try NASAFeed.query(served.first, of: .rain, in: catalog).contains("/assim/tavg3_2d_smp_Nx.dods?prectot"))
}

/// A downpour in one cell must not punch holes in the light rain around it.
@MainActor @Test func aSharpPeakLeavesNoHoles() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try FieldStore(species: .rain, folder: folder)
    let even = step, peaks = step.advanced(by: 1)
    var cells = [Float16](repeating: 0.5, count: Int(SALT_CELLS))
    try store.save(cells.withUnsafeBytes { Data($0) }, for: even)
    for y in stride(from: 200, to: 520, by: 12) {
        for x in stride(from: 0, to: Int(SALT_COLUMNS), by: 12) { cells[y * Int(SALT_COLUMNS) + x] = 80 }
    }
    try store.save(cells.withUnsafeBytes { Data($0) }, for: peaks)
    let painter = try Painter(earth: URL(filePath: "Resources/black-marble-2016.jpg"), widestGlobe: 800, format: .bgra8Unorm)
    painter.style.globe = .dark   // rain over a city light can hide it
    let size = CGSize(width: 800, height: 800), layout = Layout(size: size, free: CGRect(origin: .zero, size: size))
    func picture(_ at: ModelStep) -> Data {
        let moment = Engine.Moment(species: .rain, phase: 0, longitude: 0, saltOpacity: 1, pair: (at, at, 0))
        return painter.snapshot(moment, store: store, layout: layout, size: size, scale: 1, labels: nil)!.dataProvider!.data! as Data
    }
    // Green rises with the scale, all the way.
    let after = picture(peaks), before = picture(even)
    #expect(stride(from: 1, to: after.count, by: 4).allSatisfy { Int(after[$0]) >= Int(before[$0]) - 2 })
}

// MARK: Forecast

private let run = ForecastRun(dayOf: step)   // starts 15 Dec 00 UTC, and step is 13:30 that day

@MainActor private func save(_ run: ForecastRun, into store: FieldStore, after newest: ModelStep, value: Float16 = 0.2, skipping: Set<Int> = []) throws {
    let field = [Float16](repeating: value, count: Int(SALT_CELLS)).withUnsafeBytes { Data($0) }
    for i in 1...FieldWindow.forecastCount where !skipping.contains(i) { try store.forecast(run)!.save(field, for: newest.advanced(by: i)) }
}

@MainActor private func withFolder(_ body: @MainActor (URL) throws -> Void) rethrows {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
}

/// Runs to the end of the loop and just past it.
@MainActor private func restart(_ engine: Engine, at time: Double) -> Engine.Moment {
    engine.seek(0.99999)
    _ = engine.advance(to: time)
    return engine.advance(to: time + 0.2)
}

@Test func readsForecastRuns() throws {
    #expect(run.name == "20261215_00" && run.label == "15 Dec 2026  00:00 UTC")
    #expect(ForecastRun(name: "20261215_00") == run)
    #expect(ForecastRun(name: "20261215_12") == nil && ForecastRun(name: ".DS_Store") == nil)
    // The time block NASA served for this run on 31 Dec 2026.
    let das = "Attributes {\n    time {\n        String grads_size \"81\";\n        String grads_min \"22:30z30dec2026\";\n        String grads_step \"180mn\";\n    }\n}"
    let catalog = try Catalog(das: das), served = ForecastRun(name: "20261231_00")!
    let analysis = served.first.advanced(by: 3)
    #expect(analysis.label == "31 Dec 2026  06:00–09:00 UTC")
    #expect(catalog.covers(served, after: analysis))
    #expect(!catalog.covers(run, after: analysis), "another run's name")
    #expect(!catalog.covers(served, after: served.first.advanced(by: -2)), "a gap after the analysis")
    #expect(catalog.covers(served, after: served.first.advanced(by: 40)) && !catalog.covers(served, after: served.first.advanced(by: 41)))
}

@Test func theForecastFollowsTheAnalysisWithoutAGap() {
    let w = FieldWindow(newest: step, run: run)
    #expect(w.steps.count == 240 && w.forecast.count == 40 && w.oldest.distance(to: w.last) == 279)
    #expect(w.steps.allSatisfy { w.id($0).run == nil } && w.forecast.allSatisfy { $0.run == run })
    #expect(w.forecast[0].step == step.advanced(by: 1))
    for phase in stride(from: 0.0, through: 1.0, by: 0.001) {
        let p = w.bracket(at: phase)
        #expect(p.a.distance(to: p.b) == 1 && p.a >= w.oldest && p.b <= w.last && (0...1).contains(p.mix))
        // Any forecast on screen is called a forecast.
        #expect((w.shown(at: phase).run != nil) == (p.a > step || p.b > step && p.mix > 0))
    }
    #expect(w.shown(at: w.boundary - 1e-6).step == step && w.shown(at: w.boundary + 1e-6).step == step.advanced(by: 1))
    // The same hour from an analysis, a run and a newer run are three fields, to the renderer too.
    let newer = ForecastRun(dayOf: step.advanced(by: 8)), next = step.advanced(by: 1)
    let ids = [FieldID(step: next), FieldID(step: next, run: run), FieldID(step: next, run: newer)]
    #expect(Set(ids.map(\.number)).count == 3)
    let pairs = [FieldWindow(newest: step.advanced(by: 2)), FieldWindow(newest: next), FieldWindow(newest: step), w, FieldWindow(newest: next, run: run), FieldWindow(newest: step, run: newer)]
    #expect(pairs[3].pair(step).number != pairs[1].pair(step).number && pairs[3].pair(step).number != pairs[5].pair(step).number)
    #expect(pairs[3].pair(next).number != pairs[4].pair(next).number && pairs[4].pair(next).number != pairs[0].pair(next).number)
}

@MainActor @Test func forecastsNeverMixWithAnalysis() throws {
    try withFolder { folder in
        let store = try filled(.salt, in: folder)
        try save(run, into: store, after: step)
        let next = step.advanced(by: 1)
        #expect(!store.available.contains(next) && !store.has(FieldID(step: next)) && store.has(FieldID(step: next, run: run)))
        #expect(store.bestWindow == FieldWindow(newest: step))
        // An analysis for the same hour is another file, and it is the one shown.
        try store.save([Float16](repeating: 0.3, count: Int(SALT_CELLS)).withUnsafeBytes { Data($0) }, for: next)
        @MainActor func first(_ id: FieldID) -> Float16 { store.field(id)!.bytes.load(as: Float16.self) }
        #expect(first(FieldID(step: next)) == 0.3 && first(FieldID(step: next, run: run)) == 0.2)
        #expect(FieldWindow(newest: next, run: run).id(next).run == nil)

        // Numbers: a forecast field has its own, and the 30 days have none of them.
        let window = FieldWindow(newest: step, run: run)
        let stats = StatsCache(store: store)
        stats.computeNow(window)
        #expect(stats.values.count == 240 && stats.values.keys.allSatisfy { $0 <= step })
        #expect(stats.values.values.allSatisfy { abs($0.mean - 0.1) < 1e-3 })
        #expect(abs(stats.value(window.forecast[0])!.mean - 0.2) < 1e-3 && stats.value(FieldID(step: next)) == nil)
    }
}

@MainActor @Test func aForecastMustMeetTheAnalysis() throws {
    try withFolder { folder in
        let store = try filled(.salt, in: folder)
        let plain = FieldWindow(newest: step)
        #expect(store.withForecast(plain) == plain, "no run yet")
        try save(run, into: store, after: step, skipping: [1])
        #expect(store.withForecast(plain) == plain, "the field after the analysis is missing")
        #expect(Engine(stores: [store], includesForecast: true).window == plain)
        let older = ForecastRun(dayOf: step.advanced(by: -8))
        try save(older, into: store, after: step, skipping: [7, 20])
        #expect(store.withForecast(plain).run == older, "a few later holes only fade")
        try save(run, into: store, after: step)
        #expect(store.withForecast(plain).run == run, "the newest run that fits")
        // A run too incomplete to use.
        let engine = Engine(stores: [store], includesForecast: true)
        #expect(engine.window == FieldWindow(newest: step, run: run))
        engine.offer(FieldWindow(newest: step.advanced(by: 20)), for: .salt)
        #expect(restart(engine, at: 0).window == FieldWindow(newest: step, run: run))
    }
}

@MainActor @Test func aNewRunWaitsForTheLoopToRestart() throws {
    try withFolder { folder in
        let store = try filled(.salt, in: folder)
        try save(run, into: store, after: step)
        let engine = Engine(stores: [store], includesForecast: true)
        engine.seek(0.9)
        #expect(engine.advance(to: 0).run == run)
        let newer = ForecastRun(dayOf: step.advanced(by: 8)), later = step.advanced(by: 4)
        // Four hours of analysis replace four of forecast, and the rest is all from the newer run.
        for i in 1...4 { try store.save(Data(count: FieldStore.fileSize), for: step.advanced(by: i)) }
        try save(newer, into: store, after: later)
        engine.offer(FieldWindow(newest: later), for: .salt)
        #expect(engine.advance(to: 0.1).run == run && engine.window?.newest == step)
        let window = try #require(restart(engine, at: 10).window)
        #expect(window == FieldWindow(newest: later, run: newer))
        #expect((1...4).allSatisfy { window.id(step.advanced(by: $0)).run == nil } && window.forecast.allSatisfy { $0.run == newer })
        #expect(!store.has(FieldID(step: later.advanced(by: 1), run: run)), "the old run is cleared")
        #expect(store.missing(in: window).isEmpty && window.forecast.allSatisfy(store.has))
    }
}

@MainActor @Test func theForecastLengthensTheLoopWithoutSpeedingIt() throws {
    try withFolder { folder in
        let store = try filled(.salt, in: folder)
        let plain = Engine(stores: [store])
        try save(run, into: store, after: step)
        let off = Engine(stores: [store]), on = Engine(stores: [store], includesForecast: true)
        var last = on.advance(to: 0)
        _ = plain.advance(to: 0); _ = off.advance(to: 0)
        for i in 1...2000 {
            let t = Double(i) / 5
            let a = plain.advance(to: t), b = off.advance(to: t), c = on.advance(to: t)
            // Off is the same as having no forecast at all.
            #expect(a.phase == b.phase && a.label == b.label && a.longitude == b.longitude && a.saltOpacity == b.saltOpacity && b.run == nil && b.window == FieldWindow(newest: step))
            #expect(b.longitude == -150 - 360 * b.phase)
            if t < 230 { #expect(abs(c.phase * 279 - a.phase * 239) < 1e-6 && abs(c.longitude - a.longitude) < 1e-6) }
            // The globe turns evenly, through the restart of the longer loop too.
            var turn = (last.longitude - c.longitude).truncatingRemainder(dividingBy: 360)
            if turn < -1 { turn += 360 }
            #expect(abs(turn - 72 / on.secondsPerTurn) < 1e-6)
            last = c
        }
        #expect(last.phase * 279 / 239 < 1 && last.window?.run == run)
    }
}

@MainActor @Test func theOptionWorksInTheMiddleOfTheLoop() throws {
    try withFolder { folder in
        let store = try filled(.salt, in: folder)
        try save(run, into: store, after: step)
        let engine = Engine(stores: [store])
        engine.seek(0.5)
        var last = engine.advance(to: 0)
        engine.includesForecast = true
        #expect(engine.advance(to: 0).window == last.window, "waits for the restart")
        #expect(restart(engine, at: 10).window?.run == run)

        // Off during the analysis: only the length changes.
        engine.seek(0.4)
        last = engine.advance(to: 20)
        engine.includesForecast = false
        var now = engine.advance(to: 20)
        #expect(now.window?.run == nil && now.label == last.label && now.pair?.a == last.pair?.a && abs(now.longitude - last.longitude) < 1e-6 && now.saltOpacity > 0.99)

        // Off during the forecast: it fades out, then the loop restarts. No jump in the globe or the fields.
        engine.includesForecast = true
        _ = restart(engine, at: 30)
        engine.seek(0.9)
        last = engine.advance(to: 40)
        #expect(last.run == run)
        engine.includesForecast = false
        for i in 1...300 {
            now = engine.advance(to: 40 + Double(i) / 60)
            #expect(abs(now.longitude - last.longitude) < 0.1 && abs(now.saltOpacity - last.saltOpacity) < 0.05)
            if (now.window?.run == nil) != (last.window?.run == nil) { #expect(last.saltOpacity < 0.02 && now.phase < 0.001) }
            last = now
        }
        #expect(last.window == FieldWindow(newest: step) && last.run == nil)

        // Off while paused: the newest analysis, at once.
        engine.includesForecast = true
        _ = restart(engine, at: 50)
        engine.seek(0.9)
        _ = engine.advance(to: 60)
        engine.paused = true
        engine.includesForecast = false
        now = engine.advance(to: 61)
        #expect(now.run == nil && now.window?.run == nil && now.saltOpacity > 0.9 && now.pair!.b >= step.advanced(by: -2))
    }
}

@MainActor @Test func layersWithAndWithoutAForecastTakeTurns() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder), dust = try filled(.dust, in: folder)
        try save(run, into: salt, after: step)
        let engine = Engine(stores: [salt, dust], show: .turns, includesForecast: true)
        #expect(engine.window?.run == run)
        var moment = restart(engine, at: 0)
        #expect(moment.species == .dust && moment.window?.run == nil && moment.saltOpacity < 0.05)
        moment = restart(engine, at: 10)
        #expect(moment.species == .salt && moment.window?.run == run)
        // Choosing dust during salt's forecast starts dust from its first day.
        engine.seek(0.9)
        _ = engine.advance(to: 20)
        engine.show = .dust
        for i in 1...300 { moment = engine.advance(to: 20 + Double(i) / 60) }
        #expect(moment.species == .dust && moment.run == nil && moment.phase < 0.02)
        // Choosing salt in the middle keeps the date.
        engine.seek(0.5)
        let before = engine.advance(to: 30)
        engine.paused = true
        engine.show = .salt
        moment = engine.advance(to: 30)
        #expect(moment.species == .salt && moment.label == before.label && moment.window?.run == run)
    }
}

@MainActor @Test func aMissingForecastFieldFades() throws {
    try withFolder { folder in
        let store = try filled(.salt, in: folder)
        try save(run, into: store, after: step, skipping: [10])
        let engine = Engine(stores: [store], includesForecast: true)
        engine.seek((239 + 9.5) / 279)
        var moment = engine.advance(to: 0)
        engine.secondsPerDay = 1e9
        for i in 1...100 { moment = engine.advance(to: Double(i) / 5) }
        #expect(moment.saltOpacity < 0.01)
    }
}

/// The hour drawn as a forecast, then as an analysis, by a renderer that keeps recent fields.
@MainActor @Test func anAnalysisIsNeverDrawnFromAKeptForecast() throws {
    try withFolder { folder in
        let store = try filled(.salt, in: folder), next = step.advanced(by: 1)
        try save(run, into: store, after: step, value: 0.02)
        try store.save([Float16](repeating: 0.2, count: Int(SALT_CELLS)).withUnsafeBytes { Data($0) }, for: next)
        let earth = URL(filePath: "Resources/black-marble-2016.jpg")
        let size = CGSize(width: 200, height: 200), layout = Layout(size: size, free: CGRect(origin: .zero, size: size))
        @MainActor func picture(_ painter: Painter, _ window: FieldWindow) -> Data {
            let moment = Engine.Moment(phase: 0, window: window, longitude: 0, saltOpacity: 1, pair: (step, next, 1))
            return painter.snapshot(moment, store: store, layout: layout, size: size, scale: 1, labels: nil)!.dataProvider!.data! as Data
        }
        let shared = try Painter(earth: earth, widestGlobe: 200), alone = try Painter(earth: earth, widestGlobe: 200)
        let forecast = picture(shared, FieldWindow(newest: step, run: run)), analysis = picture(shared, FieldWindow(newest: next, run: run))
        #expect(forecast != analysis && analysis == picture(alone, FieldWindow(newest: next)))
    }
}

@MainActor @Test func twoScreensAgreeAcrossTheBoundary() throws {
    try withFolder { folder in
        let store = try filled(.salt, in: folder)
        try save(run, into: store, after: step)
        let engine = Engine(stores: [store], includesForecast: true)
        engine.seek(239.0 / 279 - 0.001)
        let start = engine.advance(to: 100).phase
        for i in 1...600 {
            for time in [100 + Double(i) / 60, 100 + Double(i) / 60 - 0.006] {
                let moment = engine.advance(to: time)
                #expect(abs(moment.phase - start - (time - 100) / (engine.secondsPerTurn * 279 / 239)) < 1e-9)
                #expect((moment.run != nil) == (moment.phase > 239.0 / 279) && moment.saltOpacity > 0.99)
            }
        }
    }
}

/// Vapor has no forecast. Asking for one must leave its loop as it was.
@MainActor @Test func vaporRunsWithoutAForecast() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder), vapor = try filled(.vapor, in: folder)
        try save(run, into: salt, after: step)
        let engine = Engine(stores: [salt, vapor], show: .turns, includesForecast: true)
        #expect(engine.window?.run == run)
        let moment = restart(engine, at: 0)
        #expect(moment.species == .vapor && moment.window?.run == nil && moment.run == nil)
        #expect(restart(engine, at: 10).window?.run == run)
    }
}

@Test func eachRequestGoesToItsOwnDataset() throws {
    let das = "Attributes {\n    time {\n        String grads_size \"81\";\n        String grads_min \"22:30z30dec2026\";\n        String grads_step \"180mn\";\n    }\n}"
    let catalog = try Catalog(das: das), served = ForecastRun(name: "20261231_00")!
    let forecast = try NASAFeed.query(served.first, of: .dust, in: catalog, at: NASAFeed.address(of: served, for: .dust))
    #expect(forecast.contains("/fcast/tavg3_2d_aer_Nx/tavg3_2d_aer_Nx.20261231_00.dods?duexttau"))
    #expect(try NASAFeed.query(served.first, of: .salt, in: catalog).contains("/assim/tavg3_2d_aer_Nx.dods?ssexttau"))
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
    salt_color(Style().core(layers: 1), SALT_LAYER_SEA_SALT, salt_scale_value(SALT_LAYER_SEA_SALT, cbrt(0.05 / Species.sharedTop)), &color)
    let none = green(opacity: 0, second: false), one = green(opacity: 1, second: false), two = green(opacity: 1, second: true)
    #expect(abs((two - one) / (one - none) - Double(1 - color[3])) < 0.04)
}

/// Asked directly for two layers at different times, the renderer draws neither.
@MainActor @Test func theRendererRefusesDifferentTimes() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    var message = [CChar](repeating: 0, count: 512)
    let renderer = try #require(salt_renderer_create(Unmanaged.passUnretained(device).toOpaque(), UInt64(MTLPixelFormat.bgra8Unorm.rawValue), &message, 512))
    defer { salt_renderer_destroy(renderer) }
    #expect(salt_renderer_set_lights(renderer, [UInt8](repeating: 20, count: 64 * 32 * 4), 64, 32))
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

/// Lights of one texel, at a texel to the pixel, look as they would drawn four times as large and averaged down.
@MainActor @Test func smallLightsDoNotTwinkle() throws {
    let device = try #require(MTLCreateSystemDefaultDevice())
    var message = [CChar](repeating: 0, count: 512)
    let renderer = try #require(salt_renderer_create(Unmanaged.passUnretained(device).toOpaque(), UInt64(MTLPixelFormat.bgra8Unorm.rawValue), &message, 512))
    defer { salt_renderer_destroy(renderer) }
    var earth = [UInt8](repeating: 0, count: 1024 * 512 * 4)
    for y in 0..<512 { for x in 0..<1024 {
        let lit = x % 5 == 0 && y % 5 == 0
        for c in 0..<3 { earth[(y * 1024 + x) * 4 + c] = (lit ? [255, 225, 180] : [5, 8, 20])[c] }
    } }
    #expect(salt_renderer_set_lights(renderer, earth, 1024, 512))
    /// Linear green of the middle 100 pixels square, each the mean of its samples.
    func middle(samples: Int, longitude: Float) throws -> [Double] {
        let width = 100 * samples
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: width, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .shared
        let texture = try #require(device.makeTexture(descriptor: d))
        var frame = SaltFrame()
        (frame.centerX, frame.centerY, frame.radius) = (Float(width / 2), Float(width / 2), Float(138 * samples))
        frame.centerLongitude = longitude
        salt_renderer_draw(renderer, Unmanaged.passUnretained(texture as AnyObject).toOpaque(), &frame)
        var bytes = [UInt8](repeating: 0, count: width * width * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, width), mipmapLevel: 0)
        var out = [Double](repeating: 0, count: 100 * 100)
        for y in 0..<width { for x in 0..<width {
            let c = Double(bytes[(y * width + x) * 4 + 1]) / 255
            out[(y / samples) * 100 + x / samples] += (c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)) / Double(samples * samples)
        } }
        return out
    }
    func encoded(_ c: Double) -> Double { 255 * (c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055) }
    var squares = 0.0
    for longitude: Float in [0, 0.1, 0.2, 0.3] {
        let one = try middle(samples: 1, longitude: longitude), many = try middle(samples: 4, longitude: longitude)
        squares += zip(one, many).reduce(0) { $0 + pow(encoded($1.0) - encoded($1.1), 2) } / 40_000
    }
    #expect(squares.squareRoot() < 8)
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
    // It still gets its turn.
    engine.show = .together
    _ = engine.advance(to: 1)
    engine.show = .turns
    #expect(engine.advance(to: 2).species == .salt)
    engine.paused = false
    engine.seek(0.9999)
    _ = engine.advance(to: 3)
    let turn = engine.advance(to: 3.2)
    #expect(turn.species == .dust && turn.window == old)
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
    let all = FieldWindow(newest: steps[8])
    func path(_ i: Int, _ cache: MotionCache) -> Engine.Path {
        Engine.Path(before: i > 0 ? cache.now(all.pair(steps[i - 1])) : nil, across: cache.now(all.pair(steps[i])), after: i < 7 ? cache.now(all.pair(steps[i + 1])) : nil)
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

/// At every speed the last picture before a gap is gone by the time the date reaches the missing field.
@MainActor @Test func noPictureStandsUnderAnotherDate() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder), dust = try filled(.dust, in: folder), window = FieldWindow(newest: step)
        let gap = window.oldest.advanced(by: 100)
        try FileManager.default.removeItem(at: dust.folder.appending(path: gap.fileName))
        let stores = [salt, try FieldStore(species: .dust, folder: dust.folder)]
        for (show, speed) in [(Show.together, 2.0), (.dust, 2), (.dust, 8)] {
            let engine = Engine(stores: stores, show: show)
            engine.secondsPerDay = speed
            engine.seek(96.0 / 239)
            var time = 0.0, last = engine.advance(to: 0), seen = 0.0, after = 0.0
            while engine.phase * 239 < 106 {
                time += 1.0 / 60
                let moment = engine.advance(to: time), now = window.bracket(at: moment.phase)
                if let pair = moment.pair { #expect(pair.a == now.a && abs(pair.mix - now.mix) < 1e-9) } else { #expect(moment.saltOpacity == 0) }
                #expect(abs(moment.saltOpacity - last.saltOpacity) < 0.25, "no jump")
                if now.a == gap || now.b == gap { #expect(moment.pair == nil) }
                if now.b < gap { seen = max(seen, moment.saltOpacity) }
                if now.a > gap { after = moment.saltOpacity }
                last = moment
            }
            #expect(seen > 0.99 && after > 0.3)
            // Exactly at its own time a field beside the gap needs no other.
            for near in [99, 101] {
                engine.seek(Double(near) / 239)
                let moment = engine.advance(to: time + 1000), pair = try #require(moment.pair)
                #expect(moment.saltOpacity == 1 && window.oldest.distance(to: pair.mix < 0.5 ? pair.a : pair.b) == near && min(pair.mix, 1 - pair.mix) < 1e-6)
            }
        }
    }
}

/// Most fields do not fall on a whole number when their place in the loop is worked out, and a still shows each one in full.
@MainActor @Test func aStillBesideAGapShowsItsField() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder), window = FieldWindow(newest: step)
        for gap in stride(from: 40, to: 200, by: 2) {
            let url = salt.folder.appending(path: window.oldest.advanced(by: gap).fileName)
            try FileManager.default.removeItem(at: url)
        }
        // Every other field is missing, so each that is here stands between two gaps.
        let engine = Engine(stores: [try FieldStore(folder: salt.folder)])
        for k in stride(from: 41, to: 199, by: 2) {
            engine.seek(Double(k) / 239)
            let moment = engine.advance(to: Double(k) * 100)
            #expect(moment.pair != nil && moment.saltOpacity == 1, "\(k)")
        }
        // And one before a single gap.
        for gap in stride(from: 40, to: 200, by: 2) where gap != 124 { try salt.save(Data(count: FieldStore.fileSize), for: window.oldest.advanced(by: gap)) }
        let one = Engine(stores: [try FieldStore(folder: salt.folder)])
        for k in [123, 125] {
            one.seek(Double(k) / 239)
            #expect(one.advance(to: Double(k) * 100).saltOpacity == 1, "\(k)")
        }
    }
}

/// A forecast whose first field is damaged does not carry on from the analysis.
@MainActor @Test func aDamagedJoinLeavesTheForecastOut() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder)
        try save(run, into: salt, after: step)
        let first = try #require(salt.file(FieldID(step: step.advanced(by: 1), run: run)))
        try Data(repeating: 0xFF, count: FieldStore.fileSize).write(to: first)
        #expect(Engine(stores: [try FieldStore(folder: salt.folder)], includesForecast: true).window?.run == nil)
    }
}

/// The join is looked at again each time the days move on, on both sides.
@MainActor @Test func aJoinIsCheckedAgainWhenTheDaysMoveOn() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder)
        try save(run, into: salt, after: step)
        #expect(salt.runs(after: step) == [run])
        let next = step.advanced(by: 1), bad = Data(repeating: 0xFF, count: FieldStore.fileSize)
        try salt.save(Data(count: FieldStore.fileSize), for: next)
        try bad.write(to: try #require(salt.file(FieldID(step: next.advanced(by: 1), run: run))))
        #expect(salt.runs(after: next).isEmpty, "a damaged forecast field")
    }
    try withFolder { folder in
        let salt = try filled(.salt, in: folder)
        try save(run, into: salt, after: step)
        try Data(repeating: 0xFF, count: FieldStore.fileSize).write(to: try #require(salt.file(FieldID(step: step))))
        #expect(try FieldStore(folder: salt.folder).runs(after: step).isEmpty, "a damaged analysis")
    }
}

/// A still exactly at its field is drawn whatever its neighbors hold.
@MainActor @Test func aStillBesideADamagedFieldShowsItsField() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder), window = FieldWindow(newest: step)
        for k in [99, 101] { try Data(repeating: 0xFF, count: FieldStore.fileSize).write(to: salt.folder.appending(path: window.oldest.advanced(by: k).fileName)) }
        let store = try FieldStore(folder: salt.folder), engine = Engine(stores: [store])
        #expect(store.available.count == 240)
        engine.seek(100.0 / 239)
        let moment = engine.advance(to: 0), pair = try #require(moment.pair)
        #expect(moment.saltOpacity == 1 && store.field(window.id(pair.a)) != nil && store.field(window.id(pair.b)) != nil)
    }
}

/// A file named for the year 9999 must not make the search long, and the days both have may end at neither layer's newest field.
@MainActor @Test func twoLayersMeetBeforeAStrayField() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder), dust = try filled(.dust, in: folder)
        let far = try #require(ModelStep(date: Date(timeIntervalSince1970: 253_370_764_800 + 5400)))
        try FileManager.default.removeItem(at: dust.folder.appending(path: step.fileName))
        let blank = Data(count: FieldStore.fileSize)
        try blank.write(to: dust.folder.appending(path: FieldWindow(newest: step).oldest.advanced(by: -1).fileName))
        try blank.write(to: salt.folder.appending(path: FieldWindow(newest: step).oldest.advanced(by: -1).fileName))
        try blank.write(to: dust.folder.appending(path: step.advanced(by: 1).fileName))
        try blank.write(to: salt.folder.appending(path: far.fileName))
        let stores = try [salt, dust].map { try FieldStore(species: $0.species, folder: $0.folder) }
        let took = ContinuousClock().measure { #expect(Engine(stores: stores, show: .together).window?.newest == step.advanced(by: -1)) }
        #expect(took < .seconds(2), "\(took)")
    }
}

/// What the forecast says must not change a picture of the past.
@MainActor @Test func aForecastLeavesTheAnalysisAlone() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder)
        try save(run, into: salt, after: step)
        let engine = Engine(stores: [salt], includesForecast: true), window = try #require(engine.window)
        #expect(window.run == run)
        engine.seek(238.5 / 279)
        let path = try #require(engine.advance(to: 0).path)
        #expect(path.before != nil && path.across != nil && path.after == nil)
        engine.seek(239.5 / 279)
        #expect(try #require(engine.advance(to: 100).path).after != nil)
    }
}

/// Right size, wrong contents, or gone since the app started. Never drawn, counted or kept as present.
@MainActor @Test func aDamagedFieldIsGivenUp() throws {
    try withFolder { folder in
        let store = try filled(.salt, in: folder)
        for (k, bits) in [UInt16(0x7E00), 0x7C00, 0x8400, 0xFC00, 0x7BFF, Float16(100).bitPattern].enumerated() {
            let bad = step.advanced(by: -k), url = store.folder.appending(path: bad.fileName)
            var data = try Data(contentsOf: url)
            data.withUnsafeMutableBytes { $0.storeBytes(of: bits, toByteOffset: 4000, as: UInt16.self) }
            try data.write(to: url)
            #expect(store.available.contains(bad) && StatsCache.compute(url, of: .salt) == nil)
            #expect(store.field(bad) == nil && !store.available.contains(bad))
        }
        let gone = step.advanced(by: -9)
        try FileManager.default.removeItem(at: store.folder.appending(path: gone.fileName))
        #expect(store.field(gone) == nil && !store.available.contains(gone))
        #expect(store.field(step.advanced(by: -10)) != nil)
        // Damaged after it was read, and out of the few kept open since.
        let late = step.advanced(by: -20), url = store.folder.appending(path: late.fileName)
        #expect(store.field(late) != nil)
        for k in 21...30 { _ = store.field(step.advanced(by: -k)) }
        try Data(repeating: 0xFF, count: FieldStore.fileSize).write(to: url)
        #expect(store.field(late) == nil && !store.available.contains(late))
        // Downloaded again, it is used again.
        try store.save(Data(count: FieldStore.fileSize), for: step)
        #expect(store.field(step) != nil)
    }
}

/// A saved picture of someone's own folder leaves the folder as it was.
@MainActor @Test func aPictureChangesNothingInItsFolder() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder), dust = try filled(.dust, in: folder)
        for store in [salt, dust] {
            try save(run, into: store, after: step)
            try store.save(Data(count: FieldStore.fileSize), for: step.advanced(by: -400))
            let old = store.folder.appending(path: "20261215_1330.f16.sb-ad16a09f-V2XuRo")
            try Data(count: 3).write(to: old)
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-9000)], ofItemAtPath: old.path)
        }
        func list() throws -> [String] { try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted() }
        let before = try list(), out = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: out) }
        for more in [[], ["--forecast"]] { try snapshot([out.path, "600x400@1", "0.5", folder.path, "--layer", "together"] + more) }
        #expect(try list() == before)
        // Only what the app itself was saving is cleared from its own folder.
        let other = salt.folder.appending(path: "notes.f16.sb-old")
        try Data(count: 3).write(to: other)
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-9000)], ofItemAtPath: other.path)
        _ = try FieldStore(species: .salt, folder: salt.folder)
        #expect(FileManager.default.fileExists(atPath: other.path) && !FileManager.default.fileExists(atPath: salt.folder.appending(path: "20261215_1330.f16.sb-ad16a09f-V2XuRo").path))
    }
}

/// One layer two fields ahead and the other one: the day both have is shown, not the day they started from.
@MainActor @Test func twoLayersMoveToTheNewestDayBothHave() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder), dust = try filled(.dust, in: folder), blank = Data(count: FieldStore.fileSize)
        let engine = Engine(stores: [salt, dust], show: .together)
        // Neither offers the day that both have.
        for k in [1, 3] { try salt.save(blank, for: step.advanced(by: k)) }
        for k in [1, 2] { try dust.save(blank, for: step.advanced(by: k)) }
        engine.offer(FieldWindow(newest: step.advanced(by: 3)), for: .salt)
        engine.offer(FieldWindow(newest: step.advanced(by: 2)), for: .dust)
        engine.seek(0.9999)
        _ = engine.advance(to: 0)
        for i in 1...60 { _ = engine.advance(to: Double(i) / 30) }
        #expect(engine[.salt].window?.newest == step.advanced(by: 1) && engine[.dust].window?.newest == step.advanced(by: 1))
    }
}

/// A forecast in a saved picture is named, whatever is hidden.
@MainActor @Test func theWordForecastCannotBeHidden() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder)
        try save(run, into: salt, after: step)
        let engine = Engine(stores: [salt], includesForecast: true), size = CGSize(width: 1800, height: 1169)
        let all = Arrangement(hidden: [.date, .timeline, .dataset]), free = CGRect(x: 0, y: 70, width: 1800, height: 1065)
        for (arrangement, phase, isShown) in [(all, 0.95, true), (all, 0.5, false), (Arrangement(), 0.95, false)] {
            engine.seek(phase)
            let word = ForecastWord(pixelsPerPoint: 1, look: Style(), layout: Layout(size: size, free: free, arrangement: arrangement))
            word.update(engine.advance(to: phase * 1000), showsPanels: true)
            #expect(word.isHidden != isShown)
            word.update(engine.advance(to: phase * 1000), showsPanels: false)
            #expect(word.isHidden == (phase == 0.5))
        }
        // And the picture itself has it.
        let out = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: out) }
        @MainActor func picture(_ phase: String) throws -> [UInt8] {
            try snapshot([out.path, "1800x1169@1", phase, salt.folder.path, "--forecast", "--no-places", "--hide", "date,timeline,dataset,legend,chart,sources"])
            let image = try #require(CGImageSourceCreateWithURL(out as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
            let context = try #require(CGContext(data: nil, width: 1800, height: 1169, bitsPerComponent: 8, bytesPerRow: 1800, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1800, height: 1169))
            return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: 1800 * 1169))
        }
        // The left and right edges, clear of the globe, where only words are.
        func bright(_ p: [UInt8]) -> Int { p.indices.filter { ($0 % 1800 < 300 || $0 % 1800 >= 1500) && p[$0] > 150 }.count }
        #expect(try bright(picture("0.95")) > bright(picture("0.5")) + 200)
    }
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

@MainActor @Test func aNewWindowRestartsTheLoopForBoth() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder), dust = try filled(.dust, in: folder)
        for store in [salt, dust] { store.prune(before: FieldWindow(newest: step).oldest.advanced(by: 8)) }
        let engine = Engine(stores: [salt, dust], show: .together), new = FieldWindow(newest: step.advanced(by: 8))
        for i in 1...8 { try salt.save(Data(count: FieldStore.fileSize), for: step.advanced(by: i)) }
        engine.seek(0.5)
        let date = engine.window!.bracket(at: engine.phase).a
        engine.offer(new, for: .salt)
        #expect(engine[.salt].window == new && engine[.dust].window == new)
        // Both were still loading, so the date on screen stays.
        #expect(new.bracket(at: engine.phase + 1e-9).a == date)
    }
}

// MARK: Two layers with a forecast

@MainActor @Test func twoLayersShowAForecastOnlyFromOneRun() throws {
    let older = ForecastRun(dayOf: step.advanced(by: -8)), plain = FieldWindow(newest: step)
    try withFolder { folder in
        let salt = try filled(.salt, in: folder), dust = try filled(.dust, in: folder)
        @MainActor func window(_ on: Bool = true) -> FieldWindow? {
            let engine = Engine(stores: [salt, dust], show: .together, includesForecast: on)
            #expect(engine[.salt].window == engine[.dust].window)
            return engine.window
        }
        try save(run, into: salt, after: step)
        #expect(window() == plain, "dust has no run")
        #expect(Engine(stores: [salt, dust], includesForecast: true).window?.run == run, "salt alone still has its own")
        try save(older, into: dust, after: step)
        #expect(window() == plain, "two different runs")
        #expect(salt.runs(after: step) == [run] && dust.runs(after: step) == [older], "neither run is lost")
        // A run both have, though salt also has a newer one.
        try save(older, into: salt, after: step)
        #expect(salt.withForecast(plain).run == run)
        #expect(window() == FieldWindow(newest: step, run: older))
        #expect(salt.runs(after: step) == [run, older])
        // Dust's copy does not meet the analysis.
        try save(run, into: dust, after: step, skipping: [1])
        #expect(window()?.run == older)
        try save(run, into: dust, after: step)
        #expect(window(false) == plain)
        #expect(window()?.run == run)
    }
}

@MainActor @Test func twoLayersAgreeThroughTheForecast() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder), dust = try filled(.dust, in: folder)
        for store in [salt, dust] { try save(run, into: store, after: step, skipping: store === dust ? [20] : []) }
        let engine = Engine(stores: [salt, dust], show: .together, includesForecast: true)
        for phase in [0.2, 0.7713, 0.772, 0.8, 0.95] {
            engine.seek(phase)
            let moment = engine.advance(to: phase * 1000), window = try #require(moment.window), pair = try #require(moment.pair)
            #expect(moment.layers == [.salt, .dust] && window.run == run)
            #expect((moment.run != nil) == (pair.a > step || pair.b > step && pair.mix > 0))
            for id in [window.id(pair.a), window.id(pair.b)] { #expect(salt.has(id) && dust.has(id)) }
            #expect(moment.path?.across != nil && moment.secondPath?.across != nil)
        }
        // A forecast field only dust lacks hides both.
        engine.seek((239 + 19.5) / 279)
        engine.secondsPerDay = 1e9
        var moment = engine.advance(to: 2000)
        for i in 1...100 { moment = engine.advance(to: 2000 + Double(i) / 5) }
        #expect(moment.saltOpacity < 0.01)
    }
}

@MainActor @Test func theForecastOptionReachesBothLayers() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder), dust = try filled(.dust, in: folder)
        for store in [salt, dust] { try save(run, into: store, after: step) }
        let engine = Engine(stores: [salt, dust], show: .together), plain = FieldWindow(newest: step)
        @MainActor func windows() -> [FieldWindow?] { [engine[.salt].window, engine[.dust].window] }
        engine.seek(0.5)
        _ = engine.advance(to: 0)
        engine.includesForecast = true
        #expect(windows() == [plain, plain] && engine.nextRun == run, "waits for the restart")
        #expect(restart(engine, at: 10).window?.run == run && windows()[0] == windows()[1])

        // Off during the analysis, at once and for both.
        engine.seek(0.4)
        let label = engine.advance(to: 20).label
        engine.includesForecast = false
        var now = engine.advance(to: 20)
        #expect(windows() == [plain, plain] && now.label == label && now.saltOpacity > 0.99)

        // Off during the forecast: both fade, then the loop restarts.
        engine.includesForecast = true
        _ = restart(engine, at: 30)
        engine.seek(0.9)
        var last = engine.advance(to: 40)
        #expect(last.run == run)
        engine.includesForecast = false
        for i in 1...300 {
            now = engine.advance(to: 40 + Double(i) / 60)
            #expect(windows()[0] == windows()[1] && abs(now.saltOpacity - last.saltOpacity) < 0.05)
            if (now.window?.run == nil) != (last.window?.run == nil) { #expect(last.saltOpacity < 0.02) }
            last = now
        }
        #expect(windows() == [plain, plain] && last.run == nil)
    }
}

@MainActor @Test func leavingTheSharedViewBringsBackALayersOwnForecast() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder), dust = try filled(.dust, in: folder), vapor = try filled(.vapor, in: folder)
        try save(run, into: salt, after: step)
        let engine = Engine(stores: [salt, dust, vapor], show: .together, includesForecast: true)
        engine.paused = true
        engine.seek(0.5)
        let before = engine.advance(to: 0)
        #expect(before.window?.run == nil)
        engine.show = .salt
        var moment = engine.advance(to: 1)
        #expect(moment.layers == [.salt] && moment.window?.run == run && moment.label == before.label && moment.top == nil)
        engine.show = .together
        moment = engine.advance(to: 2)
        #expect(moment.second == .dust && moment.window?.run == nil && moment.label == before.label)
        // Vapor is always alone.
        engine.show = .vapor
        moment = engine.advance(to: 3)
        #expect(moment.layers == [.vapor] && moment.run == nil && moment.top == nil)
    }
    #expect(Show.together.species == [.salt, .dust])
}

/// Forecast and analysis of one hour, for both layers, from a renderer that keeps recent fields.
@MainActor @Test func aKeptForecastIsNeverDrawnAsAnalysisInEitherLayer() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder), dust = try filled(.dust, in: folder), next = step.advanced(by: 1)
        for (store, value) in [(salt, Float16(0.02)), (dust, 0.02)] {
            try save(run, into: store, after: step, value: value)
            try store.save([Float16](repeating: 0.3, count: Int(SALT_CELLS)).withUnsafeBytes { Data($0) }, for: next)
        }
        let earth = URL(filePath: "Resources/black-marble-2016.jpg")
        let size = CGSize(width: 200, height: 200), layout = Layout(size: size, free: CGRect(origin: .zero, size: size))
        @MainActor func picture(_ painter: Painter, _ window: FieldWindow) -> Data {
            let moment = Engine.Moment(phase: 0, window: window, longitude: 0, saltOpacity: 1, pair: (step, next, 1), second: .dust, top: Species.sharedTop)
            return painter.snapshot(moment, store: salt, second: dust, layout: layout, size: size, scale: 1, labels: nil)!.dataProvider!.data! as Data
        }
        let shared = try Painter(earth: earth, widestGlobe: 200, format: .bgra8Unorm), alone = try Painter(earth: earth, widestGlobe: 200, format: .bgra8Unorm)
        let forecast = picture(shared, FieldWindow(newest: step, run: run)), analysis = picture(shared, FieldWindow(newest: next, run: run))
        #expect(forecast != analysis && analysis == picture(alone, FieldWindow(newest: next)))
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
        for seconds in [8.0, 2] {
            // Lets the jumps above finish first.
            try await Task.sleep(for: .seconds(3))
            engine.secondsPerDay = seconds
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
            print("COST \(show.rawValue) at \(seconds) s a day: longest wait \(waits.max()!) ms, over 8 ms \(waits.filter { $0 > 8 }.count) of \(waits.count), cpu \(share * 100)% of a core, footprint +\(footprint() - before) MB")
            var heap = malloc_statistics_t()
            malloc_zone_statistics(nil, &heap)
            print("COST \(show.rawValue) in use: textures \(Double(painter.device.currentAllocatedSize) / 1_048_576) MB, heap \(Double(heap.size_in_use) / 1_048_576) MB")
        }
    }
}

/// Every part of a sum must come from the forecast run, not only the first.
@Test func aSumAsksForEveryPart() throws {
    let das = "Attributes {\n    time {\n        String grads_size \"81\";\n        String grads_min \"22:30z30dec2026\";\n        String grads_step \"180mn\";\n    }\n}"
    let served = ForecastRun(name: "20261231_00")!
    let query = try NASAFeed.query(served.first.advanced(by: 3), of: .carbon, in: Catalog(das: das), at: NASAFeed.address(of: served, for: .carbon))
    let part = "[3:3][0:720][0:1151]"
    #expect(query.removingPercentEncoding!.hasSuffix("20261231_00.dods?ocexttau\(part),bcexttau\(part),brexttau\(part)"))
}

@Test func waitingBetweenTriesNeverOverflows() {
    #expect((1...6).map(Updater.minutes(afterFailures:)) == [1, 2, 4, 8, 15, 15])
    #expect(Updater.minutes(afterFailures: 64) == 15 && Updater.minutes(afterFailures: 100_000) == 15)
}

@Test func theReasonOnScreenMatchesTheProblem() {
    #expect(Updater.reason(for: FeedError.badReply("x")).contains("no usable data"))
    #expect(Updater.reason(for: URLError(.timedOut)).contains("not answering"))
    #expect(Updater.reason(for: URLError(.notConnectedToInternet)).contains("No internet"))
    #expect(Updater.reason(for: CocoaError(.fileWriteNoPermission)).contains("could not be saved"))
    #expect(Updater.reason(for: CocoaError(.fileWriteOutOfSpace)).contains("disk is nearly full"))
    #expect(Updater.reason(for: URLError(.serverCertificateUntrusted)).contains("sign-in page"))
}

/// Paused for weeks, new data keeps arriving but only the days on screen and the newest 30 days stay.
@MainActor @Test func aPausedLoopDoesNotFillTheDisk() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try FieldStore(folder: folder), blank = Data(count: FieldStore.fileSize)
    let shown = FieldWindow(newest: step), latest = FieldWindow(newest: step.advanced(by: 300))
    let between = step.advanced(by: 30), kept = [shown.oldest, shown.newest, latest.oldest, latest.newest]
    for s in kept + [between, shown.oldest.advanced(by: -1)] { try store.save(blank, for: s) }
    store.prune(before: latest.oldest, except: shown)
    #expect(store.available == Set(kept))

    let runs = (0..<5).map { ForecastRun(dayOf: step.advanced(by: 8 * $0)) }
    for run in runs { try #require(store.forecast(run)).save(blank, for: run.first) }
    store.pruneForecasts(keeping: [runs[0]])
    #expect(runs.map { store.has(FieldID(step: $0.first, run: $0)) } == [true, false, false, true, true])
}

/// A layer chosen for the first time gets its window while the globe is turning.
@MainActor @Test func aLayerArrivingDoesNotJumpTheGlobeOrKeepOldNumbers() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder)
        let engine = Engine(stores: [salt, try FieldStore(species: .dust, folder: folder.appending(path: "none"))])
        let panels = PanelsLayer(pixelsPerPoint: 1), size = CGSize(width: 1800, height: 1169)
        panels.place(Layout(size: size, free: CGRect(origin: .zero, size: size)))
        // The second of its two panels holds the numbers.
        @MainActor func numbers(_ moment: Engine.Moment) -> Float {
            panels.update(moment, stats: moment.layers.map { engine[$0].statistics })
            return panels.sublayers![1].opacity
        }
        engine.seek(0.4)
        #expect(numbers(engine.advance(to: 0)) == 1)
        engine.show = .dust
        var last = engine.advance(to: 0)
        for i in 1...300 { last = engine.advance(to: Double(i) / 60) }
        #expect(last.species == .dust && last.window == nil && numbers(last) == 0)
        engine.offer(FieldWindow(newest: step), for: .dust)
        let next = engine.advance(to: 301.0 / 60)
        // No field has arrived, so there are no numbers to show, and the date waits clear of the faded start.
        #expect(next.phase < 0.02 && next.isWaiting && numbers(next) == 0)
        #expect(abs((next.longitude - last.longitude).remainder(dividingBy: 360)) < 0.1)
    }
}

/// While paused nothing moves on, so a layer that arrives must show at once.
@MainActor @Test func aLayerArrivingWhilePausedIsVisible() throws {
    try withFolder { folder in
        let engine = Engine(stores: [try filled(.salt, in: folder), try FieldStore(species: .dust, folder: folder.appending(path: "none"))])
        engine.seek(0.4)
        _ = engine.advance(to: 0)
        engine.paused = true
        engine.show = .dust
        let before = engine.advance(to: 1)
        #expect(before.species == .dust && before.saltOpacity == 0)
        let blank = Data(count: FieldStore.fileSize)
        for s in FieldWindow(newest: step).steps { try engine[.dust].store.save(blank, for: s) }
        engine.offer(FieldWindow(newest: step), for: .dust)
        let after = engine.advance(to: 60)
        #expect(after.saltOpacity > 0.99 && after.pair != nil)
        #expect(abs((after.longitude - before.longitude).remainder(dividingBy: 360)) < 0.001)
    }
}

@Test func aScreenIsRebuiltOnlyWhenItsShapeChanges() {
    let built = ScreenShape(id: 1, frame: CGRect(x: 0, y: 0, width: 1800, height: 1169), visible: CGRect(x: 0, y: 70, width: 1800, height: 1065),
                            scale: 2, framesPerSecond: 120)
    var docked = built
    #expect(docked == built)
    docked.visible.size.width -= 80
    #expect(docked != built)
    #expect(built.widestGlobe == 2338)
}

@MainActor @Test func movementAskedForIsReadyOnceAwaited() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try FieldStore(folder: folder)
    for i in 0...1 { try store.save(Data(count: FieldStore.fileSize), for: step.advanced(by: i)) }
    let motions = MotionCache(store: store), pair = FieldWindow(newest: step.advanced(by: 1)).pair(step)
    motions.prepare([pair])
    #expect(motions.isPreparing && motions[pair] == nil)
    await motions.prepared()
    #expect(!motions.isPreparing && motions[pair] != nil)
}

/// A layer's first load at the pace measured from NASA: three fields at a time, each 6.6 seconds, against a loop that plays one every 1.8.
@MainActor private func firstLoad(_ engine: Engine, _ species: Species, from start: Double, seconds: Double, failing: Set<ModelStep> = [],
                                  each: (Engine.Moment, Double) -> Void) throws {
    let track = engine[species], window = FieldWindow(newest: own(species)), field = [Float16](repeating: 0.1, count: Int(SALT_CELLS)).withUnsafeBytes { Data($0) }
    engine.offer(window, for: species)
    let next = window.bracket(at: engine.phase).a, missing = track.store.missing(in: window)
    var queue = missing.filter { $0 >= next } + missing.filter { $0 < next }, arrived = 0.0
    for i in 0..<Int(seconds * 20) {
        let time = Double(i) / 20
        while !queue.isEmpty, arrived + 2.2 <= time {
            arrived += 2.2
            let step = queue.removeFirst()
            if failing.contains(step) { track.failed.insert(step) } else { try track.store.save(field, for: step) }
        }
        each(engine.advance(to: start + time), time)
    }
}

@MainActor @Test func aFirstLoadNeverPlaysAheadOfItsData() throws {
    try withFolder { folder in
        let engine = Engine(stores: [try FieldStore(species: .rain, folder: folder.appending(path: "rain"))], show: .rain)
        var dark = 0, dates = Set<String>()
        try firstLoad(engine, .rain, from: 0, seconds: 400) { moment, time in
            if time > 10, moment.saltOpacity < 0.9 { dark += 1 }
            if let label = moment.label { dates.insert(label) }
        }
        #expect(dark < 160, "\(Double(dark) / 20) seconds of a blank globe")
        #expect(dates.count > 100, "the dates go on as fields arrive")
    }
}

/// Fields NASA will not give must not stop a first load.
@MainActor @Test func aFirstLoadPassesFieldsThatFail() throws {
    try withFolder { folder in
        let engine = Engine(stores: [try FieldStore(species: .carbon, folder: folder.appending(path: "carbon"))], show: .carbon)
        let oldest = FieldWindow(newest: own(.carbon)).oldest
        var dates = Set<String>(), last = 0.0
        try firstLoad(engine, .carbon, from: 0, seconds: 120, failing: Set([10, 11, 25].map(oldest.advanced(by:)))) { moment, _ in
            if let label = moment.label { dates.insert(label) }
            last = moment.phase
        }
        #expect(last * 239 > 27 && dates.count > 25)
    }
}

/// Rain was left at 63 fields. Coming back must show them at once, not wait where the last layer was.
@MainActor @Test func aHalfLoadedLayerStartsWhereItHasData() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder), whole = try filled(.rain, in: folder), window = FieldWindow(newest: own(.rain))
        for s in window.steps.dropFirst(63) { try FileManager.default.removeItem(at: whole.folder.appending(path: s.fileName)) }
        // The newest field anchors the same 30 days.
        try whole.save(Data(count: FieldStore.fileSize), for: window.newest)
        let engine = Engine(stores: [salt, try FieldStore(species: .rain, folder: whole.folder)])
        engine.seek(0.8)
        var last = engine.advance(to: 0)
        let turn = last.longitude
        engine.show = .rain
        for i in 1...120 {
            let moment = engine.advance(to: Double(i) / 60)
            #expect(abs((moment.longitude - last.longitude).remainder(dividingBy: 360)) < 0.2, "the globe never jumps")
            last = moment
        }
        #expect(last.species == .rain && last.pair != nil && last.saltOpacity > 0.9 && !last.isWaiting && last.label != nil)
        #expect(last.loaded == [0...62, 239...239])
        #expect(engine.status == "Loading rain and snow, 64 of 240 fields" && engine.statuses.count == 1)
        #expect(abs((last.longitude - turn).remainder(dividingBy: 360) + 3) < 0.2, "and turns at its usual speed")
    }
}

/// The words of a layer go with its picture, and the next layer's never stand beside the last one's globe.
@MainActor @Test func wordsLeaveWithTheirLayer() throws {
    try withFolder { folder in
        let engine = Engine(stores: [try filled(.vapor, in: folder), try FieldStore(species: .sulfateNitrate, folder: folder.appending(path: "none"))], show: .vapor)
        engine.seek(0.4)
        var last = engine.advance(to: 0), changed = 0.0
        engine.show = .sulfateNitrate
        for i in 1...120 {
            let moment = engine.advance(to: Double(i) / 60)
            if moment.species != last.species { #expect(last.captions < 0.02 && last.saltOpacity < 0.02); changed = Double(i) / 60 }
            if moment.species == .vapor { #expect(moment.captions < moment.saltOpacity + 0.05) }
            last = moment
        }
        #expect(changed > 0 && changed < 0.8, "and the change is quick")
        #expect(last.isWaiting && last.label == nil && last.captions > 0.99)
        #expect(engine.status == "Loading sulfate and nitrate, 0 of 240 fields")
        engine[.sulfateNitrate].problem = "No internet connection. Trying again soon"
        #expect(engine.status == "No internet connection. Trying again soon")
    }
}

/// In a first download the loop waits for a field again and again. The globe does not go back to all night each time.
@MainActor @Test func theSunWaitsWithTheLoop() throws {
    try withFolder { folder in
        let engine = Engine(stores: [try filled(.salt, in: folder), try FieldStore(species: .dust, folder: folder.appending(path: "none"))], show: .salt)
        engine.daylight = .shown
        engine.seek(0.4)
        #expect(engine.advance(to: 0).sun != nil)
        engine.show = .dust
        var last = engine.advance(to: 1.0 / 60), first: Sun?
        for i in 2...180 {
            let moment = engine.advance(to: Double(i) / 60), sun = try #require(moment.sun)
            #expect(abs((sun.longitude - last.sun!.longitude).remainder(dividingBy: 360)) < 6)
            if moment.isWaiting, first == nil { first = sun }
            last = moment
        }
        let held = try #require(first).longitude
        #expect(last.isWaiting && last.label == nil && abs((last.sun!.longitude - held).remainder(dividingBy: 360)) < 1)
    }
}

/// Everything here: no status, no marks on the timeline, and one missing field still only fades.
@MainActor @Test func aWholeLayerSaysNothingAboutLoading() throws {
    try withFolder { folder in
        let engine = Engine(stores: [try filled(.rain, in: folder)], show: .rain)
        engine[.rain].problem = "NASA's server is not answering. Trying again soon"
        let moment = engine.advance(to: 0)
        #expect(engine.status == nil && moment.loaded == nil && !moment.isWaiting && moment.captions == 1)
    }
}

/// City lights are left out of the Day globe on purpose, so nothing there may say they are shown.
@Test func dayNeverPromisesCityLights() {
    #expect(Globe.lights.name(in: .night) == "City Lights" && Globe.lights.name(in: .dusk) == "City Lights")
    #expect(Globe.lights.name(in: .day) != "City Lights" && Globe.outlines.name(in: .day) == Globe.outlines.name)
}

/// The app was quit with 63 fields and opened again after NASA published more.
@MainActor @Test func aRelaunchedFirstLoadGoesOn() throws {
    try withFolder { folder in
        let window = FieldWindow(newest: own(.rain)), field = Data(count: FieldStore.fileSize), before = try FieldStore(species: .rain, folder: folder)
        for s in window.steps.prefix(65).map({ $0.advanced(by: -2) }) { try before.save(field, for: s) }
        let engine = Engine(stores: [try FieldStore(species: .rain, folder: folder)], show: .rain)
        #expect(engine.window?.newest == window.oldest.advanced(by: 62))
        _ = engine.advance(to: 0)
        engine.offer(window, for: .rain)
        #expect(engine.window == window && engine.status == "Loading rain and snow, 63 of 240 fields")
        for i in 1...60 { _ = engine.advance(to: Double(i) / 60) }
        #expect(!engine.advance(to: 1.02).isWaiting)
    }
}

/// NASA stops answering after 45 fields: the last tries fail and the rest is never asked for.
@MainActor @Test func anOutageNeverLeavesAnEmptyGlobe() throws {
    try withFolder { folder in
        let engine = Engine(stores: [try FieldStore(species: .rain, folder: folder)], show: .rain), window = FieldWindow(newest: own(.rain))
        for s in window.steps.prefix(45) { try engine[.rain].store.save(Data(count: FieldStore.fileSize), for: s) }
        engine.offer(window, for: .rain)
        engine[.rain].failed = Set((45..<56).map(window.oldest.advanced(by:)))
        var dark = 0, time = 0.0
        @MainActor func run(_ seconds: Int) { for _ in 0..<seconds * 20 { time += 0.05; if engine.advance(to: time).saltOpacity < 0.5 { dark += 1 } } }
        run(300)
        #expect(dark < 80 && engine.phase * 239 < 45, "\(Double(dark) / 20) seconds of a blank globe")
        // Even from inside the gap it finds its way back.
        engine.seek(50.0 / 239)
        dark = 0
        run(20)
        #expect(dark < 120, "\(Double(dark) / 20) seconds of a blank globe")
    }
}

/// Forecast fields that are missing were never promised, so the loop passes them even while analysis fields are still loading.
@MainActor @Test func aMissingForecastFieldNeverStopsAFirstLoad() throws {
    try withFolder { folder in
        let store = try filled(.salt, in: folder), window = FieldWindow(newest: step)
        try save(run, into: store, after: step, skipping: [20])
        let missing = (40..<46).map(window.oldest.advanced(by:))
        for s in missing { try FileManager.default.removeItem(at: store.folder.appending(path: s.fileName)) }
        let engine = Engine(stores: [try FieldStore(folder: store.folder)], includesForecast: true)
        engine[.salt].failed = Set(missing)
        #expect(engine.window?.run == run)
        engine.seek(254.0 / 279)
        for i in 0..<1200 { _ = engine.advance(to: Double(i) / 20) }
        #expect(engine.phase < 0.5, "the loop went on past the hole and started again")
    }
}

/// A little of one layer must not give a lot of the other its hue, on the globe or in the key.
@MainActor @Test(arguments: [Palette.byLayer, .neon, .soft]) func theStrongerLayerSetsTheHue(_ palette: Palette) throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let little: Float = 0.03, much: Float = 0.8
    func stored(_ species: Species, _ values: [Float]) throws -> FieldStore {
        let store = try FieldStore(species: species, folder: folder.appending(path: species.folderName))
        for (i, v) in values.enumerated() { try store.save([Float16](repeating: Float16(v), count: Int(SALT_CELLS)).withUnsafeBytes { Data($0) }, for: step.advanced(by: i)) }
        return store
    }
    let salt = try stored(.salt, [little, much]), dust = try stored(.dust, [much, little])
    let size = CGSize(width: 400, height: 400), layout = Layout(size: size, free: CGRect(origin: .zero, size: size))
    for theme in [Theme.night, .day] {
        let look = Style(theme: theme, palette: palette)
        let painter = try Painter(earth: URL(filePath: "Resources/black-marble-2016.jpg"), widestGlobe: 400, format: .bgra8Unorm)
        painter.style = look
        /// Red less blue over open ocean at the middle of the globe.
        func warmth(_ i: Int) -> Int {
            let at = step.advanced(by: i)
            let moment = Engine.Moment(phase: 0, longitude: -15, saltOpacity: 1, pair: (at, at, 0), second: .dust, top: Species.sharedTop)
            let p = [UInt8](painter.snapshot(moment, store: salt, second: dust, layout: layout, size: size, scale: 1, labels: nil)!.dataProvider!.data! as Data)
            let o = ((400 - Int(layout.center.y)) * 400 + Int(layout.center.x)) * 4
            return Int(p[o + 2]) - Int(p[o])
        }
        #expect(warmth(0) > 30 && warmth(1) < -30, "\(theme) globe \(warmth(0)) \(warmth(1))")
        let key = try #require(PanelsLayer.legendPicture(look, [.salt, .dust])), q = [UInt8](key.dataProvider!.data! as Data), n = key.width
        func inKey(_ s: Float, _ d: Float) -> Int {
            let x = Int(cbrt(s) * Float(n - 1)), y = n - 1 - Int(cbrt(d) * Float(n - 1)), o = (y * n + x) * 4
            return Int(q[o]) - Int(q[o + 2])
        }
        #expect(inKey(little, much) > 30 && inKey(much, little) < -30, "\(theme) key \(inKey(little, much)) \(inKey(much, little))")
    }
}

/// An average is named by the three hours it covers and an instant by its time. Between two averages the name changes when one period ends and the next begins.
@MainActor @Test func timesOnScreenAreThePeriodsAveraged() throws {
    let format = ISO8601DateFormatter()
    func label(_ text: String, _ offset: Int) -> String? { ModelStep(date: format.date(from: text)!, offset: offset)?.label }
    #expect(label("2026-12-22T22:30:00Z", 5400) == "22 Dec 2026  21:00–24:00 UTC")
    #expect(label("2027-01-01T01:30:00Z", 5400) == "1 Jan 2027  00:00–03:00 UTC")
    #expect(label("2026-12-22T21:00:00Z", 0) == "22 Dec 2026  21:00 UTC")
    let window = FieldWindow(newest: step), one = 1 / Double(window.intervals)
    for i in [0, 7, 100] {
        #expect(window.shown(at: (Double(i) + 0.49) * one).step == window.oldest.advanced(by: i))
        #expect(window.shown(at: (Double(i) + 0.51) * one).step == window.oldest.advanced(by: i + 1))
    }
    #expect(window.steps.count == 240 && step.date.timeIntervalSince(window.oldest.date) == 29.875 * 86_400)
}

/// The speeds in the menu are true: a day of data takes as many seconds as its name says.
@MainActor @Test func aDayTakesAsLongAsTheMenuSays() throws {
    try withFolder { folder in
        let store = try filled(.salt, in: folder)
        for speed in MenuContents.speeds {
            #expect(speed.name.contains(" \(Int(speed.seconds)) seconds a day"))
            let engine = Engine(stores: [store])
            engine.secondsPerDay = speed.seconds
            engine.seek(0.1)
            var phase = engine.advance(to: 0).phase
            let before = phase
            for i in 1...(20 * Int(speed.seconds)) { phase = engine.advance(to: Double(i) / 20).phase }
            #expect(abs((phase - before) * 29.875 - 1) < 1e-6, "\(speed.name)")
        }
    }
}

/// The city lights are most of the memory, so only a globe that shows them keeps them. They must come back as they were.
@MainActor @Test func onlyALitGlobeKeepsTheCityLights() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let painter = try Painter(earth: URL(filePath: "Resources/black-marble-2016.jpg"), widestGlobe: 1200, format: .bgra8Unorm)
    let store = try FieldStore(folder: folder), size = CGSize(width: 400, height: 400), layout = Layout(size: size, free: CGRect(origin: .zero, size: size))
    @MainActor func picture(_ style: Style) -> Data {
        painter.style = style
        return painter.snapshot(Engine.Moment(phase: 0, longitude: -90, saltOpacity: 0), store: store, layout: layout, size: size, scale: 1, labels: nil)!.dataProvider!.data! as Data
    }
    let lit = Style(theme: .night, globe: .lights), before = picture(lit)
    for plain in [Style(theme: .day, globe: .lights), Style(theme: .night, globe: .dark)] {
        let full = painter.device.currentAllocatedSize
        #expect(picture(plain) != before)
        #expect(!painter.hasLights)
        #expect(painter.device.currentAllocatedSize < full - 15_000_000, "\(full) to \(painter.device.currentAllocatedSize)")
        async let first = painter.prepareLights(), second = painter.prepareLights()
        #expect(await (first, second) == (true, true))
        #expect(picture(lit) == before)
    }
    _ = picture(Style(theme: .day))
    #expect(picture(lit) == before, "Without preparing them first")
}

/// Aurora is one ramp for every layer, so the same place on two layers' scales must be the same color on the globe.
@MainActor @Test func theGlobeUsesEachLayersOwnScale() throws {
    try withFolder { folder in
        let painter = try Painter(earth: URL(filePath: "Resources/black-marble-2016.jpg"), widestGlobe: 200, format: .bgra8Unorm)
        let size = CGSize(width: 400, height: 400), layout = Layout(size: size, free: CGRect(origin: .zero, size: size))
        for theme in [Theme.night, .day] {
            painter.style = Style(theme: theme, palette: .aurora, globe: .dark)
            for (i, place) in [Float(0.3), 0.6, 0.9].enumerated() {
                // Rain from satellites has the model's colors value for value, not place for place.
                let greens = try Species.allCases.filter(\.isModel).map { species in
                    let store = try FieldStore(species: species, folder: folder.appending(path: UUID().uuidString)), time = step.advanced(by: i)
                    let cells = [Float16](repeating: Float16(salt_scale_value(species.core, place)), count: Int(SALT_CELLS))
                    try store.save(cells.withUnsafeBytes { Data($0) }, for: time)
                    let moment = Engine.Moment(species: species, phase: 0, longitude: -150, saltOpacity: 1, pair: (time, time, 0))
                    let data = painter.snapshot(moment, store: store, layout: layout, size: size, scale: 1, labels: nil)!.dataProvider!.data! as Data
                    return Int(data[(Int(size.height - layout.center.y) * 400 + Int(layout.center.x)) * 4 + 1])
                }
                #expect(greens.max()! - greens.min()! <= 2, "\(theme) at \(place): \(greens)")
            }
        }
    }
}

/// A picture of a layer that is not here shows an empty globe and makes no folder.
@MainActor @Test func aSnapshotMakesNoFolder() throws {
    let place = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), missing = place.appending(path: "nothing/observed-rain"), out = place.appending(path: "out.png")
    try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: place) }
    for layer in ["observed-rain", "salt", "together"] {
        try snapshot([out.path(percentEncoded: false), "640x400@1", "0.5", missing.path(percentEncoded: false), "--layer", layer])
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.path(percentEncoded: false)) == ["out.png"], "\(layer)")
        try FileManager.default.removeItem(at: out)
    }
    let store = try FieldStore(species: .observedRain, folder: missing, isReadOnly: true)
    _ = (store.lastShown, store.bestWindow, store.withForecast(FieldWindow(newest: ModelStep(index: 0))))
    store.markShown()
    #expect(store.available.isEmpty && !FileManager.default.fileExists(atPath: missing.deletingLastPathComponent().path(percentEncoded: false)))
}

/// The folder of a run has fields that look like any others, so a picture of it would pass a forecast off as the analysis.
@MainActor @Test func aFolderOfARunIsNotALayer() throws {
    try withFolder { folder in
        let salt = try filled(.salt, in: folder), out = folder.appending(path: "out.png"), link = folder.appending(path: "link")
        try save(run, into: salt, after: step)
        let runs = salt.folder.appending(path: "forecast/\(run.name)")
        #expect(FileManager.default.fileExists(atPath: runs.path))
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: runs)
        for path in [runs.path, runs.path + "/", link.path] {
            for more in [[], ["--forecast"], ["--layer", "together"]] { #expect(throws: SetupError.self, "\(path) \(more)") { try snapshot([out.path, "600x400@1", "0.95", path] + more) } }
            #expect(throws: SetupError.self, "\(path)") { try snapshot([out.path, "0.95", "0", path], asIcon: true) }
        }
        #expect(!FileManager.default.fileExists(atPath: out.path))
        try snapshot([out.path, "600x400@1", "0.95", salt.folder.path, "--forecast"])
        #expect(FileManager.default.fileExists(atPath: out.path))
    }
}

/// A number that no picture can have ends as the command's usual error.
@MainActor @Test func aBadNumberIsRefused() throws {
    try withFolder { folder in
        let out = folder.appending(path: "out.png").path, place = folder.appending(path: "none").path
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for size in ["0x400@1", "1x1@1", "20x400@1", "600x110@1", "600x0@1", "600x400@0", "20000x400@1", "9000x400@2", "600x99999999999999999999@1", String(repeating: "9", count: 400) + "x400@1", "٦٠٠x400@1"] {
            #expect(throws: SetupError.self, "\(size)") { try snapshot([out, size, "0.5", place]) }
        }
        for phase in ["nan", "inf", "-inf", "-0.1", "1.01", "1e300"] {
            #expect(throws: SetupError.self, "\(phase)") { try snapshot([out, "600x400@1", phase, place]) }
            #expect(throws: SetupError.self, "\(phase)") { try snapshot([out, phase, "0", place], asIcon: true) }
        }
        for longitude in ["nan", "inf"] { #expect(throws: SetupError.self, "\(longitude)") { try snapshot([out, "0.5", longitude, place], asIcon: true) } }
        #expect(!FileManager.default.fileExists(atPath: out))
        for (size, phase) in [("200x200@1", "0"), ("200x400@2", "1"), ("600x400@1", "0.5")] { try snapshot([out, size, phase, place]) }
    }
}
