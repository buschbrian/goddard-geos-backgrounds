import Foundation
import SaltCore

/// Never changed after creation, so it can cross threads.
struct Frozen: @unchecked Sendable { let data: NSData }

/// Movement between neighboring fields, worked out off the main thread before it is needed.
@MainActor
final class MotionCache {
    private let store: FieldStore
    private var ready: [(pair: FieldPair, motion: NSData)] = []
    private var working: Set<FieldPair> = []

    init(store: FieldStore) { self.store = store }

    /// Movement across this pair, if it is ready.
    subscript(pair: FieldPair) -> NSData? { ready.first { $0.pair == pair }?.motion }

    func prepare(_ pairs: [FieldPair]) {
        for pair in pairs where self[pair] == nil && !working.contains(pair) {
            guard let a = store.field(pair.a), let b = store.field(pair.b) else { continue }
            working.insert(pair)
            let layer = store.species.core, from = Frozen(data: a), to = Frozen(data: b)
            Task {
                let motion = await Task.detached(priority: .utility) { Frozen(data: Self.compute(layer, from.data, to.data)) }.value
                working.remove(pair)
                keep(pair, motion.data)
            }
        }
    }

    /// Works it out on the spot if it is not ready. Nil only where a field is missing.
    func now(_ pair: FieldPair) -> NSData? {
        if let known = self[pair] { return known }
        guard let a = store.field(pair.a), let b = store.field(pair.b) else { return nil }
        let motion = Self.compute(store.species.core, a, b)
        keep(pair, motion)
        return motion
    }

    /// A layer that is not on screen needs none.
    func clear() { ready = [] }

    private func keep(_ pair: FieldPair, _ motion: NSData) {
        guard self[pair] == nil else { return }
        ready.append((pair, motion))
        if ready.count > 8 { ready.removeFirst() }
    }

    nonisolated static func compute(_ layer: SaltLayer, _ a: NSData, _ b: NSData) -> NSData {
        let out = NSMutableData(length: Int(SALT_MOTION_VALUES) * 2)!
        salt_motion(layer, a.bytes.assumingMemoryBound(to: UInt16.self), b.bytes.assumingMemoryBound(to: UInt16.self),
                    out.mutableBytes.assumingMemoryBound(to: UInt16.self))
        return out
    }
}
