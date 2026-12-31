import Foundation
import SaltCore

/// Checked fields on disk, one half-float file per step.
@MainActor
final class FieldStore {
    nonisolated static let fileSize = Int(SALT_CELLS) * 2
    let species: Species
    let folder: URL
    private(set) var available: Set<ModelStep> = []
    private var open: [(step: ModelStep, data: NSData)] = []

    init(species: Species = .salt, folder: URL) throws {
        self.species = species
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey]) {
            guard let step = Self.step(for: url, offset: species.timeOffset),
                  try url.resourceValues(forKeys: [.fileSizeKey]).fileSize == Self.fileSize else { continue }
            available.insert(step)
        }
    }

    static func defaultFolder(_ species: Species) -> URL {
        URL.applicationSupportDirectory.appending(path: "SeaSaltBackground/\(species.folderName)", directoryHint: .isDirectory)
    }

    static func step(for url: URL, offset: Int = ModelStep.seconds / 2) -> ModelStep? {
        guard url.pathExtension == "f16",
              let date = ModelStep.fileFormat.date(from: url.deletingPathExtension().lastPathComponent)
        else { return nil }
        return ModelStep(date: date, offset: offset)
    }

    func save(_ field: Data, for step: ModelStep) throws {
        precondition(field.count == Self.fileSize)
        try field.write(to: folder.appending(path: step.fileName), options: .atomic)
        available.insert(step)
    }

    /// Memory-mapped, and kept open while it is one of the last few used.
    func field(_ step: ModelStep) -> NSData? {
        if let known = open.first(where: { $0.step == step }) { return known.data }
        guard available.contains(step),
              let data = try? NSData(contentsOf: folder.appending(path: step.fileName), options: .alwaysMapped),
              data.length == Self.fileSize else { return nil }
        open.append((step, data))
        if open.count > 6 { open.removeFirst() }
        return data
    }

    func missing(in window: FieldWindow) -> [ModelStep] {
        window.steps.filter { !available.contains($0) }
    }

    func prune(before step: ModelStep) {
        for old in available where old < step {
            try? FileManager.default.removeItem(at: folder.appending(path: old.fileName))
            available.remove(old)
        }
    }

    /// The newest unbroken 17 days on disk, else the 17 days ending at the newest field.
    var bestWindow: FieldWindow? {
        guard let newest = available.max() else { return nil }
        let complete = available.sorted(by: >).lazy.map(FieldWindow.init).first { self.missing(in: $0).isEmpty }
        return complete ?? FieldWindow(newest: newest)
    }
}
