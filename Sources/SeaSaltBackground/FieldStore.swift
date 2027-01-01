import Foundation
import SaltCore

/// Checked fields on disk, one half-float file per step.
@MainActor
final class FieldStore {
    nonisolated static let fileSize = Int(SALT_CELLS) * 2
    let species: Species
    let folder: URL
    private(set) var available: Set<ModelStep> = []
    private var forecasts: [ForecastRun: FieldStore] = [:]
    private var open: [(step: ModelStep, data: NSData)] = []
    /// Told of a field that was here and is gone or damaged, so that nothing worked out from it stays.
    var onLoss: (FieldID) -> Void = { _ in }
    /// For pictures of someone's own folder: nothing in it is made, changed or deleted.
    private let isReadOnly: Bool

    init(species: Species = .salt, folder: URL, isReadOnly: Bool = false) throws {
        self.species = species
        self.folder = folder
        self.isReadOnly = isReadOnly
        if !isReadOnly { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        // A folder that is not there has no fields, and looking does not make one.
        if isReadOnly, !FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) { return }
        for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey]) {
            // What was being saved when the app was stopped. Another copy of the app may be saving one from just now.
            if !isReadOnly, url.lastPathComponent.contains(/^\d{8}_\d{4}\.f16\.sb-/),
               let about = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)), about[.type] as? FileAttributeType == .typeRegular,
               let date = about[.modificationDate] as? Date, date.timeIntervalSinceNow < -3600 {
                try? FileManager.default.removeItem(at: url)
            }
            guard let step = Self.step(for: url, offset: species.timeOffset),
                  try url.resourceValues(forKeys: [.fileSizeKey]).fileSize == Self.fileSize else { continue }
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

    /// Every run that carries on from this analysis field, newest first.
    func runs(after newest: ModelStep) -> [ForecastRun] {
        guard species.hasForecast else { return [] }
        return runs.sorted(by: >).filter { run in
            let window = FieldWindow(newest: newest, run: run)
            return run.first <= newest.advanced(by: 1) && has(window.id(newest)) && has(window.forecast[0])
                && window.forecast.filter { !has($0) }.count <= Track.holesAllowed
                && field(window.id(newest)) != nil && field(window.forecast[0]) != nil
        }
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

    static func step(for url: URL, offset: Int = ModelStep.seconds / 2) -> ModelStep? {
        // Not with DateFormatter, which takes most of the app's start for the names of every field.
        let name = url.lastPathComponent
        var time = tm()
        guard name.utf8.count == 17, name.hasSuffix(".f16"), strptime(name, "%Y%m%d_%H%M", &time) != nil else { return nil }
        let step = ModelStep(date: Date(timeIntervalSince1970: Double(timegm(&time))), offset: offset)
        return step?.fileName == name ? step : nil
    }

    func save(_ field: Data, for step: ModelStep) throws {
        precondition(field.count == Self.fileSize)
        try field.write(to: folder.appending(path: step.fileName), options: .atomic)
        available.insert(step)
        open.removeAll { $0.step == step }
    }

    /// Memory-mapped, and kept open while it is one of the last few used. One that is gone or damaged is given up here, so that it is downloaded again.
    func field(_ step: ModelStep) -> NSData? {
        if let known = open.first(where: { $0.step == step }) { return known.data }
        guard available.contains(step) else { return nil }
        guard let data = try? NSData(contentsOf: folder.appending(path: step.fileName), options: .alwaysMapped),
              data.length == Self.fileSize, Self.isValid(data, of: species) else {
            available.remove(step)
            onLoss(FieldID(step: step))
            return nil
        }
        open.append((step, data))
        if open.count > 6 { open.removeFirst() }
        return data
    }

    /// Looks at the file again after something else could not read it, and gives the field up if it is gone or damaged, though it may still be open here.
    func recheck(_ id: FieldID) {
        guard let store = holder(of: id) else { return }
        store.open.removeAll { $0.step == id.step }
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
            try? FileManager.default.removeItem(at: folder.appending(path: old.fileName))
            available.remove(old)
        }
    }

    /// The newest unbroken 30 days on disk, else the 30 days ending at the newest field.
    var bestWindow: FieldWindow? {
        guard let newest = available.max() else { return nil }
        let complete = available.sorted(by: >).lazy.map { FieldWindow(newest: $0) }.first { self.missing(in: $0).isEmpty }
        return complete ?? FieldWindow(newest: newest)
    }
}
