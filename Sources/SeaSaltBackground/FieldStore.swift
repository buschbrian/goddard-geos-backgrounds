import Foundation
import SaltCore

/// A field on its way from disk, read and checked on another thread.
final class Opening: @unchecked Sendable {
    private let done = DispatchGroup()
    private var data: NSData?
    private var stamp: [FileStamp?] = []

    init(_ file: URL, of species: Species) {
        DispatchQueue.global(qos: .userInitiated).async(group: done) { [self] in
            stamp = KeptNumbers.stamp(file)
            data = autoreleasepool { FieldStore.read(file, of: species) }
        }
    }
    /// One that is open already.
    init(_ data: NSData) { self.data = data }

    var isDone: Bool { done.wait(timeout: .now()) == .success }
    /// Nil if it is gone or damaged.
    func wait() -> NSData? {
        done.wait()
        return data
    }
    /// Which files it was read from, as they were just before.
    func source() -> [FileStamp?] {
        done.wait()
        return stamp
    }
}

/// Checked fields on disk, one file per step: half floats as they are, or the same packed by salt_pack in a file whose name ends in z.
/// A field is always named by its plain file, whichever of the two is there.
@MainActor
final class FieldStore {
    nonisolated static let fileSize = Int(SALT_CELLS) * 2
    let species: Species
    let folder: URL
    private(set) var available: Set<ModelStep> = []
    private var forecasts: [ForecastRun: FieldStore] = [:]
    private var open: [(step: ModelStep, data: NSData)] = []
    private var opening: [ModelStep: Opening] = [:]
    /// The files of fields that have been read and were whole.
    private var sound: [ModelStep: [FileStamp?]] = [:]
    /// How often the main thread had to wait for a field to be read.
    private(set) var waits = 0
    /// Told of a field that was here and is gone or damaged, so that nothing worked out from it stays.
    var onLoss: (FieldID) -> Void = { _ in }
    /// Told which files a field was just read from or saved to, so that numbers from other files are worked out again.
    var onRead: (FieldID, [FileStamp?]) -> Void = { _, _ in }
    /// For pictures of someone's own folder: nothing in it is made, changed or deleted.
    let isReadOnly: Bool

    init(species: Species = .salt, folder: URL, isReadOnly: Bool = false) throws {
        self.species = species
        self.folder = folder
        self.isReadOnly = isReadOnly
        if !isReadOnly { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        // A folder that is not there has no fields, and looking does not make one.
        if isReadOnly, !FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) { return }
        for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey]) {
            // What was being saved when the app was stopped. Another copy of the app may be saving one from just now.
            if !isReadOnly, url.lastPathComponent.contains(/^(\d{8}_\d{4}\.f16z?|(statistics|home)\.kept)\.sb-/),
               let about = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)), about[.type] as? FileAttributeType == .typeRegular,
               let date = about[.modificationDate] as? Date, date.timeIntervalSinceNow < -3600 {
                try? FileManager.default.removeItem(at: url)
            }
            let isPacked = url.pathExtension == "f16z"
            guard let step = Self.step(for: isPacked ? url.deletingPathExtension().appendingPathExtension("f16") : url, offset: species.timeOffset),
                  let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  isPacked ? (Int(SALT_PACKED_HEADER) + 1..<Self.fileSize).contains(size) : size == Self.fileSize else { continue }
            available.insert(step)
        }
    }

    static func defaultFolder(_ species: Species) -> URL {
        URL.applicationSupportDirectory.appending(path: "SeaSaltBackground/\(species.folderName)", directoryHint: .isDirectory)
    }

    /// Each run is a store of its own, in its own folder, so a forecast can never replace an analysis.
    func forecast(_ run: ForecastRun) -> FieldStore? {
        if let known = forecasts[run] { return known }
        let store = try? FieldStore(species: species, folder: runsFolder.appending(path: run.name), isReadOnly: isReadOnly)
        store?.onLoss = { [weak self] in self?.onLoss(FieldID(step: $0.step, run: run)) }
        store?.onRead = { [weak self] in self?.onRead(FieldID(step: $0.step, run: run), $1) }
        forecasts[run] = store
        return store
    }

    private var runsFolder: URL { folder.appending(path: "forecast", directoryHint: .isDirectory) }

    private var runs: [ForecastRun] {
        ((try? FileManager.default.contentsOfDirectory(atPath: runsFolder.path(percentEncoded: false))) ?? []).compactMap(ForecastRun.init(name:))
    }

    private func holder(of id: FieldID) -> FieldStore? { id.run.map(forecast) ?? self }
    func file(_ id: FieldID) -> URL? { holder(of: id)?.folder.appending(path: id.step.fileName) }
    func field(_ id: FieldID) -> NSData? { holder(of: id)?.field(id.step) }
    func has(_ id: FieldID) -> Bool { holder(of: id)?.available.contains(id.step) ?? false }

    /// The window with the newest run that carries on from it. Without one that meets the analysis, there is no forecast.
    func withForecast(_ window: FieldWindow) -> FieldWindow {
        FieldWindow(newest: window.newest, run: runs(after: window.newest).first)
    }

    /// Every run that carries on from this analysis field, newest first. It reads the two fields of a join only if readJoins has not.
    func runs(after newest: ModelStep) -> [ForecastRun] { joins(after: newest).filter { $0.fields.allSatisfy(isSound) }.map(\.run) }

    /// The runs that have the fields to carry on from this one, and the two fields where each would.
    private func joins(after newest: ModelStep) -> [(run: ForecastRun, fields: [FieldID])] {
        guard species.hasForecast else { return [] }
        return runs.sorted(by: >).compactMap { run in
            let window = FieldWindow(newest: newest, run: run), fields = [window.id(newest), window.forecast[0]]
            return run.first <= newest.advanced(by: 1) && fields.allSatisfy(has)
                && window.forecast.filter { !has($0) }.count <= Track.holesAllowed ? (run, fields) : nil
        }
    }

    /// Read before and the same file since.
    private func isKnown(_ id: FieldID) -> Bool {
        guard let store = holder(of: id), let known = store.sound[id.step] else { return false }
        return known == KeptNumbers.stamp(store.folder.appending(path: id.step.fileName))
    }
    private func isSound(_ id: FieldID) -> Bool {
        if isKnown(id) { return true }
        guard let store = holder(of: id) else { return false }
        // What is open may be from before the file changed.
        store.open.removeAll { $0.step == id.step }
        if let reading = store.opening[id.step], reading.source() != KeptNumbers.stamp(store.folder.appending(path: id.step.fileName)) { store.opening[id.step] = nil }
        return store.field(id.step) != nil
    }

    /// Reads on another thread what runs(after:) needs to know, so that it does not wait for it. A damaged field is given up here as it is there.
    func readJoins(after newest: ModelStep) async {
        for id in Set(joins(after: newest).flatMap(\.fields)) where !isKnown(id) {
            guard let store = holder(of: id) else { continue }
            let file = store.folder.appending(path: id.step.fileName), species = species
            let (isWhole, stamp) = await Task.detached(priority: .utility) { () -> (Bool, [FileStamp?]) in
                let stamp = KeptNumbers.stamp(file)
                return (autoreleasepool { Self.read(file, of: species) != nil }, stamp)
            }.value
            if isWhole {
                store.sound[id.step] = stamp
            } else if stamp == KeptNumbers.stamp(file), store.open.allSatisfy({ $0.step != id.step }), store.available.contains(id.step) {
                store.giveUp(id.step)
            }
        }
    }

    private func giveUp(_ step: ModelStep) {
        available.remove(step)
        sound[step] = nil
        onLoss(FieldID(step: step))
    }

    /// Clears runs older than the one shown, runs that end too soon to be shown again, and hours that have an analysis.
    func pruneForecasts(for window: FieldWindow) {
        guard !isReadOnly else { return }
        for run in runs {
            if run < window.run ?? run || run.first < window.newest.advanced(by: -FieldWindow.forecastCount) {
                try? FileManager.default.removeItem(at: runsFolder.appending(path: run.name))
                forecasts[run] = nil
            } else {
                forecast(run)?.prune(before: window.newest.advanced(by: 1))
            }
        }
    }

    /// While the loop cannot restart, only the runs in use and the two newest stay. Two, because a layer shown beside this one may be a run behind.
    func pruneForecasts(keeping used: [ForecastRun]) {
        guard !isReadOnly else { return }
        for run in runs.sorted(by: >).dropFirst(2) where !used.contains(run) {
            try? FileManager.default.removeItem(at: runsFolder.appending(path: run.name))
            forecasts[run] = nil
        }
    }

    nonisolated static func step(for url: URL, offset: Int = ModelStep.seconds / 2) -> ModelStep? {
        // Not with DateFormatter, which takes most of the app's start for the names of every field.
        let name = url.lastPathComponent
        var time = tm()
        guard name.utf8.count == 17, name.hasSuffix(".f16"), strptime(name, "%Y%m%d_%H%M", &time) != nil else { return nil }
        let step = ModelStep(date: Date(timeIntervalSince1970: Double(timegm(&time))), offset: offset)
        return step?.fileName == name ? step : nil
    }

    /// With packed, from pack, that is what is written.
    func save(_ field: Data, for step: ModelStep, packed: Data? = nil) throws {
        precondition(field.count == Self.fileSize)
        let file = folder.appending(path: step.fileName), small = Self.packedFile(file)
        if let packed {
            let old = FileStamp(file)
            try packed.write(to: small, options: .atomic)
            // Another copy of the app may have saved one meanwhile.
            if FileStamp(file) == old { Self.remove(file) }
        } else {
            // Whole on disk under another name before the packed file goes, which goes first because it is read before a plain one.
            let part = folder.appending(path: step.fileName + ".sb-" + UUID().uuidString)
            do {
                try field.write(to: part, options: .withoutOverwriting)
                Self.remove(small)
                guard rename(part.path(percentEncoded: false), file.path(percentEncoded: false)) == 0 else { throw CocoaError(.fileWriteUnknown) }
            } catch {
                Self.remove(part)
                throw error
            }
        }
        available.insert(step)
        open.removeAll { $0.step == step }
        opening[step] = nil
        onRead(FieldID(step: step), KeptNumbers.stamp(file))
    }

    /// A file only. A folder by that name stays, with what is in it.
    nonisolated static func remove(_ file: URL) { unlink(file.path(percentEncoded: false)) }

    /// Kept open while it is one of the last few used. One that is gone or damaged is given up here, so that it is downloaded again.
    /// Read on another thread. It waits for that only if nothing asked for the field in time.
    func field(_ step: ModelStep) -> NSData? {
        if let known = open.first(where: { $0.step == step }) { return known.data }
        guard available.contains(step) else { return nil }
        let reading = opening.removeValue(forKey: step) ?? Opening(folder.appending(path: step.fileName), of: species)
        if !reading.isDone { waits += 1 }
        guard let data = reading.wait() else {
            giveUp(step)
            return nil
        }
        sound[step] = reading.source()
        onRead(FieldID(step: step), reading.source())
        open.append((step, data))
        // Around one place in the loop, and the start of the next loop.
        if open.count > 10 { open.removeFirst() }
        return data
    }

    /// Begins to read a field before it is needed. Say settle once it is done.
    func prepare(_ id: FieldID) -> Opening? {
        guard let store = holder(of: id), store.available.contains(id.step) else { return nil }
        if let known = store.open.first(where: { $0.step == id.step }) { return Opening(known.data) }
        let reading = store.opening[id.step] ?? Opening(store.folder.appending(path: id.step.fileName), of: species)
        store.opening[id.step] = reading
        return reading
    }
    /// Keeps a field open that has been read, or gives it up if it could not be.
    func settle(_ id: FieldID) {
        guard let store = holder(of: id), store.opening[id.step]?.isDone == true else { return }
        _ = store.field(id.step)
    }

    /// Lets go of every open field but these. A packed one takes its full size in memory.
    func keepOpen(_ ids: Set<FieldID>) {
        open.removeAll { !ids.contains(FieldID(step: $0.step)) }
        opening = opening.filter { ids.contains(FieldID(step: $0.key)) }
        for (run, store) in forecasts { store.keepOpen(Set(ids.filter { $0.run == run }.map { FieldID(step: $0.step) })) }
    }

    nonisolated static func packedFile(_ file: URL) -> URL { file.deletingLastPathComponent().appending(path: file.lastPathComponent + "z") }

    /// A whole field with values the layer can have, from the packed file or the plain one. Nil if neither is there and sound. Any thread may call it.
    nonisolated static func read(_ file: URL, of species: Species) -> NSData? {
        // One is always smaller than the plain field, so a larger file is not one and is not loaded.
        func packed() -> NSData? {
            let small = packedFile(file)
            guard let size = FileStamp(small)?.size, size < fileSize, let handle = try? FileHandle(forReadingFrom: small) else { return nil }
            defer { try? handle.close() }
            return (try? handle.read(upToCount: fileSize)).flatMap(unpack)
        }
        func plain() -> NSData? { (try? NSData(contentsOf: file, options: .alwaysMapped)).flatMap { $0.length == fileSize ? $0 : nil } }
        // While a field is being compressed the packed file comes before the plain one goes, so the last look cannot miss both.
        for look in [packed, plain, packed] { if let data = look(), isValid(data, of: species) { return data } }
        return nil
    }

    nonisolated static func unpack(_ packed: Data) -> NSData? {
        let out = NSMutableData(length: fileSize)!
        return packed.withUnsafeBytes { salt_unpack($0.bindMemory(to: UInt8.self).baseAddress, $0.count, out.mutableBytes.assumingMemoryBound(to: UInt16.self)) } ? out : nil
    }

    /// The same field in less room, unpacked again and compared with this one. Nil if that is no smaller. Any thread may call it.
    nonisolated static func pack(_ field: Data) -> Data? {
        precondition(field.count == fileSize)
        var packed = Data(count: fileSize - 1)
        let length = packed.withUnsafeMutableBytes { out in
            field.withUnsafeBytes { salt_pack($0.bindMemory(to: UInt16.self).baseAddress, out.bindMemory(to: UInt8.self).baseAddress, out.count) }
        }
        packed.count = length
        return length > 0 && unpack(packed)?.isEqual(to: field) == true ? packed : nil
    }

    /// Looks at the file again after something else could not read it, and gives the field up if it is gone or damaged, though it may still be open here.
    func recheck(_ id: FieldID) {
        guard let store = holder(of: id) else { return }
        store.open.removeAll { $0.step == id.step }
        store.opening[id.step] = nil
        _ = store.field(id.step)
    }

    nonisolated static func isValid(_ data: NSData, of species: Species) -> Bool { salt_field_is_valid(species.core, data.bytes.assumingMemoryBound(to: UInt16.self)) }

    /// Leaves out fields far newer than any NASA has, which only a wrong file name can give. They stay on disk.
    func ignore(after newest: ModelStep) { available = available.filter { $0 <= newest } }

    /// When this layer was last on screen. One without the mark yet counts from now.
    var lastShown: Date {
        let file = folder.appending(path: Self.shownMark)
        if let date = try? FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))[.modificationDate] as? Date { return date }
        markShown()
        return .now
    }
    /// Chosen at some time, even if nothing of it is here yet.
    var wasShown: Bool { FileManager.default.fileExists(atPath: folder.appending(path: Self.shownMark).path(percentEncoded: false)) }
    func markShown() { if !isReadOnly { try? Data().write(to: folder.appending(path: Self.shownMark)) } }
    private static let shownMark = "last-shown"

    func missing(in window: FieldWindow) -> [ModelStep] {
        window.steps.filter { !available.contains($0) }
    }

    func prune(before step: ModelStep, except shown: FieldWindow? = nil) {
        guard !isReadOnly else { return }
        for old in available where old < step && !(shown.map { ($0.oldest...$0.newest).contains(old) } ?? false) {
            let file = folder.appending(path: old.fileName)
            for one in [file, Self.packedFile(file)] { Self.remove(one) }
            available.remove(old)
            sound[old] = nil
        }
    }

    /// The newest unbroken 30 days on disk, else the 30 days ending at the newest field.
    var bestWindow: FieldWindow? {
        guard let newest = available.max() else { return nil }
        let complete = available.sorted(by: >).lazy.map { FieldWindow(newest: $0) }.first { self.missing(in: $0).isEmpty }
        return complete ?? FieldWindow(newest: newest)
    }
}
