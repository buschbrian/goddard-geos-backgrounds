import Foundation
import os
import SaltCore

/// Never changed after creation, so it can cross threads.
struct Frozen: @unchecked Sendable { let data: NSData }

/// Movement between neighboring fields, worked out off the main thread before it is needed.
@MainActor
final class MotionCache {
    private let store: FieldStore
    private var ready: [(pair: FieldPair, motion: NSData)] = []
    private var working: [FieldPair: Task<Void, Never>] = [:]

    init(store: FieldStore) { self.store = store }

    /// Movement across this pair, if it is ready.
    subscript(pair: FieldPair) -> NSData? { ready.first { $0.pair == pair }?.motion }

    func prepare(_ pairs: [FieldPair]) {
        for pair in pairs where self[pair] == nil && working[pair] == nil {
            guard let a = store.prepare(pair.a), let b = store.prepare(pair.b) else { continue }
            let layer = store.species.core
            working[pair] = Task {
                let motion = await Task.detached(priority: .utility) { Self.compute(layer, a, b) }.value
                [pair.a, pair.b].forEach(store.settle)
                // Nil if the layer left the screen meanwhile.
                if working.removeValue(forKey: pair) != nil, let motion { keep(pair, motion.data) }
            }
        }
    }

    var isPreparing: Bool { !working.isEmpty }
    func isPreparing(_ pairs: [FieldPair]) -> Bool { pairs.contains { working[$0] != nil } }

    /// Returns once everything asked for has been worked out.
    func prepared() async {
        for task in Array(working.values) { await task.value }
    }

    /// Works it out on the spot if it is not ready. Nil only where a field is missing.
    func now(_ pair: FieldPair) -> NSData? {
        if let known = self[pair] { return known }
        guard let a = store.field(pair.a), let b = store.field(pair.b) else { return nil }
        let motion = Self.compute(store.species.core, a, b)
        keep(pair, motion)
        return motion
    }

    /// Works out whatever is not ready, all at once, so that two layers do not wait twice as long as one.
    static func fill(_ needs: [(cache: MotionCache, pair: FieldPair)]) {
        let jobs = needs.compactMap { need -> (cache: MotionCache, pair: FieldPair, work: Work)? in
            let store = need.cache.store
            guard need.cache[need.pair] == nil, let a = store.field(need.pair.a), let b = store.field(need.pair.b) else { return nil }
            return (need.cache, need.pair, Work(layer: store.species.core, from: Frozen(data: a), to: Frozen(data: b)))
        }
        for (job, motion) in zip(jobs, compute(jobs.map(\.work))) { job.cache.keep(job.pair, motion.data) }
    }

    /// A layer that is not on screen needs none.
    func clear() { (ready, working) = ([], [:]) }

    private func keep(_ pair: FieldPair, _ motion: NSData) {
        guard self[pair] == nil else { return }
        ready.append((pair, motion))
        if ready.count > 8 { ready.removeFirst() }
    }

    struct Work: Sendable { let layer: SaltLayer, from: Frozen, to: Frozen }

    nonisolated private static func compute(_ work: [Work]) -> [Frozen] {
        let done = OSAllocatedUnfairLock(initialState: [Int: Frozen]())
        DispatchQueue.concurrentPerform(iterations: work.count) { i in
            let motion = Frozen(data: compute(work[i].layer, work[i].from.data, work[i].to.data))
            done.withLock { $0[i] = motion }
        }
        return done.withLock { done in work.indices.map { done[$0]! } }
    }

    nonisolated private static func compute(_ layer: SaltLayer, _ a: Opening, _ b: Opening) -> Frozen? {
        guard let a = a.wait(), let b = b.wait() else { return nil }
        return Frozen(data: compute(layer, a, b))
    }

    nonisolated static func compute(_ layer: SaltLayer, _ a: NSData, _ b: NSData) -> NSData {
        let out = NSMutableData(length: Int(SALT_MOTION_VALUES) * 2)!
        salt_motion(layer, a.bytes.assumingMemoryBound(to: UInt16.self), b.bytes.assumingMemoryBound(to: UInt16.self),
                    out.mutableBytes.assumingMemoryBound(to: UInt16.self))
        return out
    }
}
