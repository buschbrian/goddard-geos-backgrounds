import Foundation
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

    /// A layer that is not on screen needs none.
    func clear() { ready = [] }

    private func keep(_ step: ModelStep, _ motion: NSData) {
        guard self[step] == nil else { return }
        ready.append((step, motion))
        if ready.count > 8 { ready.removeFirst() }
    }

    nonisolated static func compute(_ layer: SaltLayer, _ a: NSData, _ b: NSData) -> NSData {
        let out = NSMutableData(length: Int(SALT_MOTION_VALUES) * 2)!
        salt_motion(layer, a.bytes.assumingMemoryBound(to: UInt16.self), b.bytes.assumingMemoryBound(to: UInt16.self),
                    out.mutableBytes.assumingMemoryBound(to: UInt16.self))
        return out
    }
}
