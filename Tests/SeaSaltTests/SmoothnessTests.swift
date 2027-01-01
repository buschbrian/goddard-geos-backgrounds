import Foundation
import SaltCore
import Testing
@testable import SeaSaltBackground

private let newest = ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-30T13:30:00Z")!)!
private let window = FieldWindow(newest: newest)

/// Engines over whole layers of zeros, which take no room on disk.
@MainActor func withEngine(_ layers: [Species], show: Show, _ body: @MainActor (Engine) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let stores = try layers.map { species in
        let place = folder.appending(path: species.folderName)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        for step in window.steps {
            let file = place.appending(path: step.fileName)
            FileManager.default.createFile(atPath: file.path, contents: nil)
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: UInt64(FieldStore.fileSize))
            try handle.close()
        }
        return try FieldStore(species: species, folder: place)
    }
    try await body(Engine(stores: stores, show: show))
}

/// Working it out between two frames takes longer than a frame lasts, so the globe would stop for a moment.
@MainActor @Test func theFadeWaitsForMovementInsteadOfTheFrame() async throws {
    try await withEngine([.salt], show: .salt) { engine in
        #expect(engine.advance(to: 0).path?.across != nil, "a still has only one frame")
        engine.jump(to: 0.5)
        let first = engine.advance(to: 0.01)
        #expect(first.path == nil && first.saltOpacity == 0)
        #expect(first.label != nil && !first.isWaiting)
        await engine[.salt].motions.prepared()
        let next = engine.advance(to: 0.02), a = window.bracket(at: next.phase).a
        #expect(next.pair?.a == a && next.path?.before != nil && next.path?.across != nil && next.path?.after != nil)
        #expect(next.saltOpacity > 0)

        // A busy Mac does not keep the globe empty for long, and each jump has a wait of its own.
        engine.jump(to: 0.35)
        for i in 1...12 { #expect(engine.advance(to: 0.02 + Double(i) / 60).path == nil) }
        engine.jump(to: 0.2)
        let frames = (1...100).first { engine.advance(to: 0.22 + Double($0) / 60).path != nil }
        #expect(frames.map { (10...20).contains($0) } == true, "\(String(describing: frames)) frames")

        // While paused there is one picture, so it has to be whole.
        engine.paused = true
        engine.jump(to: 0.8)
        #expect(engine.advance(to: 9).path?.across != nil)
    }
}

/// At 24 seconds a turn the date passes several fields while the old layer fades out.
@MainActor @Test func theNextLayerIsReadyWhenTheOldOneIsGone() async throws {
    try await withEngine([.salt, .dust], show: .salt) { engine in
        engine.secondsPerDay = 2
        engine.seek(0.3)
        _ = engine.advance(to: 0)
        engine.show = .dust
        var moment = engine.advance(to: 0), time = 0.0
        while moment.species == .salt, time < 5 {
            await engine[.dust].motions.prepared()
            time += 1.0 / 120
            moment = engine.advance(to: time)
        }
        #expect(moment.species == .dust && moment.pair != nil && moment.path?.across != nil, "after \(time) s")
        #expect(engine[.salt].motions[window.pair(window.bracket(at: moment.phase).a)] == nil)
    }
}

/// Dashes would stand where the numbers go until they are worked out.
@MainActor @Test func theNumbersAreReadyBeforeTheLayer() async throws {
    try await withEngine([.salt, .dust], show: .salt) { engine in
        engine.seek(0.3)
        _ = engine.advance(to: 0)
        engine.show = .dust
        // Counted in turns on the main thread, not in seconds, because other tests may hold it for long.
        for _ in 0..<2000 where engine[.dust].statistics.values.count < FieldWindow.count { try await Task.sleep(for: .milliseconds(5)) }
        #expect(engine.species == .salt && engine[.dust].statistics.values.count == FieldWindow.count)
    }
}

@MainActor @Test func aLayerThatLeftKeepsNoMovement() async throws {
    try await withEngine([.salt], show: .salt) { engine in
        let motions = engine[.salt].motions, pair = window.pair(newest.advanced(by: -20))
        motions.prepare([pair])
        let late = Task { await motions.prepared() }
        await Task.yield()
        motions.clear()
        await late.value
        #expect(motions[pair] == nil && !motions.isPreparing)
        motions.prepare([pair])
        await motions.prepared()
        #expect(motions[pair] != nil)
    }
}

/// File names are read without DateFormatter, for speed. Both must agree on what is a field.
@MainActor @Test func onlyRealTimesAreFields() {
    let names = ["20261215_1330", "20280229_0130", "20260229_0130", "20260230_0130", "20261301_0130", "20261215_2430", "20261215_1300",
                 "20261215_133", " 0261215_1330", "20261215 1330", "20261215_13 0", "2026-12-15_13", "20261215_1330x", ""]
    for name in names {
        let date = ModelStep.fileFormat.date(from: name), known = date.flatMap { ModelStep(date: $0) }.flatMap { $0.fileName == name + ".f16" ? $0 : nil }
        #expect(FieldStore.step(for: URL(filePath: "/x/\(name).f16")) == known, "\(name)")
    }
    #expect(FieldStore.step(for: URL(filePath: "/x/20261215_1330.f16"))?.fileName == "20261215_1330.f16")
    #expect(FieldStore.step(for: URL(filePath: "/x/20261215_1330.f32")) == nil)
}

@Test func aFastScreenGetsEveryFrame() {
    func rate(_ screen: Int, slow: Bool = false, saving: Bool = false, lowPower: Bool = false) -> Float {
        Wallpaper.framesPerSecond(screen: screen, slow: slow, saving: saving, lowPower: lowPower)
    }
    #expect([60, 120, 144].map { rate($0) } == [60, 120, 144])
    #expect([60, 120, 144].map { rate($0, saving: true) } == [60, 60, 60])
    #expect(rate(144, slow: true) == 30 && rate(144, lowPower: true) == 30 && rate(144, slow: true, lowPower: true) == 15)
}

/// The estimate is made a few rows at a time. These values are from the version that swept whole grids, near both poles and across the date line.
@Test func motionIsAsItWasBeforeItWasStreamed() {
    func field(_ t: Double) -> [Float16] {
        var cells = [Float16](repeating: 0, count: Int(SALT_CELLS))
        for y in 0..<Int(SALT_ROWS) {
            for x in 0..<Int(SALT_COLUMNS) {
                let a = Double(x) * 2 * .pi / 1152, b = Double(y)
                let broad = 0.06 * (1 + sin(9 * a + 0.021 * b - t)) * (1 + cos(14 * a - 0.043 * b + t))
                cells[y * Int(SALT_COLUMNS) + x] = Float16(broad + 0.03 * (1 + sin(31 * a + 0.11 * b - 2 * t)))
            }
        }
        return cells
    }
    func motion(_ a: [Float16], _ b: [Float16]) -> [Float16] {
        var out = [Float16](repeating: 0, count: Int(SALT_MOTION_VALUES))
        a.withUnsafeBytes { a in b.withUnsafeBytes { b in out.withUnsafeMutableBytes { out in
            salt_motion(Species.salt.core, a.bindMemory(to: UInt16.self).baseAddress, b.bindMemory(to: UInt16.self).baseAddress, out.bindMemory(to: UInt16.self).baseAddress)
        } } }
        return out
    }
    let a = field(0), b = field(0.3), moved = motion(a, b)
    for (x, y, east, north) in [
        (0, 9, 0.0797, 0.1989), (575, 9, 0.0795, 0.1993), (288, 10, 0.1624, 0.4353), (0, 40, -0.5283, 5.9492), (575, 40, -0.5210, 5.9336), (288, 120, -0.3330, 5.9844),
        (1, 180, -0.5112, 5.9023), (574, 250, -0.4465, 5.9570), (288, 330, 0.3110, 5.1836), (0, 350, 0.0141, 0.6396), (288, 351, 0.1510, 0.1490), (575, 351, 0.0187, 0.3044),
    ] as [(Int, Int, Double, Double)] {
        let at = 2 * (y * Int(SALT_MOTION_COLUMNS) + x)
        #expect(abs(Double(moved[at]) - east) < 0.01 && abs(Double(moved[at + 1]) - north) < 0.01, "\(x), \(y): \(moved[at]), \(moved[at + 1])")
    }
    // Upside down, the same movement goes the other way, to every row.
    func flipped(_ cells: [Float16]) -> [Float16] { (0..<Int(SALT_ROWS)).reversed().flatMap { cells[$0 * Int(SALT_COLUMNS)..<($0 + 1) * Int(SALT_COLUMNS)] } }
    let other = motion(flipped(a), flipped(b)), columns = Int(SALT_MOTION_COLUMNS), rows = Int(SALT_MOTION_ROWS)
    var worst = 0.0
    for y in 0..<rows { for x in 0..<columns {
        let here = 2 * (y * columns + x), there = 2 * ((rows - 1 - y) * columns + x)
        worst = max(worst, abs(Double(moved[here]) - Double(other[there])), abs(Double(moved[here + 1]) + Double(other[there + 1])))
    } }
    #expect(worst < 0.03, "\(worst)")
}
