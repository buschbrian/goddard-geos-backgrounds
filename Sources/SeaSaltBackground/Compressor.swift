import Foundation

/// A plain field with a packed copy beside it that reads the same, ready to take its place.
struct Conversion {
    /// What has been done. The app may be stopped after any of these, and the field is there to read.
    enum Step: CaseIterable { case written, checked, placed, removed }
    let plain: URL
    private let part: URL, stamp: FileStamp

    /// Nil for a field that is damaged or would be no smaller, which stays as it is. Throws if the copy cannot be written. Any thread may call it.
    init?(_ plain: URL, of species: Species, after: (Step) throws -> Void = { _ in }) throws {
        guard let stamp = FileStamp(plain), stamp.size == FieldStore.fileSize, let field = try? Data(contentsOf: plain), field.count == FieldStore.fileSize,
              FieldStore.isValid(field as NSData, of: species), let packed = FieldStore.pack(field) else { return nil }
        // A name that FieldStore clears away if the app is stopped.
        part = plain.deletingLastPathComponent().appending(path: plain.lastPathComponent + "z.sb-" + UUID().uuidString)
        (self.plain, self.stamp) = (plain, stamp)
        do {
            try packed.write(to: part, options: .withoutOverwriting)
            // On the disk itself before the plain file goes, in case the power does.
            let handle = try FileHandle(forUpdating: part)
            defer { try? handle.close() }
            guard fcntl(handle.fileDescriptor, F_FULLFSYNC) == 0 || fsync(handle.fileDescriptor) == 0 else { throw CocoaError(.fileWriteUnknown) }
        } catch {
            try? FileManager.default.removeItem(at: part)
            throw error
        }
        try after(.written)
        guard let copy = try? Data(contentsOf: part), FieldStore.unpack(copy)?.isEqual(to: field) == true else {
            try? FileManager.default.removeItem(at: part)
            return nil
        }
        try after(.checked)
    }

    /// On the main thread, as everything else that changes a layer's folder. False, and nothing changes, if the plain file is no longer the one that was read.
    @MainActor func finish(after: (Step) throws -> Void = { _ in }) throws -> Bool {
        let place = FieldStore.packedFile(plain)
        guard FileStamp(plain) == stamp, rename(part.path(percentEncoded: false), place.path(percentEncoded: false)) == 0 else {
            try? FileManager.default.removeItem(at: part)
            return false
        }
        try after(.placed)
        // Another copy of the app may have saved this field anew since. Then that one stays, and the copy of the old one goes.
        let now = FileStamp(plain)
        if now == stamp {
            try FileManager.default.removeItem(at: plain)
        } else if now != nil {
            FieldStore.remove(place)
            return false
        }
        try after(.removed)
        return true
    }
}

/// Packs the stored fields of every layer behind everything else, one at a time. Turned off, it stops, and what is packed stays so.
@MainActor
final class Compressor {
    private let folders: [(species: Species, folder: URL)]
    private var task: Task<Void, Never>?
    private(set) var progress: (done: Int, all: Int)?
    /// Bytes that packed fields save now.
    private(set) var saved = 0
    var onChange: () -> Void = {}
    /// Tests look on from here, where the work is done.
    var after: @Sendable (Conversion.Step) -> Void = { _ in }

    init(_ folders: [(species: Species, folder: URL)]) { self.folders = folders }

    func start() {
        guard task == nil else { return }
        task = Task { await run() }
    }
    /// Returns once the field in hand is done.
    func stop() async {
        task?.cancel()
        await task?.value
    }

    /// Counts again what is saved.
    func count() async {
        let folders = folders.map(\.folder)
        saved = await Task.detached(priority: .utility) {
            folders.flatMap { Self.files(in: $0, endingIn: "f16z") }.reduce(0) { $0 + FieldStore.fileSize - ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? FieldStore.fileSize) }
        }.value
        onChange()
    }

    /// Forecasts included.
    nonisolated private static func files(in folder: URL, endingIn ending: String) -> [URL] {
        (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == ending }
    }

    /// Not a task, because a task is raised to the priority of whoever waits for it.
    nonisolated private static let queue = DispatchQueue(label: "sea-salt.compress", qos: .background)
    nonisolated private static func behind<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { done in
            queue.async(qos: .background, flags: .enforceQoS) { done.resume(with: Result { try autoreleasepool(invoking: work) }) }
        }
    }

    private func run() async {
        defer { (task, progress) = (nil, nil); onChange() }
        let folders = folders, after = after
        let files = (try? await Self.behind {
            folders.flatMap { species, folder in Self.files(in: folder, endingIn: "f16").filter { FieldStore.step(for: $0, offset: species.timeOffset) != nil }.map { (species, $0) } }
        }) ?? []
        for (i, (species, file)) in files.enumerated() {
            guard !Task.isCancelled else { break }
            progress = (i, files.count)
            if i % 10 == 0 { onChange() }
            do {
                _ = try await Self.behind { try Conversion(file, of: species, after: after) }?.finish()
            } catch {
                // Cleared away meanwhile, which is no reason to stop.
                guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { continue }
                NSLog("Compressing stopped: %@", String(describing: error))
                break
            }
        }
        await count()
    }
}
