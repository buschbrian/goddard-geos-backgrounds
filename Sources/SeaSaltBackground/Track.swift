import Foundation

/// One layer's fields, statistics and motion, and the 17 days it shows.
@MainActor
final class Track {
    let store: FieldStore
    let statistics: StatsCache
    let motions: MotionCache
    private(set) var window: FieldWindow?
    private(set) var pending: FieldWindow?

    var species: Species { store.species }

    init(store: FieldStore) {
        self.store = store
        statistics = StatsCache(store: store)
        motions = MotionCache(store: store)
        window = store.bestWindow
    }

    /// A few fields that keep failing may fade out. They must not hold back everything newer.
    static let holesAllowed = 4

    /// Enough fields on disk to take a turn.
    var isReady: Bool { (pending ?? window).map(isNearlyWhole) ?? false }
    private func isNearlyWhole(_ window: FieldWindow) -> Bool { store.missing(in: window).count <= Self.holesAllowed }

    /// A newer window waits for the end of the loop, so the date never jumps mid-turn. True if it is shown at once.
    func offer(_ next: FieldWindow) -> Bool {
        guard next != window else { pending = nil; return false }
        let holes = window.map { store.missing(in: $0).count } ?? .max
        if holes > Self.holesAllowed, store.missing(in: next).count <= holes {
            window = next
            pending = nil
            return true
        }
        pending = store.missing(in: next).count <= Self.holesAllowed ? next : nil
        return false
    }

    /// Only while nothing of this layer is on screen.
    func takePending() {
        guard let next = pending else {
            // Beside another layer it may have moved to days it has not loaded. Alone, it shows what it has.
            if !isReady, let best = store.bestWindow, isNearlyWhole(best) { window = best }
            return
        }
        window = next
        pending = nil
        store.prune(before: next.oldest)
    }

    /// The windows this layer can show now.
    var offered: [FieldWindow] { [pending, window].compactMap { $0 } }

    /// Only while nothing of this layer is on screen. Used to keep two layers on the same days.
    func show(_ next: FieldWindow) {
        window = next
        if let pending, pending.newest <= next.newest { self.pending = nil }
        // Older days stay until the new ones are here.
        if isNearlyWhole(next) { store.prune(before: next.oldest) }
    }

    func prepareMotion(at phase: Double, in shared: FieldWindow? = nil) {
        guard let window = shared ?? pending ?? window else { return }
        let a = window.bracket(at: phase).a
        motions.prepare((-1...2).map { a.advanced(by: $0) }.filter { $0 >= window.oldest && $0 < window.newest })
    }
}
