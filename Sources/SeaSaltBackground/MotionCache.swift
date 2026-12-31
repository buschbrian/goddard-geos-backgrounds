import Foundation
import os
import SaltCore

/// Never changed after creation, so it can cross threads.
struct Frozen: @unchecked Sendable { let data: NSData }

/// Movement between neighboring fields, worked out off the main thread before it is needed.
@MainActor
final class MotionCache {
    private let store: FieldStore
    private var ready: [(step: ModelStep, motion: NSData)] = []
    private var working: Set<ModelStep> = []

    init(store: FieldStore) { self.store = store }

    /// Movement from this step to the next one, if it is ready.
    subscript(step: ModelStep) -> NSData? { ready.first { $0.step == step }?.motion }

    func prepare(_ steps: [ModelStep]) {
        for step in steps where self[step] == nil && !working.contains(step) {
            guard let a = store.field(step), let b = store.field(step.advanced(by: 1)) else { continue }
            working.insert(step)
            let layer = store.species.core, from = Frozen(data: a), to = Frozen(data: b)
            Task {
                let motion = await Task.detached(priority: .utility) { Frozen(data: Self.compute(layer, from.data, to.data)) }.value
                working.remove(step)
                keep(step, motion.data)
            }
        }
    }

    /// Works it out on the spot if it is not ready. Nil only where a field is missing.
    func now(_ step: ModelStep) -> NSData? {
        if let known = self[step] { return known }
        guard let a = store.field(step), let b = store.field(step.advanced(by: 1)) else { return nil }
        let motion = Self.compute(store.species.core, a, b)
        keep(step, motion)
        return motion
    }

    /// Works out whatever is not ready, all at once, so that two layers do not wait twice as long as one.
    static func fill(_ needs: [(cache: MotionCache, step: ModelStep)]) {
        let jobs = needs.compactMap { need -> (cache: MotionCache, step: ModelStep, work: Work)? in
            guard need.cache[need.step] == nil, let a = need.cache.store.field(need.step),
                  let b = need.cache.store.field(need.step.advanced(by: 1)) else { return nil }
            return (need.cache, need.step, Work(layer: need.cache.store.species.core, from: Frozen(data: a), to: Frozen(data: b)))
        }
        for (job, motion) in zip(jobs, compute(jobs.map(\.work))) { job.cache.keep(job.step, motion.data) }
    }

    /// A layer that is not on screen needs none.
    func clear() { ready = [] }

    private func keep(_ step: ModelStep, _ motion: NSData) {
        guard self[step] == nil else { return }
        ready.append((step, motion))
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

    nonisolated static func compute(_ layer: SaltLayer, _ a: NSData, _ b: NSData) -> NSData {
        let out = NSMutableData(length: Int(SALT_MOTION_VALUES) * 2)!
        salt_motion(layer, a.bytes.assumingMemoryBound(to: UInt16.self), b.bytes.assumingMemoryBound(to: UInt16.self),
                    out.mutableBytes.assumingMemoryBound(to: UInt16.self))
        return out
    }
}
