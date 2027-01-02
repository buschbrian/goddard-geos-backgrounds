import Foundation
import SaltCore

/// Statistics for each stored field, computed once in the background and kept for the next start.
@MainActor
final class StatsCache {
    private let store: FieldStore
    private let queue = DispatchQueue(label: "sea-salt.statistics", qos: .utility)
    private var asked: Set<FieldID> = []
    private var last: (window: FieldWindow, stored: Int)?
    /// Analysis only. Forecast fields are kept apart, so they cannot reach the 30-day numbers.
    private(set) var values: [ModelStep: SaltStats] = [:]
    private var forecasts: [FieldID: SaltStats] = [:]
    /// The files each was read from.
    private var sources: [FieldID: [FileStamp?]] = [:]
    private(set) var revision = 0
    /// Called when everything asked for is worked out, as a paused picture draws no more frames of its own.
    var onFinish: () -> Void = {}
    private var waiting = 0

    let kept: KeptNumbers

    init(store: FieldStore) {
        self.store = store
        kept = KeptNumbers("statistics.kept", in: store)
    }

    /// The field is no longer here. What comes in its place is read again.
    func forget(_ id: FieldID) {
        (last, forecasts[id], sources[id]) = (nil, nil, nil)
        if id.run == nil { values[id.step] = nil }
        asked.remove(id)
        revision += 1
    }

    /// The field comes from these files now. Numbers from others stay until the new ones are here.
    func check(_ id: FieldID, against source: [FileStamp?]) {
        guard let known = sources[id], known != source else { return }
        (last, sources[id]) = (nil, nil)
        asked.remove(id)
    }

    nonisolated static func compute(_ file: URL, of species: Species) -> SaltStats? {
        guard let data = FieldStore.read(file, of: species) else { return nil }
        var stats = SaltStats()
        salt_stats_within(data.bytes.assumingMemoryBound(to: UInt16.self), species.shareLevel, species.countedLatitude, &stats)
        return stats
    }

    func value(_ id: FieldID) -> SaltStats? { id.run == nil ? values[id.step] : forecasts[id] }

    private func fields(in window: FieldWindow) -> [FieldID] { window.steps.map(window.id) + window.forecast }

    func prepare(_ window: FieldWindow) {
        let stored = store.available.count + (window.run.flatMap(store.forecast)?.available.count ?? 0)
        guard last?.window != window || last?.stored != stored else { return }
        last = (window, stored)
        for id in fields(in: window) where store.has(id) && !asked.contains(id) {
            guard let file = store.file(id) else { continue }
            asked.insert(id)
            waiting += 1
            let species = store.species
            queue.async { [kept] in
                let source = KeptNumbers.stamp(file), stats = autoreleasepool { kept.numbers(of: file) { Self.compute(file, of: species)?.bits } }.map(SaltStats.init(bits:))
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    self.keep(stats, for: id, from: source)
                    self.waiting -= 1
                    if self.waiting == 0 {
                        self.queue.async { self.kept.save() }
                        self.onFinish()
                    }
                } }
            }
        }
    }

    /// For stills, which cannot wait.
    func computeNow(_ window: FieldWindow) {
        for id in fields(in: window) where store.has(id) {
            asked.insert(id)
            keep(store.file(id).flatMap { Self.compute($0, of: store.species) }, for: id)
        }
    }

    private func keep(_ stats: SaltStats?, for id: FieldID, from source: [FileStamp?]? = nil) {
        // A field lost while it was being read is no longer asked for.
        guard asked.contains(id) else { return }
        // Gone or damaged, it is given up here and worked out when it has been downloaded again.
        guard let stats else {
            asked.remove(id)
            last = nil
            store.recheck(id)
            return
        }
        if id.run == nil { values[id.step] = stats } else { forecasts[id] = stats }
        sources[id] = source
        revision += 1
    }
}

extension SaltStats {
    var bits: [UInt32] { [mean, max, maxLatitude, maxLongitude, shareAbove].map(\.bitPattern) }
    init(bits: [UInt32]) {
        let all = bits.map(Float.init(bitPattern:))
        self.init(mean: all[0], max: all[1], maxLatitude: all[2], maxLongitude: all[3], shareAbove: all[4])
    }
}
