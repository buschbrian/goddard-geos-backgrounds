import AppKit
import os
import SaltCore
import Testing
@testable import SeaSaltBackground

private let newest = ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-30T13:30:00Z")!)!
private let run = ForecastRun(dayOf: newest.advanced(by: 1))
private let cell = GridCell(latitude: 40.69, longitude: -111.88)

/// A smooth field with a little noise, like a real one.
private func field(_ seed: Int = 0) -> Data {
    var noise = UInt64(seed + 1)
    return (0..<Int(SALT_CELLS)).map { i -> Float16 in
        noise = noise &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        let x = Double(i % 1152) / 1152, y = Double(i / 1152) / 720
        return Float16(0.1 + 0.08 * sin(6 * x * .pi + Double(seed)) * sin(y * .pi) + Double(noise >> 52) * 1e-6)
    }.withUnsafeBytes { Data($0) }
}
private func data(_ patterns: [UInt16]) -> Data { patterns.withUnsafeBytes { Data($0) } }

/// Packed into as much room as it needs, and unpacked.
private func there(_ field: Data) -> (packed: Data, back: Data?) {
    var packed = Data(count: field.count * 2)
    packed.count = packed.withUnsafeMutableBytes { out in
        field.withUnsafeBytes { salt_pack($0.bindMemory(to: UInt16.self).baseAddress, out.bindMemory(to: UInt8.self).baseAddress, out.count) }
    }
    return (packed, FieldStore.unpack(packed).map { $0 as Data })
}

@MainActor private func inFolder(_ body: @MainActor (URL) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try await body(folder)
}
private func names(in folder: URL) throws -> [String] { try FileManager.default.subpathsOfDirectory(atPath: folder.path).filter { $0.contains("f16") }.sorted() }
@MainActor private func wait(until done: @MainActor () -> Bool) async throws {
    for _ in 0..<4000 where !done() { try await Task.sleep(for: .milliseconds(5)) }
    #expect(done())
}

/// Every NaN, infinity, zero and subnormal among them, in order, mixed up, side by side with each other, and at random.
@Test func everyPatternOfBitsSurvivesPacking() {
    let count = Int(SALT_CELLS)
    var noise = SystemRandomNumberGenerator()
    let random = (0..<count).map { _ in UInt16.random(in: 0...0xFFFF, using: &noise) }
    let all: [[UInt16]] = [(0..<count).map { UInt16(truncatingIfNeeded: $0) }, (0..<count).map { UInt16(truncatingIfNeeded: $0 &* 40_503) },
                           (0..<count).map { $0 % 2 == 0 ? UInt16(truncatingIfNeeded: $0 / 2) : 0xFFFF }, random,
                           [UInt16](repeating: 0x7E01, count: count), [UInt16](repeating: 0x8000, count: count)]
    for patterns in all {
        let before = data(patterns), (packed, back) = there(before)
        #expect(packed.count > Int(SALT_PACKED_HEADER) && back == before)
    }
    #expect(Set(all[0]).count == 65_536 && Set(all[1]).count == 65_536)
    // What does not get smaller is not packed.
    #expect(FieldStore.pack(data(random)) == nil && FieldStore.pack(data(all[4]))!.count < 10_000)
}

/// Real fields, in the folder FIELD_SAMPLES with one folder for each layer. Prints sizes and times.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["FIELD_SAMPLES"] != nil)) func realFieldsSurvivePacking() async throws {
    let samples = URL(filePath: ProcessInfo.processInfo.environment["FIELD_SAMPLES"]!), clock = ContinuousClock()
    for species in Species.allCases {
        let files = try FileManager.default.contentsOfDirectory(at: samples.appending(path: species.folderName), includingPropertiesForKeys: nil).filter { $0.pathExtension == "f16" }
        #expect(files.count > 20)
        var size = 0, packing: [Duration] = [], unpacking: [Duration] = []
        for file in files {
            let before = try Data(contentsOf: file)
            var packed: Data?, back: NSData?
            packing.append(clock.measure { packed = FieldStore.pack(before) })
            size += try #require(packed).count
            unpacking.append(clock.measure { back = FieldStore.unpack(packed!) })
            #expect(back?.isEqual(to: before) == true, "\(file.lastPathComponent)")
        }
        func middle(_ all: [Duration]) -> Double { all.sorted()[all.count / 2] / .milliseconds(1) }
        print(String(format: "%@: %d fields, %d to %d bytes each, %.2f times smaller, %.1f ms to pack and check, %.2f ms to unpack, at most %.2f", species.folderName, files.count,
                     FieldStore.fileSize, size / files.count, Double(FieldStore.fileSize * files.count) / Double(size), middle(packing), middle(unpacking), unpacking.max()! / .milliseconds(1)))
        try await inFolder { folder in
            for file in files { try FileManager.default.copyItem(at: file, to: folder.appending(path: file.lastPathComponent)) }
            let compressor = Compressor([(species, folder)]), start = clock.now
            compressor.start()
            try await wait { compressor.progress == nil && compressor.saved > 0 }
            print(String(format: "%@: %.2f s to convert %d stored fields in the background", species.folderName, start.duration(to: clock.now) / .seconds(1), files.count))
            let store = try FieldStore(species: species, folder: folder)
            #expect(try names(in: folder).filter { !$0.hasSuffix("z") }.isEmpty && store.available.count == files.count)
            for step in store.available { #expect(store.field(step)?.isEqual(to: try Data(contentsOf: samples.appending(path: "\(species.folderName)/\(step.fileName)"))) == true) }
        }
    }
}

@MainActor @Test func bothFormatsReadTheSame() async throws {
    try await inFolder { folder in
        let plain = try FieldStore(folder: folder.appending(path: "plain")), packed = try FieldStore(folder: folder.appending(path: "packed"))
        let window = FieldWindow(newest: newest)
        // Every other field, and the forecast, so that both kinds stand side by side too.
        for (i, step) in window.steps.enumerated() where i > 232 {
            let one = field(i)
            try plain.save(one, for: step)
            try packed.save(one, for: step, packed: i % 2 == 0 ? Optional(try #require(FieldStore.pack(one))) : nil)
        }
        for k in 1...40 {
            let step = newest.advanced(by: k), one = field(k)
            try #require(plain.forecast(run)).save(one, for: step)
            try #require(packed.forecast(run)).save(one, for: step, packed: FieldStore.pack(one))
        }
        #expect(try names(in: packed.folder).filter { $0.hasSuffix("z") }.count == 43 && names(in: packed.folder).count == names(in: plain.folder).count)
        let again = try FieldStore(folder: packed.folder)
        #expect(again.available == plain.available && again.forecast(run)!.available == plain.forecast(run)!.available)
        for step in plain.available {
            let id = FieldID(step: step), a = try #require(plain.file(id)), b = try #require(again.file(id))
            #expect(try #require(plain.field(id)).isEqual(to: try #require(again.field(id)) as Data))
            #expect(try #require(StatsCache.compute(a, of: .salt)).bits == StatsCache.compute(b, of: .salt)?.bits)
            #expect(HomeCache.value(in: a, of: .salt, at: cell)?.bitPattern == HomeCache.value(in: b, of: .salt, at: cell)?.bitPattern)
        }
        var pictures: [Data] = []
        for store in [plain, packed] {
            for (phase, more) in [("0.99", []), ("0.95", ["--forecast"])] {
                let out = folder.appending(path: "out.png")
                try snapshot([out.path, "600x400@1", phase, store.folder.path, "--home", "40.69,-111.88=Millcreek"] + more)
                pictures.append(try Data(contentsOf: out))
            }
        }
        #expect(pictures[0] == pictures[2] && pictures[1] == pictures[3] && pictures[0] != pictures[1])
        // Both files go together.
        again.prune(before: newest.advanced(by: 1))
        #expect(try names(in: packed.folder).allSatisfy { $0.hasPrefix("forecast") })
    }
}

/// Each is given up as a damaged plain file is, and the next download takes its place.
@MainActor @Test func aDamagedPackedFieldIsGivenUp() async throws {
    try await inFolder { folder in
        let whole = field(), packed = try #require(FieldStore.pack(whole)), step = newest, name = step.fileName
        func changed(_ at: Int, _ mask: UInt8 = 0xFF, in data: Data) -> Data { var data = data; data[at] ^= mask; return data }
        var bad: [(String, String, Data)] = []
        for length in [0, 3, 15, 16, 17, 1000, packed.count / 2, packed.count - 1] { bad.append(("cut to \(length)", name + "z", packed.prefix(length))) }
        bad.append(("longer", name + "z", packed + [0]))
        for i in 0..<Int(SALT_PACKED_HEADER) { for bit in 0..<8 { bad.append(("header \(i) bit \(bit)", name + "z", changed(i, 1 << bit, in: packed))) } }
        for i in stride(from: Int(SALT_PACKED_HEADER), to: packed.count, by: packed.count / 60) { bad.append(("data \(i)", name + "z", changed(i, in: packed))) }
        bad.append(("plain by a packed name", name + "z", whole))
        bad.append(("packed by a plain name", name, packed))
        // Whole, but with values that no layer has.
        bad.append(("not a number", name + "z", there(data([UInt16](repeating: 0x7E00, count: Int(SALT_CELLS)))).packed))
        for (what, file, bytes) in bad {
            for old in try names(in: folder) { try FileManager.default.removeItem(at: folder.appending(path: old)) }
            let store = try FieldStore(folder: folder)
            try store.save(whole, for: step, packed: packed)
            try FileManager.default.removeItem(at: folder.appending(path: name + "z"))
            try bytes.write(to: folder.appending(path: file))
            var lost: [FieldID] = []
            store.onLoss = { lost.append($0) }
            #expect(StatsCache.compute(store.file(FieldID(step: step))!, of: .salt) == nil, "\(what)")
            #expect(store.field(step) == nil && store.available.isEmpty && lost == [FieldID(step: step)], "\(what)")
            try store.save(whole, for: step)
            #expect(store.field(step)?.isEqual(to: whole) == true && !FileManager.default.fileExists(atPath: folder.appending(path: name + "z").path), "\(what)")
        }
        // A sound plain file beside a damaged packed one is used.
        try changed(900, in: packed).write(to: folder.appending(path: name + "z"))
        #expect(try FieldStore(folder: folder).field(step)?.isEqual(to: whole) == true)
    }
}

/// Stopped after any step, as by a crash, nothing is lost, and the next time finishes it.
@MainActor @Test func compressingCanStopAnywhere() async throws {
    struct Stop: Error {}
    for last in Conversion.Step.allCases {
        try await inFolder { folder in
            let before = try FieldStore(folder: folder), steps = (-3...0).map(newest.advanced(by:)), fields = (0..<4).map(field)
            for (step, one) in zip(steps, fields) { try before.save(one, for: step) }
            let plain = try #require(before.file(FieldID(step: steps[1])))
            @MainActor func whole() throws {
                let store = try FieldStore(folder: folder)
                #expect(store.available == Set(steps), "\(last)")
                for (step, one) in zip(steps, fields) { #expect(store.field(step)?.isEqual(to: one) == true, "\(last)") }
            }
            #expect(throws: Stop.self) {
                _ = try Conversion(plain, of: .salt) { if $0 == last { throw Stop() } }?.finish { if $0 == last { throw Stop() } }
            }
            try whole()
            // What is left of it is cleared once it is old, and at no time taken for a field.
            let part = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.contains(".sb-") }
            #expect(part.count == (last == .written || last == .checked ? 1 : 0))
            for one in part { try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-9000)], ofItemAtPath: one.path) }
            try whole()
            let compressor = Compressor([(.salt, folder)])
            compressor.start()
            try await wait { compressor.progress == nil && compressor.saved > 0 }
            try whole()
            #expect(try names(in: folder) == steps.map { $0.fileName + "z" })
        }
    }
}

/// Replaced or removed while it was being packed, it is left as it now is.
@MainActor @Test func aFieldThatChangesWhileItIsPackedIsLeftAlone() async throws {
    try await inFolder { folder in
        let store = try FieldStore(folder: folder), file = try #require(store.file(FieldID(step: newest)))
        try store.save(field(1), for: newest)
        let first = try #require(try Conversion(file, of: .salt)), second = try #require(try Conversion(file, of: .salt))
        try store.save(field(2), for: newest)
        #expect(try first.finish() == false && names(in: folder).filter { !$0.contains(".sb-") } == [newest.fileName])
        #expect(try FieldStore(folder: folder).field(newest)?.isEqual(to: field(2)) == true)
        store.prune(before: newest.advanced(by: 1))
        #expect(try second.finish() == false && names(in: folder).isEmpty)
        // A damaged field is not packed, and one that cannot be written says so and leaves nothing.
        try Data(repeating: 0xFF, count: FieldStore.fileSize).write(to: file)
        #expect(try Conversion(file, of: .salt) == nil && names(in: folder) == [newest.fileName])
        try store.save(field(3), for: newest)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        #expect(throws: (any Error).self) { _ = try Conversion(file, of: .salt) }
        #expect(try names(in: folder) == [newest.fileName])
    }
}

/// Behind the app, every layer and its forecasts. Stopped, it keeps what is done and goes on from there.
@MainActor @Test func everyStoredFieldIsPacked() async throws {
    try await inFolder { folder in
        let salt = try FieldStore(folder: folder.appending(path: "fields")), vapor = try FieldStore(species: .vapor, folder: folder.appending(path: "vapor"))
        for k in 0..<12 { try salt.save(field(k), for: newest.advanced(by: -k)) }
        try #require(salt.forecast(run)).save(field(50), for: newest.advanced(by: 1))
        try vapor.save(field(60), for: ModelStep(index: newest.index, offset: 0))
        try Data("mine".utf8).write(to: salt.folder.appending(path: "notes.f16"))
        let open = try #require(salt.field(newest)), compressor = Compressor([(.salt, salt.folder), (.vapor, vapor.folder)])
        compressor.start()
        try await wait { (compressor.progress?.done ?? 0) >= 3 }
        await compressor.stop()
        let partway = try names(in: folder)
        #expect(partway.filter { $0.hasSuffix("z") }.count >= 3 && partway.contains { $0.hasSuffix("0.f16") } && partway.count == 15 && compressor.progress == nil)
        compressor.start()
        try await wait { compressor.progress == nil && (try? names(in: folder).filter { $0.hasSuffix("z") }.count) == 14 }
        await compressor.count()
        #expect(try names(in: folder).filter { !$0.hasSuffix("z") } == ["fields/notes.f16"])
        #expect(compressor.saved > 14 * 400_000 && compressor.saved < 14 * FieldStore.fileSize)
        #expect(open.isEqual(to: field(0)), "one that was open still is")
        let again = try FieldStore(folder: salt.folder)
        for k in 0..<12 { #expect(again.field(newest.advanced(by: -k))?.isEqual(to: field(k)) == true) }
        #expect(again.forecast(run)?.field(newest.advanced(by: 1))?.isEqual(to: field(50)) == true)
        #expect(try FieldStore(species: .vapor, folder: vapor.folder).available.count == 1)
    }
}

/// What a start would read again is taken from the disk, to the last bit, and only for the very files it came from.
@MainActor @Test func keptNumbersAreThoseOfTheFields() async throws {
    try await inFolder { folder in
        let window = FieldWindow(newest: newest, run: run), steps = Array(window.steps)
        let first = try FieldStore(folder: folder.appending(path: "fields"))
        for i in 228..<240 { try first.save(field(i), for: steps[i], packed: i % 2 == 0 ? FieldStore.pack(field(i)) : nil) }
        for k in 1...3 { try #require(first.forecast(run)).save(field(k), for: newest.advanced(by: k)) }
        let ids = steps[228...].map { FieldID(step: $0) } + window.forecast.prefix(3)

        /// A start of the app. Gives how many fields each had to read, and checks every number against the field itself.
        @MainActor func start(at place: GridCell = cell) async throws -> [Int] {
            let store = try FieldStore(folder: first.folder), statistics = StatsCache(store: store), home = HomeCache(store: store)
            var isDone = false
            statistics.onFinish = { isDone = true }
            statistics.prepare(window)
            home.prepare(window, at: place)
            let here = ids.filter(store.has)
            try await wait { isDone && here.allSatisfy { home.value($0) != nil || !store.has($0) } && home.values.count == store.available.count }
            let direct = StatsCache(store: store)
            direct.computeNow(window)
            for id in here where store.has(id) {
                let file = try #require(store.file(id))
                #expect(try #require(statistics.value(id)).bits == direct.value(id)?.bits)
                #expect(home.value(id)?.bitPattern == HomeCache.value(in: file, of: .salt, at: place)?.bitPattern)
            }
            // Written once both are done, on queues of their own.
            try await Task.sleep(for: .milliseconds(300))
            return [statistics.kept.reads, home.kept!.reads]
        }
        #expect(try await start() == [15, 15])
        #expect(try await start() == [0, 0])
        // Replaced, packed, touched, damaged or gone: only that one is read again.
        try first.save(field(900), for: steps[231])
        #expect(try await start() == [1, 1])
        #expect(try #require(try Conversion(first.file(FieldID(step: steps[233]))!, of: .salt)).finish())
        #expect(try await start() == [1, 1])
        // The same size and date as before, as a copy can have.
        let sly = try #require(first.file(FieldID(step: steps[235]))), date = try #require(try FileManager.default.attributesOfItem(atPath: sly.path)[.modificationDate] as? Date)
        let handle = try FileHandle(forWritingTo: sly)
        try handle.write(contentsOf: field(901))
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: sly.path)
        #expect(try await start() == [1, 1])
        try FileManager.default.removeItem(at: first.file(window.forecast[1])!)
        #expect(try await start() == [0, 0])
        try Data(repeating: 0xFF, count: FieldStore.fileSize).write(to: first.file(FieldID(step: steps[237]))!)
        #expect(try await start() == [1, 1])
        try first.save(field(237), for: steps[237])
        #expect(try await start() == [1, 1])
        // Another home reads its own, and the statistics stay.
        #expect(try await start(at: GridCell(latitude: 0, longitude: 0)) == [0, 14])
        #expect(try await start() == [0, 14])
        // A damaged book is no book.
        for name in ["statistics.kept", "home.kept"] {
            let file = first.folder.appending(path: name)
            var bytes = try Data(contentsOf: file)
            #expect(bytes.count < 20_000)
            bytes[bytes.count / 2] ^= 1
            try bytes.write(to: file)
        }
        #expect(try await start() == [14, 14])
        #expect(try await start() == [0, 0])
        // Someone else's folder is only read.
        for name in ["statistics.kept", "home.kept"] { try FileManager.default.removeItem(at: first.folder.appending(path: name)) }
        let guest = StatsCache(store: try FieldStore(folder: first.folder, isReadOnly: true))
        var isDone = false
        guest.onFinish = { isDone = true }
        guest.prepare(window)
        try await wait { isDone }
        try await Task.sleep(for: .milliseconds(300))
        #expect(!FileManager.default.fileExists(atPath: first.folder.appending(path: "statistics.kept").path))
    }
}

/// The fields a loop comes to are read before then, and let go of behind it and when the layer leaves.
@MainActor @Test func fieldsAreOpenedBeforeTheyAreNeeded() async throws {
    try await inFolder { folder in
        let store = try FieldStore(folder: folder), packed = try #require(FieldStore.pack(field()))
        try store.save(field(), for: newest, packed: packed)
        let reading = try #require(store.prepare(FieldID(step: newest)))
        #expect(store.prepare(FieldID(step: newest)) === reading, "once")
        try await wait { reading.isDone }
        store.settle(FieldID(step: newest))
        let data = try #require(store.field(newest))
        #expect(data === reading.wait() && data === store.prepare(FieldID(step: newest))?.wait())
        store.keepOpen([])
        let again: NSData = try #require(store.field(newest))
        #expect(again !== data)
        // Gone before it was read, it is given up when that is noticed.
        store.keepOpen([])
        try FileManager.default.removeItem(at: folder.appending(path: newest.fileName + "z"))
        let gone = try #require(store.prepare(FieldID(step: newest)))
        try await wait { gone.isDone }
        #expect(store.available == [newest])
        store.settle(FieldID(step: newest))
        #expect(store.available.isEmpty)
    }
}

@MainActor @Test func theMenuSaysWhatCompressionSaves() async throws {
    try await inFolder { folder in
        var contents = MenuContents(engine: Engine(stores: try Species.allCases.map { try FieldStore(species: $0, folder: folder.appending(path: $0.folderName)) }))
        @MainActor func item() throws -> NSMenuItem {
            let data = try #require(contents.items().first { $0.title == "Data" }?.submenu)
            #expect(data.size.width <= 320)
            return try #require(data.items.first { $0.title == "Compress Stored Data" })
        }
        #expect(try item().state == .off && item().accessibilityLabel() != "" && item().toolTip?.contains("older version") == true)
        contents.saved = 1_320_000_000
        contents.compresses = true
        #expect(try item().state == .on && item().accessibilityLabel() == "Compress Stored Data. Saves 1.3 GB")
        contents.compressing = (420, 1680)
        #expect(try item().accessibilityLabel() == "Compress Stored Data. Working, 25% done")
    }
}

/// Whoever waits for it, and the app's main thread does, it runs behind everything else. Both what it asks for and what the kernel gives it.
@MainActor @Test func compressingRunsInTheBackground() async throws {
    try await inFolder { folder in
        let store = try FieldStore(folder: folder)
        for k in 0..<3 { try store.save(field(k), for: newest.advanced(by: -k)) }
        let seen = OSAllocatedUnfairLock(initialState: [[Int]]())
        let compressor = Compressor([(.salt, folder)])
        compressor.after = { _ in
            var info = thread_extended_info(), count = mach_msg_type_number_t(MemoryLayout<thread_extended_info>.size / MemoryLayout<natural_t>.size)
            let thread = mach_thread_self()
            defer { mach_port_deallocate(mach_task_self_, thread) }
            _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(thread, thread_flavor_t(THREAD_EXTENDED_INFO), $0, &count) } }
            let now = [Int(qos_class_self().rawValue), Int(info.pth_curpri), pthread_main_np() == 0 ? 0 : 1]
            seen.withLock { $0.append(now) }
        }
        // As high as a caller can be.
        await Task(priority: .userInitiated) { @MainActor in
            compressor.start()
            while compressor.saved == 0 { await Task.yield() }
            await compressor.stop()
        }.value
        let all = seen.withLock { $0 }
        print("compressing, quality of service and priority:", all.map { "\($0[0]) \($0[1])" })
        #expect(all.count == 6 && all.allSatisfy { $0[0] <= Int(QOS_CLASS_UTILITY.rawValue) && $0[1] <= 20 && $0[2] == 0 }, "\(all)")
    }
}

/// What a packed file could never be is refused by its size. This one would take a gigabyte to load.
@MainActor @Test func aHugeFileIsNotLoaded() async throws {
    try await inFolder { folder in
        let store = try FieldStore(folder: folder), file = try #require(store.file(FieldID(step: newest))), whole = field()
        try store.save(whole, for: newest)
        func huge(_ url: URL) throws {
            if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: 1 << 30)
            try handle.close()
        }
        func peak() -> Int {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return usage.ru_maxrss
        }
        let before = peak()
        try huge(FieldStore.packedFile(file))
        #expect(FieldStore.read(file, of: .salt)?.isEqual(to: whole) == true)
        try huge(folder.appending(path: "statistics.kept"))
        #expect(KeptNumbers("statistics.kept", in: store).numbers(of: file) { [7] } == [7])
        try huge(file)
        #expect(FieldStore.read(file, of: .salt) == nil)
        #expect(try Conversion(file, of: .salt) == nil)
        #expect(peak() - before < 300_000_000, "\((peak() - before) / 1_000_000) MB")
    }
}

/// What is on the disk is what has to match, not what was meant to be written.
@MainActor @Test func aCopyThatReadsBackWrongIsNotUsed() async throws {
    try await inFolder { folder in
        let store = try FieldStore(folder: folder), file = try #require(store.file(FieldID(step: newest)))
        try store.save(field(1), for: newest)
        func part() throws -> URL { try #require(try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first { $0.lastPathComponent.contains(".sb-") }) }
        // One bit wrong, and another field that is whole in itself.
        for spoil in [{ var bytes = try Data(contentsOf: $0); bytes[5000] ^= 1; try bytes.write(to: $0) },
                      { try #require(FieldStore.pack(field(2))).write(to: $0) }] as [(URL) throws -> Void] {
            let made = try Conversion(file, of: .salt) { if $0 == .written { try spoil(part()) } }
            #expect(made == nil)
            #expect(try names(in: folder) == [newest.fileName])
            #expect(try Data(contentsOf: file) == field(1))
        }
    }
}

/// Other contents in the same file, of the same size, with its date put back to the nanosecond.
@MainActor @Test func aFieldChangedUnderItsOldDateIsReadAgain() async throws {
    try await inFolder { folder in
        let store = try FieldStore(folder: folder), file = try #require(store.file(FieldID(step: newest)))
        try store.save(field(1), for: newest)
        let first = KeptNumbers("statistics.kept", in: store)
        #expect(first.numbers(of: file) { [1] } == [1])
        first.save()
        var old = stat(), new = stat()
        #expect(stat(file.path, &old) == 0)
        let handle = try FileHandle(forWritingTo: file)
        try handle.write(contentsOf: field(2))
        try handle.close()
        #expect(utimensat(AT_FDCWD, file.path, [old.st_atimespec, old.st_mtimespec], 0) == 0 && stat(file.path, &new) == 0)
        #expect(old.st_ino == new.st_ino && old.st_size == new.st_size && old.st_mtimespec.tv_sec == new.st_mtimespec.tv_sec && old.st_mtimespec.tv_nsec == new.st_mtimespec.tv_nsec)
        #expect(KeptNumbers("statistics.kept", in: store).numbers(of: file) { [2] } == [2])
    }
}

/// Another macOS or another build of the app may round differently, so neither takes the other's numbers.
@MainActor @Test func keptNumbersAreForOneBuildOnOneSystem() async throws {
    try await inFolder { folder in
        let store = try FieldStore(folder: folder), file = try #require(store.file(FieldID(step: newest))), app = folder.appending(path: "app")
        try store.save(field(1), for: newest)
        try Data("one".utf8).write(to: app)
        @MainActor func reads(_ maker: [String]?) -> Int {
            let kept = KeptNumbers("statistics.kept", in: store, maker: maker)
            _ = kept.numbers(of: file) { [1] }
            kept.save()
            return kept.reads
        }
        let one = KeptNumbers.maker(system: "26.1", build: app)
        #expect(reads(one) == 1)
        #expect(reads(KeptNumbers.maker(system: "26.1", build: app)) == 0)
        #expect(reads(KeptNumbers.maker(system: "26.2", build: app)) == 1, "another macOS")
        #expect(reads(one) == 1)
        try Data("two".utf8).write(to: app)
        #expect(reads(KeptNumbers.maker(system: "26.1", build: app)) == 1, "another build")
        // Without being told, it is this one on this macOS.
        #expect(reads(nil) == 1)
        #expect(reads(KeptNumbers.maker()) == 0)
    }
}

/// What was being saved when the app was stopped, of the numbers as of the fields. Another copy may be saving one from just now.
@MainActor @Test func leftoverPartsOfKeptNumbersAreCleared() async throws {
    try await inFolder { folder in
        for (name, age) in [("statistics.kept.sb-ad16a09f-V2XuRo", 7200.0), ("home.kept.sb-ad16a09f-LgofrY", 7200), ("home.kept.sb-ad16a09f-abcdef", 10), ("notes.kept.sb-old", 7200), ("home.kept", 7200)] {
            let file = folder.appending(path: name)
            try Data(count: 10).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-age)], ofItemAtPath: file.path)
        }
        _ = try FieldStore(folder: folder, isReadOnly: true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 5)
        _ = try FieldStore(folder: folder)
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: folder.path)) == ["home.kept.sb-ad16a09f-abcdef", "notes.kept.sb-old", "home.kept"])
    }
}

/// The same runs carry on whether the fields at the join were read before or are read on the spot, and a file that changes is read again.
@MainActor @Test func joinsReadBeforehandDecideTheSame() async throws {
    try await inFolder { folder in
        let packed = try #require(FieldStore.pack(field())), made = try FieldStore(folder: folder), older = ForecastRun(dayOf: newest.advanced(by: -8))
        for k in -1...1 { try made.save(field(), for: newest.advanced(by: k), packed: packed) }
        for one in [run, older] { for k in 1...45 { try #require(made.forecast(one)).save(field(), for: newest.advanced(by: k), packed: packed) } }
        @MainActor func both(_ day: ModelStep) async throws -> (ready: [ForecastRun], direct: [ForecastRun], waits: Int) {
            let ready = try FieldStore(folder: folder), direct = try FieldStore(folder: folder)
            await ready.readJoins(after: day)
            let answer = ready.runs(after: day), again = direct.runs(after: day)
            #expect(ready.available == direct.available)
            #expect(direct.waits > 0)
            return (answer, again, ready.waits + ready.forecast(run)!.waits + ready.forecast(older)!.waits)
        }
        for day in [newest, newest.advanced(by: 1)] {
            let (ready, direct, waits) = try await both(day)
            #expect(ready == [run, older] && direct == ready && waits == 0)
        }
        // Spoiled after it was read, and then before.
        let store = try FieldStore(folder: folder), first = FieldID(step: newest.advanced(by: 1), run: run)
        await store.readJoins(after: newest)
        try Data(count: packed.count).write(to: FieldStore.packedFile(try #require(store.file(first))))
        #expect(store.runs(after: newest) == [older])
        #expect(!store.has(first))
        let (ready, direct, waits) = try await both(newest)
        #expect(ready == [older] && direct == ready && waits == 0)
        // Spoiled while it is open.
        let other = FieldID(step: newest.advanced(by: 1), run: older)
        #expect(store.field(other) != nil && store.runs(after: newest) == [older])
        try Data(count: packed.count).write(to: FieldStore.packedFile(try #require(store.file(other))))
        #expect(store.runs(after: newest).isEmpty && !store.has(other))
    }
}

/// Another copy of the app saves the field anew while this one puts the packed copy of the old one in its place.
@MainActor @Test func aFieldSavedByAnotherCopyWhileItIsPackedStays() async throws {
    try await inFolder { folder in
        let one = try FieldStore(folder: folder), other = try FieldStore(folder: folder), file = try #require(one.file(FieldID(step: newest)))
        try one.save(field(1), for: newest)
        // Before and after the packed copy is in its place, as the other copy clears that first.
        #expect(try #require(try Conversion(file, of: .salt)).finish { if $0 == .placed { try other.save(field(2), for: newest) } } == false)
        #expect(try names(in: folder) == [newest.fileName] && FieldStore.read(file, of: .salt)?.isEqual(to: field(2)) == true)
        #expect(try #require(try Conversion(file, of: .salt)).finish { if $0 == .placed { try field(3).write(to: file, options: .atomic) } } == false)
        #expect(try names(in: folder) == [newest.fileName] && FieldStore.read(file, of: .salt)?.isEqual(to: field(3)) == true)
        // Saved packed, or cleared away with its packed copy.
        #expect(try #require(try Conversion(file, of: .salt)).finish { if $0 == .placed { try other.save(field(4), for: newest, packed: FieldStore.pack(field(4))) } })
        #expect(try names(in: folder) == [newest.fileName + "z"] && FieldStore.read(file, of: .salt)?.isEqual(to: field(4)) == true)
    }
}

/// A folder where nothing new can be written, though files can still be deleted.
@MainActor @Test func aFailedSaveLeavesThePackedField() async throws {
    try await inFolder { folder in
        let store = try FieldStore(folder: folder)
        try store.save(field(1), for: newest, packed: FieldStore.pack(field(1)))
        let lock = try Process.run(URL(filePath: "/bin/chmod"), arguments: ["+a", "everyone deny add_file", folder.path])
        lock.waitUntilExit()
        #expect(lock.terminationStatus == 0)
        #expect(throws: (any Error).self) { try store.save(field(2), for: newest) }
        #expect(try names(in: folder) == [newest.fileName + "z"])
        #expect(try FieldStore(folder: folder).field(newest)?.isEqual(to: field(1)) == true)
    }
}

/// Only files are ever cleared away, whatever a folder is called.
@MainActor @Test func aFolderNamedLikeAFieldStays() async throws {
    try await inFolder { folder in
        let mine = folder.appending(path: newest.fileName + "z"), notes = mine.appending(path: "notes.txt")
        try FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: notes)
        let store = try FieldStore(folder: folder)
        try store.save(field(), for: newest)
        #expect(FileManager.default.fileExists(atPath: notes.path) && store.field(newest)?.isEqual(to: field()) == true)
        store.prune(before: newest.advanced(by: 1))
        #expect(FileManager.default.fileExists(atPath: notes.path) && !FileManager.default.fileExists(atPath: folder.appending(path: newest.fileName).path))
    }
}
