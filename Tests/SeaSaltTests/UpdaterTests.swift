import Foundation
import os
import SaltCore
import Testing
@testable import SeaSaltBackground

private let base = ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-15T13:30:00Z")!)!
private func own(_ species: Species, _ later: Int = 0) -> ModelStep { ModelStep(index: base.index + later, offset: species.timeOffset) }

/// Stands in for NASA's server: catalogs up to `newest`, a flat field for each time, and any fault a test asks for.
@MainActor private final class FakeNASA {
    /// Fields after `base`.
    var newest = 0
    var count = 4000
    var runs: [ForecastRun] = []
    /// Every field asked for, as fields after `base`.
    var asked: [Int] = []
    var pages = 0
    /// Called for each field, before it is sent. Throw to fail, or return other data.
    var fault: (Int, String) async throws -> Data? = { _, _ in nil }
    var catalogFault: () async throws -> Data? = { nil }
    /// Variables the analysis series lacks. The combined series has them, from `combinedFirst` on.
    var lacks: Set<String> = []
    let combinedFirst = -500

    private static let picture = FakeGIBS.flat(FakeGIBS.light)

    static func page(first: ModelStep, count: Int, lacks: Set<String> = [], isHourly: Bool = false) -> Data {
        let names = Set(Species.allCases.flatMap { $0.variable.split(separator: ",").map(String.init) }).subtracting(lacks)
        let name = first.offset == 0 ? ModelStep.catalogHourFormat : ModelStep.catalogFormat
        return Data("Attributes {\n    time {\n String grads_size \"\(isHourly ? count * 3 : count)\";\n String grads_min \"\(name.string(from: first.date - (isHourly ? 3600 : 0)).lowercased())\";\n String grads_step \"\(isHourly ? 60 : 180)mn\";\n    }\n\(names.map { "    \($0) {\n    }\n" }.joined())}".utf8)
    }

    static func field(_ names: [String], at step: ModelStep, value: Float = 0.1) -> Data {
        // NASA sends the parts of a sum in an order of its own, and here each has its own values.
        let names = names.sorted()
        var d = Data("Dataset {\n\(names.map { " Float32 \($0)[time = 1][lat = 721][lon = 1152];\n" }.joined())} x;\nData:\n".utf8)
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.bigEndian) { d.append(contentsOf: $0) } }
        for name in names {
            let values = [UInt32](repeating: (name == "bcexttau" ? value / 2 : value).bitPattern.bigEndian, count: Int(SALT_CELLS))
            put(UInt32(SALT_CELLS)); put(UInt32(SALT_CELLS))
            values.withUnsafeBytes { d.append(contentsOf: $0) }
            put(UInt32(1)); put(UInt32(1)); put(step.serverDays.bitPattern)
            for axis in NASAGrid.axes { put(UInt32(axis.count)); put(UInt32(axis.count)); axis.forEach { put($0.bitPattern) } }
        }
        return d
    }

    var feed: NASAFeed {
        var feed = NASAFeed()
        feed.pictureSize = FakeGIBS.size
        feed.get = { address, _ in try await self.answer(address) }
        return feed
    }

    /// Every request that got past the pace, and how many were under way at once.
    private(set) var sent: [String] = [], most = 0
    private var busy = 0
    /// The app's own way to a server, with this in place of the network.
    func feed(through pace: HostPace, status: @escaping @MainActor (String) -> ServerReply? = { _ in nil }) -> NASAFeed {
        var feed = feed
        feed.get = { address, _ in try await NASAFeed.paced(address, pace) { try await self.reply($0, status) } }
        feed.arrived = { await pace.arrived($0) }
        return feed
    }
    private func reply(_ address: String, _ status: @MainActor (String) -> ServerReply?) async throws -> ServerReply {
        sent.append(address)
        busy += 1
        most = max(most, busy)
        defer { busy -= 1 }
        try await Task.sleep(for: .milliseconds(2))
        if let other = status(address) { return other }
        return ServerReply(data: try await answer(address), status: 200)
    }

    private func answer(_ encoded: String) async throws -> Data {
        let address = encoded.removingPercentEncoding!
        if address == PictureFeed.times {
            let last = PictureFeed.halfHours(of: base.advanced(by: newest)).upperBound - 1
            return FakeGIBS.times([last - count * 6...last])
        }
        if address.contains("gibs.") { return Self.picture }
        let offset = address.contains("inst3") ? 0 : ModelStep.seconds / 2
        let isHourly = address.contains("tavg1"), asks = address.firstMatch(of: #/\[(\d+):\d+\]/#).flatMap { Int($0.1) }
        // Each step is the second of its three hours.
        if let asks, isHourly { #expect(asks % 3 == 1) }
        let t = asks.map { isHourly ? $0 / 3 : $0 }
        if t == nil {
            pages += 1
            if let page = try await catalogFault() { return page }
        }
        var first = ModelStep(index: base.index + newest - count + 1, offset: offset), count = count
        if let name = address.firstMatch(of: #/fcast/.*\.(\d{8}_\d\d)\./#)?.1 {
            guard let run = ForecastRun(name: String(name)), runs.contains(run) else { return Data("Error {\n    code = 0;\n};".utf8) }
            (first, count) = (run.first, 81)
        }
        let isCombined = address.contains("/seamless/")
        if isCombined { (first, count) = (ModelStep(index: base.index + combinedFirst, offset: offset), newest - combinedFirst + 41) }
        guard let t else { return Self.page(first: first, count: count, lacks: isCombined || address.contains("/fcast/") ? [] : lacks, isHourly: isHourly) }
        let step = first.advanced(by: t), k = step.index - base.index
        asked.append(k)
        #expect((0..<count).contains(t))
        let names = address.matches(of: #/[?,](\w+)\[/#).map { String($0.1) }
        if let other = try await fault(k, address) { return other }
        return address.contains("[360:360]") ? Self.strip(names[0], at: step) : Self.field(names, at: step)
    }

    /// One row, as the server sends it.
    static func strip(_ name: String, at step: ModelStep, value: Float = 0.1, latitude: Double = 0, late: Double = 0) -> Data {
        var d = Data("Dataset {\n Float32 \(name)[time = 1][lat = 1][lon = 1152];\n} x;\nData:\n".utf8)
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.bigEndian) { d.append(contentsOf: $0) } }
        put(UInt32(1152)); put(UInt32(1152))
        for _ in 0..<1152 { put(value.bitPattern) }
        put(UInt32(1)); put(UInt32(1)); put((step.serverDays + late).bitPattern)
        put(UInt32(1)); put(UInt32(1)); put(latitude.bitPattern)
        put(UInt32(1152)); put(UInt32(1152)); NASAGrid.axes[1].forEach { put($0.bitPattern) }
        return d
    }

    /// A field with a hole, which the app refuses every time.
    static func holed(_ k: Int) -> Data { field(["ssexttau"], at: base.advanced(by: k), value: 1e15) }
}

@MainActor private func inFolder(_ body: @MainActor (URL) async throws -> Void) async rethrows {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try await body(folder)
}

/// Stored fields, given as fields after `base`.
@MainActor private func stored(_ species: Species, in folder: URL, _ fields: [Int]) throws -> FieldStore {
    let store = try FieldStore(species: species, folder: folder.appending(path: species.folderName))
    guard let k = fields.first else { return store }
    try store.save([Float16](repeating: 0.1, count: Int(SALT_CELLS)).withUnsafeBytes { Data($0) }, for: own(species, k))
    for other in fields.dropFirst() {
        try FileManager.default.copyItem(at: store.folder.appending(path: own(species, k).fileName), to: store.folder.appending(path: own(species, other).fileName))
    }
    return try FieldStore(species: species, folder: store.folder)
}

/// The app was quit partway. The next start asks only for what is not here, and then for nothing.
@MainActor @Test func aRestartAsksOnlyForWhatIsMissing() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), whole = Array(-239...0)
        let store = try stored(.salt, in: folder, whole.filter { $0 % 4 != 0 })
        let engine = Engine(stores: [store]), updater = Updater(engine: engine, feed: nasa.feed)
        #expect(await updater.update())
        #expect(nasa.asked.sorted() == whole.filter { $0 % 4 == 0 })
        #expect(await updater.update() && nasa.asked.count == 60)
        nasa.newest = 2
        let again = Updater(engine: Engine(stores: [try FieldStore(folder: store.folder)]), feed: nasa.feed)
        #expect(await again.update() && nasa.asked.suffix(2).sorted() == [1, 2] && nasa.asked.count == 62)
    }
}

/// Left at 60 of 240 fields and opened days later. The loop moves to the days being loaded, and the count goes on.
@MainActor @Test func aPartLoadedLayerMovesToTheDaysBeingLoaded() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), store = try stored(.salt, in: folder, Array(-239 ... -76) + [0])
        nasa.newest = 100
        let engine = Engine(stores: [store]), updater = Updater(engine: engine, feed: nasa.feed)
        #expect(engine.window?.newest == base)
        var words = Set<String>()
        updater.onChange = { engine.status.map { _ = words.insert($0) } }
        #expect(await updater.update())
        #expect(words.count > 40 && words.contains("Loading sea salt, 100 of 240 fields"))
        #expect(engine.window?.newest == base.advanced(by: 100) && engine.status == nil)
    }
}

/// A field NASA cannot give must not cost 3 MB every 15 minutes, nor count as a fault for good.
@MainActor @Test func aFieldAlwaysRefusedIsLeftAlone() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), engine = Engine(stores: [try stored(.salt, in: folder, Array(-239 ... -1))])
        nasa.fault = { k, _ in k == 0 ? FakeNASA.holed(0) : nil }
        let updater = Updater(engine: engine, feed: nasa.feed)
        var last = false
        for _ in 0..<10 { last = await updater.update() }
        #expect(last && nasa.asked.count == 3, "asked \(nasa.asked.count) times")
    }
}

/// More bad fields than are asked for at once, all before the good ones.
@MainActor @Test func badFieldsDoNotBlockTheRest() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), store = try stored(.salt, in: folder, [])
        nasa.fault = { k, _ in k < -224 ? FakeNASA.holed(k) : nil }
        let engine = Engine(stores: [store]), updater = Updater(engine: engine, feed: nasa.feed)
        var tries = 0
        while tries < 8, await updater.update() == false { tries += 1 }
        #expect(store.available.count == 225 && tries < 8)
        #expect(engine.status == nil, "and it does not say Loading for 30 days")
        #expect(nasa.asked.count <= 225 + 15 * 3)
    }
}

/// NASA's own gap of a day must not hold back everything after it.
@MainActor @Test func aGapAtNASADoesNotFreezeTheDays() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), engine = Engine(stores: [try stored(.salt, in: folder, Array(-239...0))])
        nasa.newest = 20
        nasa.fault = { k, _ in (3..<12).contains(k) ? FakeNASA.holed(k) : nil }
        let updater = Updater(engine: engine, feed: nasa.feed)
        for _ in 0..<6 { _ = await updater.update() }
        #expect(engine.track.pending?.newest == base.advanced(by: 20))
    }
}

/// After an upgrade NASA starts a series anew, as on February 27, 2026. Then it has fewer than 30 days.
@MainActor @Test func aShortSeriesLoadsWhatThereIs() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), store = try stored(.salt, in: folder, [])
        nasa.count = 50
        let engine = Engine(stores: [store]), updater = Updater(engine: engine, feed: nasa.feed)
        #expect(await updater.update())
        #expect(store.available.count == 50 && engine.status == nil)
        #expect(engine.window?.newest == base)
    }
}

/// A catalog that steps back, as when NASA reloads it, must not bring back older days.
@MainActor @Test func aCatalogThatStepsBackChangesNothing() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), engine = Engine(stores: [try stored(.salt, in: folder, Array(-244...0))])
        nasa.newest = -3
        #expect(await Updater(engine: engine, feed: nasa.feed).update())
        #expect(engine.window?.newest == base && engine.track.pending == nil && nasa.asked.isEmpty)
    }
}

/// Nothing can be saved: stop at once instead of downloading fields to throw away.
@MainActor @Test func aFailedSaveStopsTheDownload() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), store = try stored(.salt, in: folder, [0])
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.folder.path) }
        let engine = Engine(stores: [store])
        #expect(await Updater(engine: engine, feed: nasa.feed).update() == false)
        #expect(nasa.asked.count <= NASAFeed.atOnce, "asked for \(nasa.asked.count)")
        #expect(engine.status?.contains("could not be saved") == true)
    }
}

/// The forecast is found from the data's own dates, so a Mac with the wrong date still gets it.
@MainActor @Test func aWrongClockStillFindsTheForecast() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), store = try stored(.salt, in: folder, Array(-239...0)), run = ForecastRun(dayOf: base)
        nasa.runs = [run]
        let engine = Engine(stores: [store], includesForecast: true)
        #expect(await Updater(engine: engine, feed: nasa.feed).update())
        #expect(engine.nextRun == run && nasa.asked.sorted() == Array(1...40))
    }
}

/// A sign-in page, an error page and a cut reply change nothing here, and the next good reply mends it.
@MainActor @Test func aBadReplyChangesNothing() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), store = try stored(.salt, in: folder, Array(-239 ... -8)), engine = Engine(stores: [store])
        let updater = Updater(engine: engine, feed: nasa.feed)
        nasa.catalogFault = { Data("<html>Please sign in to this network</html>".utf8) }
        #expect(await updater.update() == false && nasa.asked.isEmpty)
        #expect(engine.status?.contains("no usable data") == true)
        nasa.catalogFault = { nil }
        // Hours of errors and cut replies while the catalog still answers.
        for i in 0..<12 {
            nasa.fault = { k, _ in
                if i % 3 == 0 { throw FeedError.badReply("500") }
                return i % 3 == 1 ? Data("Error {\n    code = 0;\n};".utf8) : FakeNASA.field(["ssexttau"], at: base.advanced(by: k)).prefix(100_000)
            }
            #expect(await updater.update() == false)
        }
        #expect(store.available.count == 232)
        nasa.fault = { _, _ in nil }
        #expect(await updater.update() && store.available.count == 240, "all are asked for again as soon as the server is well")
    }
}

/// The network comes back while a try is still failing. The next try follows at once, not after the long wait.
@MainActor @Test func aCheckAskedForDuringATryIsNotLost() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), engine = Engine(stores: [try stored(.salt, in: folder, Array(-239...0))])
        let updater = Updater(engine: engine, feed: nasa.feed)
        var waits: [Double] = [], done = false
        updater.rest = { seconds in
            waits.append(seconds)
            if waits.count == 6 { done = true }
            if done { _ = try? await Task.sleep(for: .seconds(3600)) }
        }
        nasa.catalogFault = {
            if nasa.pages == 5 { updater.checkSoon() }
            if nasa.pages <= 6 { throw URLError(.notConnectedToInternet) }
            return nil
        }
        updater.start()
        while !done { await Task.yield() }
        #expect(waits.prefix(5) == [60, 120, 240, 480, 60], "\(waits)")
    }
}

private func time(_ text: String) -> Date { ISO8601DateFormatter().date(from: "2026-12-" + text + ":00Z")! }

/// NASA's file times from December 21 to 31, 2026: when two fields of one set appeared.
@Test func checksWhenNASAUsuallyHasNewFields() {
    func newest(_ text: String, _ offset: Int = 5400) -> ModelStep { ModelStep(date: time(text), offset: offset)! }
    // From either field of a set the next set is due at one time, whether averages or instants.
    for (have, seen) in [("29T01:30", "29T14:30"), ("29T07:30", "29T21:23"), ("29T13:30", "30T02:43"), ("29T19:30", "30T10:46")] {
        let due = Updater.due(after: newest(have))
        #expect((0...4500).contains(due.timeIntervalSince(time(seen))), "\(have): due \(due)")
    }
    #expect(Updater.due(after: newest("29T04:30")) == Updater.due(after: newest("29T01:30")), "one field of a set is here, the other is due with it")
    #expect(Updater.due(after: newest("29T03:00", 0)) == Updater.due(after: newest("29T01:30")))
    #expect(Updater.due(after: newest("29T21:00", 0)) == Updater.due(after: newest("29T19:30")))

    let have = newest("29T01:30"), due = Updater.due(after: have)
    func wait(_ hours: Double) -> Double { Updater.wait(after: have, now: due.addingTimeInterval(hours * 3600)) }
    #expect(wait(-1) == 3600 && wait(0.1) == 900 && wait(5) == 3600)
    #expect(wait(-0.001) == 60 && wait(-24 * 400) == 10_800 && wait(24 * 400) == 3600, "a wrong clock changes little")
}

/// Less than 1 GB would be left: nothing is downloaded, and it says why.
@MainActor @Test func aNearlyFullDiskStopsTheDownloadFirst() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), engine = Engine(stores: [try stored(.salt, in: folder, [])])
        let updater = Updater(engine: engine, feed: nasa.feed)
        updater.room = { _ in 1_100_000_000 }
        #expect(await updater.update() == false && nasa.asked.isEmpty)
        #expect(engine.status?.contains("disk is nearly full") == true)
        updater.room = { _ in 1_500_000_000 }
        #expect(await updater.update() && nasa.asked.count == 240 && engine.status == nil)
    }
}

/// Files cut off when the app is stopped while saving. One from just now may still be in use.
@MainActor @Test func leftoverPartsOfFilesAreCleared() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    _ = try FieldStore(folder: folder)
    for (name, age) in [("20261215_1330.f16.sb-ad16a09f-V2XuRo", 7200.0), ("20261215_1330.f16.sb-ad16a09f-LgofrY", 10), ("notes.txt", 7200)] {
        let path = folder.appending(path: name).path
        FileManager.default.createFile(atPath: path, contents: Data(count: 10))
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-age)], ofItemAtPath: path)
    }
    _ = try FieldStore(folder: folder)
    #expect(try Set(FileManager.default.contentsOfDirectory(atPath: folder.path)) == ["20261215_1330.f16.sb-ad16a09f-LgofrY", "notes.txt"])
}

/// Layers already here stay current behind the one on screen, and one begun is finished last. One not looked at for 30 days is left alone.
@MainActor @Test func otherLayersStayCurrentAfterTheOneOnScreen() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), whole = Array(-239...0)
        let salt = try stored(.salt, in: folder, whole), dust = try stored(.dust, in: folder, whole)
        let rain = try stored(.rain, in: folder, [-3, -2, 0]), vapor = try stored(.vapor, in: folder, whole)
        vapor.markShown()
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-31 * 86_400)], ofItemAtPath: vapor.folder.appending(path: "last-shown").path)
        let engine = Engine(stores: [salt, dust, rain, vapor]), updater = Updater(engine: engine, feed: nasa.feed)
        nasa.newest = 2
        var names: [String] = []
        nasa.fault = { _, address in names.append(address.contains("ssexttau") ? "salt" : address.contains("duexttau") ? "dust" : "other"); return nil }

        updater.keepsOtherLayers = false
        #expect(await updater.update() && names == ["salt", "salt"])
        updater.keepsOtherLayers = true
        #expect(await updater.update() && names.prefix(4) == ["salt", "salt", "dust", "dust"])
        #expect(names.dropFirst(4).allSatisfy { $0 == "other" } && rain.available.count == 240, "chosen once, it goes on loading")
        #expect(vapor.available.count == 240 && engine[.vapor].window?.newest.index == base.index)
        #expect(engine[.dust].window?.newest == base.advanced(by: 2) && dust.available.count == 240, "older days go at once")
        #expect(engine[.salt].window?.newest == base && engine[.salt].pending != nil, "the one on screen waits for the loop")

        // With trouble on the layer on screen, the others wait.
        nasa.newest = 4
        nasa.fault = { _, address in names.append(address.contains("ssexttau") ? "salt" : "other"); throw URLError(.timedOut) }
        #expect(await updater.update() == false && names.suffix(2) == ["salt", "salt"])
    }
}

/// Choosing a layer stops a quiet update of another one at once.
@MainActor @Test func aChoiceComesBeforeTheOtherLayers() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), whole = Array(-239...0)
        let engine = Engine(stores: [try stored(.salt, in: folder, whole), try stored(.dust, in: folder, whole), try stored(.rain, in: folder, [])])
        let updater = Updater(engine: engine, feed: nasa.feed)
        nasa.newest = 100
        var dust = 0, rainAfter = -1, done = false
        nasa.fault = { _, address in
            if address.contains("duexttau") {
                dust += 1
                if dust == 10 { engine.show = .rain; updater.checkNow() }
            }
            if address.contains("prectot"), rainAfter < 0 { rainAfter = dust }
            return nil
        }
        updater.rest = { _ in done = true; _ = try? await Task.sleep(for: .seconds(3600)) }
        updater.start()
        while !done { await Task.yield() }
        #expect((10...16).contains(rainAfter), "rain started after \(rainAfter) fields of dust")
        #expect(engine[.rain].store.available.count == 240)
    }
}

/// Taking turns loads the one on screen first, and one that fails does not hold up the rest.
@MainActor @Test func takingTurnsLoadsEveryLayer() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), whole = Array(-239...0)
        let stores = try Species.allCases.map { try stored($0, in: folder, $0 == .salt ? whole : Array(whole.dropFirst(6))) }
        let engine = Engine(stores: stores, show: .turns), updater = Updater(engine: engine, feed: nasa.feed)
        nasa.newest = 1
        var order: [String] = []
        nasa.fault = { _, address in
            let name = String(address.firstMatch(of: #/\?(\w+)/#)!.1)
            if order.last != name { order.append(name) }
            if name == "ocexttau" { throw FeedError.badReply("500") }
            return nil
        }
        #expect(await updater.update() == false)
        #expect(order == ["ssexttau", "duexttau", "tqv", "ocexttau", "suexttau", "totexttau", "prectot", "cldtot", "to3", "cocl"])
        #expect(Species.allCases.filter { engine[$0].store.missing(in: FieldWindow(newest: own($0, 1))).isEmpty }.count == 10)
        #expect(engine[.carbon].problem != nil && engine[.dust].problem == nil)
    }
}

/// What the menu can say about each layer.
@MainActor @Test func saysHowFreshEachLayerIs() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), salt = try stored(.salt, in: folder, Array(-239...0))
        let engine = Engine(stores: [salt, try stored(.dust, in: folder, [-1, 0]), try stored(.rain, in: folder, []), try stored(.carbon, in: folder, Array(-239...0))])
        let updater = Updater(engine: engine, feed: nasa.feed)
        var clock = base.date.addingTimeInterval(8 * 3600)
        updater.now = { clock }
        #expect(updater.freshness(of: .salt).state == "Not checked yet")
        #expect(updater.freshness(of: .dust).state == "Partly downloaded" && updater.freshness(of: .rain).state == "Not downloaded")
        var during: [String] = []
        updater.onChange = { during.append(updater.freshness(of: .salt).state) }
        nasa.newest = 1
        #expect(await updater.update())
        #expect(during.first == "Loading, 239 of 240 fields")
        var fresh = updater.freshness(of: .salt)
        #expect(fresh == Freshness(newest: base.advanced(by: 1), here: 240, checked: clock, next: nil, state: "Up to date"))
        #expect(updater.freshness(of: .carbon).state == "Up to date" && updater.freshness(of: .carbon).newest == base.advanced(by: 1))
        updater.keepsOtherLayers = false
        #expect(updater.freshness(of: .carbon).state == "Not updated since it was last shown")

        clock += 86_400
        #expect(updater.freshness(of: .salt).state == "NASA's next fields are late")
        nasa.catalogFault = { throw URLError(.serverCertificateHasBadDate) }
        _ = await updater.update()
        fresh = updater.freshness(of: .salt)
        #expect(fresh.state.contains("clock") && fresh.checked == clock - 86_400, "the last answer, not the last try")

        nasa.catalogFault = { nil }
        var naps = 0
        updater.rest = { _ in naps += 1; _ = try? await Task.sleep(for: .seconds(3600)) }
        updater.start()
        while naps == 0 { await Task.yield() }
        #expect(updater.freshness(of: .salt).next == clock + 3600 && updater.freshness(of: .rain).next == nil)
    }
}

@Test func aSlowLineHasTimeForEveryField() {
    // Every carbon field asked for at once, of 10 MB each, at 1 megabit a second.
    #expect(NASAFeed.session.configuration.timeoutIntervalForResource * 1_000_000 / 8 > Double(NASAFeed.atOnce) * 10_000_000)
}

/// Salt and dust together, both empty: a field missing from one hides both, so the same times come first for each.
@MainActor @Test func twoLayersLoadSideBySide() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), stores = [try stored(.salt, in: folder, []), try stored(.dust, in: folder, [])]
        let engine = Engine(stores: stores, show: .together), updater = Updater(engine: engine, feed: nasa.feed)
        var apart = 0
        updater.onChange = { apart = max(apart, abs(stores[0].available.count - stores[1].available.count)) }
        #expect(await updater.update() && stores.allSatisfy { $0.available.count == 240 })
        #expect(apart <= NASAFeed.atOnce, "one layer was \(apart) fields ahead")

        // One layer's trouble is its own.
        nasa.newest = 2
        nasa.fault = { _, address in if address.contains("duexttau") { throw URLError(.timedOut) }; return nil }
        #expect(await updater.update() == false)
        #expect(engine[.salt].problem == nil && engine[.dust].problem != nil && stores[0].available.contains(base.advanced(by: 2)))
    }
}

/// The reply about a forecast lands just after another layer was chosen, whose forecast it says nothing about.
@MainActor @Test func wordsAboutAForecastStayWithTheirLayer() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), whole = Array(-239...0)
        let engine = Engine(stores: [try stored(.salt, in: folder, whole), try stored(.vapor, in: folder, whole)], includesForecast: true)
        let updater = Updater(engine: engine, feed: nasa.feed)
        nasa.catalogFault = { if nasa.pages == 5 { engine.show = .vapor }; return nil }
        _ = await updater.update()
        #expect(nasa.pages >= 5 && engine.forecastStatus == nil)
    }
}

/// A series that begins anew far from the days here makes them all count as not coming. They stay until half of the new ones are here.
@MainActor @Test func aNewSeriesDoesNotTakeTheMonthThatPlays() async throws {
    let whole = Array(-239...0), month = FieldWindow(newest: base)
    for arrives in [false, true] {
        try await inFolder { folder in
            let nasa = FakeNASA(), store = try stored(.salt, in: folder, whole), engine = Engine(stores: [store]), updater = Updater(engine: engine, feed: nasa.feed)
            (nasa.newest, nasa.count) = (300, 1)
            nasa.fault = { _, _ in if !arrives { throw URLError(.timedOut) }; return nil }
            #expect(await updater.update() == arrives)
            #expect(engine.track.pending == nil)
            // The loop restarts.
            engine.track.takePending()
            #expect(store.missing(in: month).isEmpty && engine.window == month)
            #expect(try FieldStore(folder: store.folder).bestWindow == month)
            nasa.fault = { _, _ in nil }
            (nasa.newest, nasa.count) = (430, 131)
            #expect(await updater.update())
            engine.track.takePending()
            #expect(engine.window?.newest == base.advanced(by: 430) && store.available.count == 131)
        }
    }
    // Nor the part of a month.
    try await inFolder { folder in
        let nasa = FakeNASA(), store = try stored(.salt, in: folder, Array(-199...0)), engine = Engine(stores: [store])
        (nasa.newest, nasa.count) = (300, 1)
        nasa.fault = { _, _ in throw URLError(.timedOut) }
        #expect(await Updater(engine: engine, feed: nasa.feed).update() == false)
        #expect(store.available.count == 200 && engine.window == month)
    }
    // Beside another layer: one that has only the new series, and one that has the one new field too.
    for dustHas in [[], whole] {
        try await inFolder { folder in
            let nasa = FakeNASA(), salt = try stored(.salt, in: folder, whole), dust = try stored(.dust, in: folder, dustHas)
            let engine = Engine(stores: [salt, dust], show: .together), updater = Updater(engine: engine, feed: nasa.feed)
            (nasa.newest, nasa.count) = (300, 1)
            nasa.fault = { _, address in if dustHas.isEmpty, address.contains("ssexttau") { throw URLError(.timedOut) }; return nil }
            for _ in 0..<2 { _ = await updater.update() }
            if !dustHas.isEmpty {
                engine.jumpToStart()
                engine.show = .salt
                engine.show = .together
            }
            for i in 0..<900 { _ = engine.advance(to: Double(i) / 5) }
            #expect(salt.missing(in: month).isEmpty && dust.available.count == dustHas.count + 1)
            if !dustHas.isEmpty { #expect(engine.window == month && dust.missing(in: month).isEmpty) }
        }
    }
}

/// A forecast on screen that could not be replaced says so, and another layer's good one does not hide that.
@MainActor @Test func aFailedForecastIsToldOfWhileAnOldOneShows() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), whole = Array(-239...0), stores = [try stored(.salt, in: folder, whole), try stored(.dust, in: folder, whole)]
        nasa.runs = [ForecastRun(dayOf: base)]
        let engine = Engine(stores: stores, show: .together, includesForecast: true), updater = Updater(engine: engine, feed: nasa.feed)
        #expect(await updater.update() && engine.forecastStatus == nil)
        nasa.newest = 2
        nasa.fault = { k, address in
            if k > 2, address.contains("ssexttau") { throw URLError(.timedOut) }
            return nil
        }
        #expect(await updater.update() == false)
        #expect(engine.forecastStatus == "The forecast did not load. Trying again soon")
        nasa.fault = { _, _ in nil }
        #expect(await updater.update() && engine.forecastStatus == nil)
        // NASA has none for the days that are here, while the old one plays.
        let shown = Engine(stores: [try FieldStore(folder: stores[0].folder)], includesForecast: true)
        #expect(shown.window?.run != nil)
        nasa.runs = []
        #expect(await Updater(engine: shown, feed: nasa.feed).update() && shown.forecastStatus == "No newer forecast yet")
    }
}

/// Seconds that only a test moves.
private final class Clock: Sendable {
    private let seconds = OSAllocatedUnfairLock(initialState: 0.0)
    var now: Double { seconds.withLock { $0 } }
    func pass(_ more: Double) { seconds.withLock { $0 += more } }
}

/// Two layers that load at the same time, one of them with two requests for each field.
@MainActor @Test func oneServerNeverGetsMoreThanItsShare() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), feed = nasa.feed(through: HostPace())
        nasa.lacks = ["brexttau"]
        let updaters = try [(Species.carbon, Show.carbon), (.dust, .dust)].map { species, show in
            Updater(engine: Engine(stores: [try stored(species, in: folder, Array(-239 ... -20))], show: show), feed: feed)
        }
        async let carbon = updaters[0].update(), dust = updaters[1].update()
        let isWhole = await [carbon, dust]
        #expect(isWhole == [true, true] && nasa.sent.count == 20 * 3 + 3)
        #expect(nasa.most == NASAFeed.atOnce && NASAFeed.atOnce == 4, "\(nasa.most) at once")
    }
}

/// A server that fails is left alone by every layer for a while, and longer each time.
@MainActor @Test func aServerThatFailsIsLeftAlone() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), clock = Clock(), stores = try Species.allCases.map { try stored($0, in: folder, Array(-239 ... ($0.isModel ? -20 : 0))) }
        var isWell = false
        let feed = nasa.feed(through: HostPace { clock.now }) { address in isWell || !address.contains(".dods") ? nil : ServerReply(status: 500) }
        let engine = Engine(stores: stores, show: .turns, includesForecast: true), updater = Updater(engine: engine, feed: feed)
        // The pictures are on a server of their own, which is well.
        @MainActor func sent() -> [String] { nasa.sent.filter { $0.contains("opendap") } }
        #expect(await updater.update() == false)
        #expect(nasa.sent.contains(PictureFeed.times))
        // The first layer's list, and its fields until the third failure. The other layers ask for nothing.
        let first = sent().count
        #expect(first <= 1 + NASAFeed.atOnce + HostPace.patience - 1 && sent().allSatisfy { $0.contains("aer_Nx") }, "\(sent())")
        #expect(engine[.salt].problem != nil && engine[.rain].problem == "NASA's server is not answering. Trying again soon")
        #expect(await updater.update() == false && sent().count == first)
        clock.pass(HostPace.rest - 1)
        #expect(await updater.update() == false && sent().count == first)
        // One answer is not enough when the fields still fail.
        clock.pass(1)
        #expect(await updater.update() == false)
        let second = sent().count
        #expect(second > first && second <= 2 * first + 2)
        clock.pass(2 * HostPace.rest - 1)
        #expect(await updater.update() == false && sent().count == second)
        isWell = true
        clock.pass(HostPace.longestRest)
        #expect(await updater.update(), "what was not asked for is not held against a field")
        #expect(stores.allSatisfy { $0.available.count >= 240 })
    }
}

@Test func eachRestIsLongerUntilTheServerAnswers() async throws {
    let clock = Clock(), pace = HostPace { clock.now }, sent = OSAllocatedUnfairLock(initialState: 0)
    func ask(_ answer: Result<ServerReply, Error>, _ host: String = "a") async -> Bool {
        let before = sent.withLock { $0 }
        _ = try? await pace.send("https://\(host).example/x") { _ in sent.withLock { $0 += 1 }; return try answer.get() }
        return sent.withLock { $0 } > before
    }
    let bad = Result<ServerReply, Error>.failure(URLError(.timedOut)), good = Result<ServerReply, Error>.success(ServerReply(status: 200))
    for _ in 0..<HostPace.patience { #expect(await ask(bad)) }
    for wait in [60.0, 120, 240, 480, 900, 900] {
        #expect(await !ask(good))
        #expect(await ask(good, "b"), "only the server that failed")
        clock.pass(wait - 1)
        #expect(await !ask(good))
        clock.pass(1)
        #expect(await ask(bad), "\(wait)")
    }
    clock.pass(900)
    #expect(await ask(good))
    for _ in 0..<2 { #expect(await ask(bad)) }
    #expect(await ask(.success(ServerReply(status: 404))), "a page that is not there is an answer")
    for _ in 0..<2 { #expect(await ask(bad)) }
    // No network here says nothing about the server.
    for code in [URLError.Code.notConnectedToInternet, .cancelled] { #expect(await ask(.failure(URLError(code)))) }
    #expect(await ask(good))
    // A server that resets the secure greeting is failing, as one that gives no answer is.
    for _ in 0..<HostPace.patience { #expect(await ask(.failure(URLError(.secureConnectionFailed)))) }
    #expect(await !ask(good))
    clock.pass(HostPace.longestRest)
    #expect(await ask(good))
    // Lists that answer do not make the rest short again while the fields after them fail. A field that comes whole does.
    await pace.arrived("https://a.example/x")
    for wait in [60.0, 120, 240] {
        for _ in 0..<2 { #expect(await ask(good)) }
        for _ in 0..<HostPace.patience { #expect(await ask(bad)) }
        clock.pass(wait - 1)
        #expect(await !ask(good), "\(wait)")
        clock.pass(1)
    }
    await pace.arrived("https://a.example/x")
    for _ in 0..<2 { #expect(await ask(good)) }
    for _ in 0..<HostPace.patience { #expect(await ask(bad)) }
    clock.pass(HostPace.rest)
    #expect(await ask(good), "short again")
    // A busy server says how long, in seconds or as a date, within reason. A time shorter than the rest does not shorten it.
    let date = ModelStep.format("EEE, d MMM yyyy HH:mm:ss 'GMT'").string(from: .now.addingTimeInterval(300))
    for (status, words, most) in [(429, "120", 120.0), (503, "7", HostPace.rest), (503, date, 300), (429, "99999999", HostPace.longestAsked)] {
        await pace.arrived("https://a.example/x")
        #expect(await ask(.success(ServerReply(status: status, retryAfter: words))))
        clock.pass(most - 5)
        #expect(await !ask(good), "\(words)")
        clock.pass(5)
        #expect(await ask(good), "\(words)")
    }
    // A busy server that names no time is still left alone at once, for the ordinary rest, which grows as any other does.
    await pace.arrived("https://a.example/x")
    for (wait, status, words) in [(60.0, 429, "soon"), (120, 503, "0"), (240, 503, "nan"), (480, 429, "7")] {
        #expect(await ask(.success(ServerReply(status: status, retryAfter: words))))
        clock.pass(wait - 1)
        #expect(await !ask(good), "\(words)")
        clock.pass(1)
        #expect(await ask(good), "\(words)")
    }
    // Another error with a time counts as any failure does.
    #expect(await ask(.success(ServerReply(status: 500, retryAfter: "120"))))
    #expect(await ask(good))
}

/// A layer left while its requests wait for a place sends none of them, and the places are free again.
@MainActor @Test func aRequestGivenUpInLineIsNotSent() async throws {
    let pace = HostPace(), gate = OSAllocatedUnfairLock(initialState: false), sent = OSAllocatedUnfairLock(initialState: 0)
    @MainActor func ask() -> Task<Bool, Never> {
        Task {
            await (try? pace.send("https://a.example/x") { _ in
                sent.withLock { $0 += 1 }
                while !gate.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(2)) }
                return ServerReply(status: 200)
            }) != nil
        }
    }
    let first = (0..<NASAFeed.atOnce).map { _ in ask() }
    while sent.withLock({ $0 }) < NASAFeed.atOnce { try await Task.sleep(for: .milliseconds(2)) }
    let second = (0..<3).map { _ in ask() }
    try await Task.sleep(for: .milliseconds(50))
    second.forEach { $0.cancel() }
    for one in second { #expect(await !one.value) }
    gate.withLock { $0 = true }
    for one in first { #expect(await one.value) }
    #expect(sent.withLock { $0 } == NASAFeed.atOnce)
    for one in (0..<NASAFeed.atOnce).map({ _ in ask() }) { #expect(await one.value) }
}

/// Sends as many bytes as the address asks for, in pieces, and never says how many.
private final class Torrent: URLProtocol, @unchecked Sendable {
    static let sent = OSAllocatedUnfairLock(initialState: 0)
    private let isOver = OSAllocatedUnfairLock(initialState: false)
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { isOver.withLock { $0 = true } }
    override func startLoading() {
        let wish = request.value(forHTTPHeaderField: "X-Bytes")!.split(separator: "|").compactMap { Int($0) }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: wish[1], httpVersion: nil, headerFields: ["Retry-After": "90"])!, cacheStoragePolicy: .notAllowed)
        let me = self
        DispatchQueue.global().async {
            var left = wish[0]
            while left > 0, !me.isOver.withLock({ $0 }) {
                let size = min(left, 250_000)
                me.client?.urlProtocol(me, didLoad: Data(repeating: 7, count: size))
                Self.sent.withLock { $0 += size }
                left -= size
                usleep(500)
            }
            if left == 0 { me.client?.urlProtocolDidFinishLoading(me) }
        }
    }
}

/// A reply is given up as soon as it is longer than its address can rightly send.
@MainActor @Test func aReplyThatNeverEndsIsGivenUp() async throws {
    let catalog = try Catalog(das: String(decoding: FakeNASA.page(first: base.advanced(by: -300), count: 301), as: UTF8.self))
    func ask(_ address: String, _ bytes: Int, _ status: Int = 200) async throws -> ServerReply {
        let setup = URLSessionConfiguration.ephemeral
        (setup.protocolClasses, setup.httpAdditionalHeaders) = ([Torrent.self], ["X-Bytes": "\(bytes)|\(status)"])
        return try await NASAFeed.fetch(address, 30, session: URLSession(configuration: setup))
    }
    let page = NASAFeed.base(.salt) + ".das", salt = try NASAFeed.query(base, of: .salt, in: catalog), carbon = try NASAFeed.query(base, of: .carbon, in: catalog)
    let one = Species.salt.downloadBytes / FieldWindow.count
    for (address, whole) in [(page, 100_000), (salt, one + 1000), (carbon, 3 * one + 1000)] {
        #expect(NASAFeed.largest(address) >= whole && NASAFeed.largest(address) < whole + 1_100_000)
        let begun = ContinuousClock.now
        #expect(try await ask(address, whole).data.count == whole)
        print("COST reading \(whole) bytes: \(begun.duration(to: .now))")
        Torrent.sent.withLock { $0 = 0 }
        await #expect(throws: FeedError.self) { _ = try await ask(address, 400_000_000) }
        #expect(Torrent.sent.withLock { $0 } < 200_000_000)
    }
    // An error is not read at all.
    let busy = try await ask(page, 400_000_000, 503)
    #expect(busy.status == 503 && busy.data.isEmpty && busy.retryAfter == "90")
}

/// Against NASA's own server, into a temporary folder: TEST_NASA=1 ./test.sh. At most three fields at once.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["TEST_NASA"] != nil)) func theRealServer() async throws {
    try await inFolder { folder in
        for (species, wanted) in [(Species.salt, 3), (.vapor, 1), (.rain, 1)] {
            let catalog = try await NASAFeed().catalog(of: species), newest = catalog.newest.index - base.index
            let store = try stored(species, in: folder, Array(newest - 239 ... newest - wanted))
            let engine = Engine(stores: [store], show: Show(rawValue: species.rawValue)!), updater = Updater(engine: engine)
            #expect(await updater.update() && store.available.count == 240)
            let first = try #require(store.field(catalog.newest)), again = Date.now
            #expect(Set(UnsafeBufferPointer(start: first.bytes.assumingMemoryBound(to: UInt16.self), count: Int(SALT_CELLS))).count > 1000, "a real field varies")
            #expect(await updater.update() && Date.now.timeIntervalSince(again) < 5, "nothing is downloaded twice")
            let run = species.hasForecast ? try await NASAFeed().run(of: species, after: catalog.newest)?.0.label : nil
            print("NASA, \(Date.now.formatted(.iso8601)): \(species.name) to \(catalog.newest.label), forecast run \(run ?? "none"), next due \(Updater.due(after: catalog.newest).formatted(.iso8601)), \(updater.freshness(of: species))")
        }
    }
}

/// Turned off partway, the forecast stops loading.
@MainActor @Test func turningTheForecastOffStopsItsDownload() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), engine = Engine(stores: [try stored(.salt, in: folder, Array(-239...0))], includesForecast: true)
        nasa.runs = [ForecastRun(dayOf: base)]
        nasa.fault = { _, _ in if nasa.asked.count == 8 { engine.includesForecast = false }; return nil }
        _ = await Updater(engine: engine, feed: nasa.feed).update()
        #expect(nasa.asked.count <= 8 + NASAFeed.atOnce, "asked for \(nasa.asked.count)")
    }
}

/// A layer the user removed while others were being updated must not come back.
@MainActor @Test func aRemovedLayerIsNotDownloadedAgain() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), whole = Array(-239...0)
        let engine = Engine(stores: [try stored(.salt, in: folder, whole), try stored(.dust, in: folder, whole), try stored(.rain, in: folder, whole)])
        nasa.newest = 1
        var rain = 0
        nasa.fault = { _, address in
            if address.contains("duexttau") { try engine.remove(.rain) }
            if address.contains("prectot") { rain += 1 }
            return nil
        }
        _ = await Updater(engine: engine, feed: nasa.feed).update()
        #expect(rain == 0 && engine[.rain].store.available.isEmpty)
    }
}

/// Brown carbon left the analysis series on December 31, 2026. The combined series has it, and a forecast after the analysis.
@MainActor @Test func carbonComesFromTheCombinedSeriesOnlyWhereItIsTheAnalysis() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), store = try stored(.carbon, in: folder, Array(-239 ... -3))
        nasa.lacks = ["brexttau"]
        var asked: [String] = []
        // The newest time in the combined series is still a forecast.
        var stale = 0
        nasa.fault = { k, address in
            asked.append(address)
            return address.contains("/seamless/") && k == stale ? FakeNASA.field(["ocexttau", "bcexttau", "brexttau"], at: base.advanced(by: k), value: 0.2) : nil
        }
        let engine = Engine(stores: [store], show: .carbon), updater = Updater(engine: engine, feed: nasa.feed)
        #expect(await !updater.update())
        #expect(store.available.max() == base.advanced(by: -1) && store.available.count == 239)
        #expect(asked.filter { $0.contains("/seamless/") }.allSatisfy { $0.contains("brexttau") } && asked.contains { $0.contains("/assim/") && !$0.contains("brexttau") })
        // Once it is the analysis, it is taken.
        stale = 99
        #expect(await updater.update())
        #expect(store.available.max() == base)
        // And the analysis series is used again when it is whole.
        (nasa.lacks, nasa.newest, asked) = ([], 1, [])
        #expect(await updater.update())
        #expect(store.available.max() == base.advanced(by: 1) && asked.count == 1 && asked[0].contains("/assim/"))
    }
}

/// The comparison with the analysis counts only if it is one row, at the same time.
@MainActor @Test func aComparisonOfAnotherKindProvesNothing() async throws {
    for wrong in 0...4 {
        try await inFolder { folder in
            let nasa = FakeNASA(), store = try stored(.carbon, in: folder, Array(-239 ... -1))
            nasa.lacks = ["brexttau"]
            nasa.fault = { k, address in
                guard address.contains("[360:360]") else { return nil }
                return switch wrong {
                case 0: FakeNASA.strip("ocexttau", at: base.advanced(by: k - 1))
                case 2: FakeNASA.strip("ocexttau", at: base.advanced(by: k), latitude: 10)
                case 1: FakeNASA.field(["ocexttau"], at: base.advanced(by: k))
                // A minute late.
                case 4: FakeNASA.strip("ocexttau", at: base.advanced(by: k), late: 1.0 / 1440)
                default: FakeNASA.strip("ocexttau", at: base.advanced(by: k)).dropLast(4)
                }
            }
            #expect(await !Updater(engine: Engine(stores: [store], show: .carbon), feed: nasa.feed).update())
            #expect(!store.available.contains(base))
        }
    }
}

/// A file named for a day that has not come must not hold up a first load.
@MainActor @Test(arguments: [6, 8, 9, 9000]) func aFileFromTheFutureDoesNotStopTheLoad(_ ahead: Int) async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), store = try stored(.salt, in: folder, [-3, ahead]), engine = Engine(stores: [store])
        #expect(engine.window?.newest == base.advanced(by: ahead))
        #expect(await Updater(engine: engine, feed: nasa.feed).update())
        #expect(engine.window?.newest == base && store.missing(in: FieldWindow(newest: base)).isEmpty && !engine[.salt].isFilling)
        #expect(FileManager.default.fileExists(atPath: store.folder.appending(path: base.advanced(by: ahead).fileName).path), "left on disk")
    }
}

/// NASA's list can fall behind by more than a day. What is here and whole stays on screen.
@MainActor @Test func aCatalogFarBehindChangesNothing() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), store = try stored(.salt, in: folder, Array(-239...0)), engine = Engine(stores: [store])
        nasa.newest = -20
        _ = await Updater(engine: engine, feed: nasa.feed).update()
        #expect(engine.window?.newest == base && store.available.count == 240 && nasa.asked.isEmpty)
    }
}

/// A speed saved by the version with 17 days keeps its name in the menu.
@MainActor @Test func aSavedSpeedSurvivesTheUpgrade() throws {
    let name = settingsName(), settings = try #require(UserDefaults(suiteName: name))
    defer { settings.removePersistentDomain(forName: name) }
    App.keepSpeed(in: settings)
    #expect(settings.object(forKey: "secondsPerDay") == nil)
    for (old, day) in [(24.0, 2.0), (240, 8), (1200, 40)] {
        settings.removeObject(forKey: "secondsPerDay")
        settings.set(old, forKey: "secondsPerTurn")
        App.keepSpeed(in: settings)
        #expect(settings.double(forKey: "secondsPerDay") == day && settings.object(forKey: "secondsPerTurn") == nil)
        #expect(MenuContents.speeds.contains { $0.seconds == day })
    }
    // A speed chosen since then wins.
    settings.set(24.0, forKey: "secondsPerTurn")
    App.keepSpeed(in: settings)
    #expect(settings.double(forKey: "secondsPerDay") == 40)
}

/// The layers just chosen never wait for others, whether the choice comes while one of them loads on screen or behind another.
@MainActor @Test(arguments: [Show.vapor, .salt]) func aChoiceComesBeforeWhatLoadsBehind(before: Show) async throws {
    try await inFolder { folder in
        // Rain has more than dust, so among the others it would come first.
        let begun: [Species: Int] = [.vapor: 239, .salt: 150, .rain: 100, .dust: 10]
        let nasa = FakeNASA(), stores = try Species.allCases.map { try stored($0, in: folder, begun[$0].map { Array(-$0...0) } ?? []) }
        let engine = Engine(stores: stores, show: before), updater = Updater(engine: engine, feed: nasa.feed)
        var order: [String] = []
        nasa.fault = { _, address in
            let name = String(address.firstMatch(of: #/\?(\w+)/#)!.1)
            if !order.contains(name) { order.append(name) }
            if name == "ssexttau", engine.show == before {
                engine.show = .together
                updater.choiceChanged()
            }
            return nil
        }
        updater.rest = { _ in try? await Task.sleep(for: .seconds(60)) }
        updater.start()
        for _ in 0..<4000 where !engine[.rain].isReady { try await Task.sleep(for: .milliseconds(5)) }
        #expect(engine[.rain].isReady)
        #expect(Array(order.prefix(3)) == ["ssexttau", "duexttau", "prectot"], "\(order)")
    }
}

/// A subject asks NASA only for the layer it opens on.
@MainActor @Test func aSubjectLoadsOnlyItsLayer() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), stores = try Species.allCases.map { try stored($0, in: folder, $0 == .salt ? Array(-239...0) : []) }
        let engine = Engine(stores: stores), updater = Updater(engine: engine, feed: nasa.feed)
        engine.choice = engine.choice(in: .weather)
        #expect(await updater.update())
        #expect(engine[.vapor].store.available.count == 240 && Species.allCases.allSatisfy { [.salt, .vapor].contains($0) || engine[$0].store.available.isEmpty })
    }
}

/// Rain in another subject is the same data, so the pass goes on, on screen and when it has come to the others.
@MainActor @Test(arguments: [Species.rain, .dust]) func anotherSubjectKeepsADownloadOfTheSameLayer(during: Species) async throws {
    try await inFolder { folder in
        let begun: [Species: Int] = [.rain: during == .rain ? 219 : 239, .dust: 219]
        let nasa = FakeNASA(), stores = try Species.allCases.map { try stored($0, in: folder, begun[$0].map { Array(-$0...0) } ?? []) }
        let engine = Engine(stores: stores, show: .rain), updater = Updater(engine: engine, feed: nasa.feed)
        var changed = 0
        nasa.fault = { _, address in
            if address.contains(during.variable), changed < 5 {
                changed += 1
                engine.choice = Choice(.rain, in: changed % 2 == 1 ? .events : .weather, last: engine.choice.last)
                updater.choiceChanged()
            }
            return nil
        }
        updater.rest = { _ in try? await Task.sleep(for: .seconds(60)) }
        updater.start()
        for _ in 0..<4000 where !(engine[.rain].store.available.count == 240 && engine[.dust].store.available.count == 240) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(changed == 5 && engine.choice.subject == .events && engine[.dust].store.available.count == 240)
        #expect(nasa.pages == 2 && Set(nasa.asked).count == 20, "one look at each layer's list: \(nasa.pages)")
        #expect(nasa.asked.count == (during == .rain ? 40 : 20), "no field is asked for twice: \(nasa.asked.count)")
    }
}

/// Chosen and left before its first field, it still loads. Removed while it loads, it stays away.
@MainActor @Test func aLayerLeftEarlyLoadsAndARemovedOneStops() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), salt = try stored(.salt, in: folder, Array(-239...0)), rain = try stored(.rain, in: folder, [])
        rain.markShown()
        let engine = Engine(stores: [salt, rain, try stored(.dust, in: folder, [])]), updater = Updater(engine: engine, feed: nasa.feed)
        var isRemoved = false
        nasa.fault = { _, address in
            if address.contains("prectot"), nasa.asked.count == 40 {
                Task { @MainActor in
                    await updater.stop(.rain)
                    try? engine.remove(.rain)
                    isRemoved = true
                }
            }
            return nil
        }
        updater.rest = { _ in try? await Task.sleep(for: .seconds(60)) }
        updater.start()
        for _ in 0..<2000 where !isRemoved { try await Task.sleep(for: .milliseconds(5)) }
        #expect(isRemoved && nasa.asked.count >= 40)
        try await Task.sleep(for: .milliseconds(300))
        #expect(engine[.rain].store.available.isEmpty && nasa.asked.count < 60)
    }
}

/// A long download behind it does not hold up the next check of the layer on screen, and goes on right after it.
@MainActor @Test func loadingBehindStopsWhenACheckIsDue() async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), salt = try stored(.salt, in: folder, Array(-239...0)), dust = try stored(.dust, in: folder, [0])
        let engine = Engine(stores: [salt, dust]), updater = Updater(engine: engine, feed: nasa.feed)
        var clock = base.date.addingTimeInterval(3600), rests: [(seconds: Double, dust: Int)] = []
        updater.now = { clock }
        nasa.fault = { _, _ in clock += 600; return nil }
        updater.rest = { seconds in
            rests.append((seconds, dust.available.count))
            if seconds > 0 { try? await Task.sleep(for: .seconds(60)) }
        }
        updater.start()
        for _ in 0..<4000 where rests.last.map({ $0.seconds == 0 }) ?? true { try await Task.sleep(for: .milliseconds(5)) }
        // Cut short many times, each time checked again at once, and only idle when all is here. The last cut may come with the last field.
        #expect(rests.count > 3 && rests.dropLast().allSatisfy { $0.seconds == 0 } && rests.dropLast(2).allSatisfy { $0.dust < 240 }, "\(rests)")
        #expect(rests.last!.seconds >= 60 && rests.last!.dust == 240)
        #expect(zip(rests, rests.dropFirst()).allSatisfy { $0.dust < $1.dust || $1.dust == 240 }, "each pass gets somewhere")
    }
}

/// Without compression the files are the decoded fields as they are. With it, they hold the same and no plain file is left.
@MainActor @Test func newFieldsAreStoredAsChosen() async throws {
    try await inFolder { folder in
        for compresses in [false, true] {
            let nasa = FakeNASA(), store = try stored(.salt, in: folder.appending(path: "\(compresses)"), Array(-239 ... -2))
            let updater = Updater(engine: Engine(stores: [store]), feed: nasa.feed)
            #expect(!updater.compresses)
            updater.compresses = compresses
            #expect(await updater.update() && nasa.asked.sorted() == [-1, 0])
            for k in [-1, 0] {
                let step = base.advanced(by: k), file = store.folder.appending(path: step.fileName), small = FieldStore.packedFile(file)
                let decoded = try NASAFeed.decode(FakeNASA.field(["ssexttau"], at: step), of: .salt, expecting: step)
                #expect((try? Data(contentsOf: file)) == (compresses ? nil : decoded))
                #expect((try? Data(contentsOf: small)).flatMap(FieldStore.unpack)?.isEqual(to: decoded) == (compresses ? true : nil))
                #expect(store.field(step)?.isEqual(to: decoded) == true)
            }
        }
    }
}

/// A check for data, with packed fields and the forecast on, never makes the main thread wait for a field to be read, and decides the same.
@MainActor @Test func aCheckReadsNoFieldOnTheMainThread() async throws {
    for show in [Show.salt, .together] {
        try await inFolder { folder in
            let nasa = FakeNASA(), run = ForecastRun(dayOf: base)
            nasa.runs = [run]
            @MainActor func start() throws -> (engine: Engine, updater: Updater) {
                let stores = try [Species.salt, .dust].map { try FieldStore(species: $0, folder: folder.appending(path: $0.folderName)) }
                let engine = Engine(stores: stores, show: show, includesForecast: true), updater = Updater(engine: engine, feed: nasa.feed)
                updater.compresses = true
                return (engine, updater)
            }
            for species in [Species.salt, .dust] { _ = try stored(species, in: folder, Array(-239...0)) }
            #expect(try await start().updater.update())
            nasa.newest = 2
            let (engine, updater) = try start(), stores = [Species.salt, .dust].map { engine[$0].store }
            #expect(engine.window == FieldWindow(newest: base, run: run))
            @MainActor func waits() -> Int { stores.reduce(0) { $0 + $1.waits + $1.forecast(run)!.waits } }
            let before = waits()
            #expect(await updater.update())
            #expect(waits() == before, "\(show)")
            let next = base.advanced(by: 2)
            #expect(engine[.salt].pending == FieldWindow(newest: next, run: run))
            #expect(FileManager.default.fileExists(atPath: FieldStore.packedFile(stores[0].file(FieldID(step: next.advanced(by: 1), run: run))!).path))
        }
    }
}

/// The satellite layer was in use in an earlier build and lacks one field, so an updater that had it would ask for that, on screen or behind another.
@MainActor @Test(arguments: [Unconfirmed.off, .on], [Show.turns, .rain]) func itAsksGIBSOnlyWhenThatIsOffered(unconfirmed: Unconfirmed, show: Show) async throws {
    try await inFolder { folder in
        let nasa = FakeNASA(), whole: Set<Species> = [.vapor, .rain]
        let stores = try Species.allCases.map { try stored($0, in: folder, whole.contains($0) ? Array(-239...0) : $0 == .observedRain ? Array(-239 ... -1) : []) }
        let engine = Engine(stores: stores, choice: Choice(show, in: .weather, unconfirmed: unconfirmed)), real = nasa.feed
        engine[.observedRain].store.markShown()
        var feed = real, asked: [String] = []
        feed.get = { address, seconds in
            await MainActor.run { asked.append(address) }
            return try await real.get(address, seconds)
        }
        #expect(await Updater(engine: engine, feed: feed).update())
        #expect(asked.contains { $0.contains("opendap.nccs.nasa.gov") } && asked.contains { $0.contains("gibs.earthdata.nasa.gov") } == (unconfirmed == .on), "\(Set(asked))")
        #expect(engine[.observedRain].store.available.count == (unconfirmed == .on ? 240 : 239))
    }
}

/// Clouds, ozone and carbon monoxide were in use and each lacks a field, so an updater that had them would ask for it, on screen or behind another.
@MainActor @Test(arguments: [Show.turns, .rain], [Subject.weather, .everything]) func itAsksForUncheckedLayersOnlyWhenOffered(show: Show, subject: Subject) async throws {
    let three: [Species] = [.clouds, .ozone, .carbonMonoxide]
    /// What is asked for, sorted, by an app with these layers on disk.
    func asked(_ unchecked: Unchecked, _ species: [Species]) async throws -> [String] {
        var all: [String] = []
        try await inFolder { folder in
            let nasa = FakeNASA(), stores = try species.map { try stored($0, in: folder, three.contains($0) || $0 == .rain ? Array(-239 ... -1) : Array(-239...0)) }
            let engine = Engine(stores: stores, choice: Choice(show, in: subject, unconfirmed: .off, unchecked: unchecked)), real = nasa.feed
            for species in species { engine[species].store.markShown() }
            var feed = real
            feed.get = { address, seconds in
                await MainActor.run { all.append(address.removingPercentEncoding!) }
                return try await real.get(address, seconds)
            }
            #expect(await Updater(engine: engine, feed: feed).update())
            for one in three where species.contains(one) { #expect(engine[one].store.available.count == (unchecked == .on ? 240 : 239), "\(one)") }
            #expect(engine[.rain].store.available.count == 240)
        }
        return all.sorted()
    }
    let names = ["cldtot", "to3", "cocl", "tavg1_2d_rad_Nx", "tavg3_2d_chm_Nx"]
    let off = try await asked(.off, Species.allCases), before = try await asked(.off, Species.allCases.filter { !three.contains($0) })
    #expect(off == before && !off.isEmpty && !off.contains { address in names.contains(where: address.contains) })
    let on = try await asked(.on, Species.allCases)
    for name in names { #expect(on.contains { $0.contains(name) }, "\(name)") }
}
