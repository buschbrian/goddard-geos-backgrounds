import Foundation
import SaltCore
import Testing
@testable import SeaSaltBackground

private let step = ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-15T13:30:00Z")!)!

private func reply(days: Double = step.serverDays, change: (inout [Float]) -> Void = { _ in }) -> Data {
    var values = (0..<Int(SALT_CELLS)).map { Float($0 % 1000) / 1000 }
    change(&values)
    var d = Data("Dataset {\n Float32 ssexttau[time = 1][lat = 721][lon = 1152];\n} x;\nData:\n".utf8)
    func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.bigEndian) { d.append(contentsOf: $0) } }
    put(UInt32(SALT_CELLS)); put(UInt32(SALT_CELLS))
    var raw = values.map { $0.bitPattern.bigEndian }
    raw.withUnsafeMutableBytes { d.append(contentsOf: $0) }
    put(UInt32(1)); put(UInt32(1)); put(days.bitPattern)
    return d
}

@Test func decodesValuesInPlace() throws {
    let field = try NASAFeed.decode(reply(), expecting: step)
    let halves = field.withUnsafeBytes { Array($0.bindMemory(to: Float16.self)) }
    #expect(halves.count == Int(SALT_CELLS))
    #expect(halves[0] == 0)
    #expect(abs(Float(halves[721]) - 0.721) < 0.0005)
}

@Test func rejectsBadFields() {
    #expect(throws: FeedError.self) { try NASAFeed.decode(reply { $0[5] = 1e15 }, expecting: step) }
    #expect(throws: FeedError.self) { try NASAFeed.decode(reply { $0[5] = .nan }, expecting: step) }
    #expect(throws: FeedError.self) { try NASAFeed.decode(reply(days: step.serverDays + 0.125), expecting: step) }
    #expect(throws: FeedError.self) { try NASAFeed.decode(reply().prefix(5000), expecting: step) }
    #expect(throws: FeedError.self) { try NASAFeed.decode(Data("<html>busy</html>".utf8), expecting: step) }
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
    #expect(salt_scale_position(0) == 0)
    #expect(abs(salt_scale_position(0.01) - 0.2) < 1e-6)
    #expect(salt_scale_position(0.25) == 1 && salt_scale_position(3) == 1)
    var zero = [Float](repeating: 9, count: 4)
    salt_color(0, &zero)
    #expect(zero[3] == 0)
}

@MainActor @Test func newDataWaitsForTheLoopToEnd() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try FieldStore(folder: folder)
    let blank = Data(count: FieldStore.fileSize)
    let old = FieldWindow(newest: step), new = FieldWindow(newest: step.advanced(by: 1))
    for s in old.steps { try store.save(blank, for: s) }
    let engine = Engine(store: store)
    #expect(engine.window == old)
    engine.offer(new)
    _ = engine.advance(to: 0)
    #expect(engine.window == old)
    engine.seek(0.9999)
    _ = engine.advance(to: 10)
    _ = engine.advance(to: 10.2)
    #expect(engine.window == old, "still missing a field")
    try store.save(blank, for: new.newest)
    engine.seek(0.9999)
    _ = engine.advance(to: 20)
    #expect(engine.advance(to: 20.2).phase < 0.01)
    #expect(engine.window == new)
    #expect(!store.available.contains(old.oldest), "fields older than 17 days are cleared")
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
