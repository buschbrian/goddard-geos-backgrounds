import Foundation
import SaltCore

/// Statistics for each stored field, computed once in the background.
@MainActor
final class StatsCache {
    private let store: FieldStore
    private let queue = DispatchQueue(label: "sea-salt.statistics", qos: .utility)
    private var asked: Set<ModelStep> = []
    private var last: (window: FieldWindow, stored: Int)?
    private(set) var values: [ModelStep: SaltStats] = [:]
    private(set) var revision = 0

    init(store: FieldStore) { self.store = store }

    nonisolated static func compute(_ file: URL, above level: Float) -> SaltStats? {
        guard let data = try? NSData(contentsOf: file, options: .alwaysMapped), data.length == FieldStore.fileSize else { return nil }
        var stats = SaltStats()
        salt_stats_above(data.bytes.assumingMemoryBound(to: UInt16.self), level, &stats)
        return stats
    }

    func prepare(_ window: FieldWindow) {
        guard last?.window != window || last?.stored != store.available.count else { return }
        last = (window, store.available.count)
        for step in window.steps where store.available.contains(step) && !asked.contains(step) {
            asked.insert(step)
            let file = store.folder.appending(path: step.fileName), level = store.species.shareLevel
            queue.async {
                let stats = autoreleasepool { Self.compute(file, above: level) }
                DispatchQueue.main.async { MainActor.assumeIsolated { self.keep(stats, for: step) } }
            }
        }
    }

    /// For stills, which cannot wait.
    func computeNow(_ window: FieldWindow) {
        for step in window.steps where store.available.contains(step) {
            asked.insert(step)
            keep(Self.compute(store.folder.appending(path: step.fileName), above: store.species.shareLevel), for: step)
        }
    }

    private func keep(_ stats: SaltStats?, for step: ModelStep) {
        guard let stats else { return }
        values[step] = stats
        revision += 1
    }
}
