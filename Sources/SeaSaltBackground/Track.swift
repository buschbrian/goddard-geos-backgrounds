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

    /// Attached only here, and only to a window that is not on screen yet.
    var includesForecast: Bool

    private func complete(_ window: FieldWindow) -> FieldWindow {
        includesForecast ? store.withForecast(window) : FieldWindow(newest: window.newest)
    }

    init(store: FieldStore, includesForecast: Bool = false) {
        self.includesForecast = includesForecast
        self.store = store
        statistics = StatsCache(store: store)
        motions = MotionCache(store: store)
        window = store.bestWindow
        window = window.map(complete)
    }

    /// A few fields that keep failing may fade out. They must not hold back everything newer.
    static let holesAllowed = 4

    /// Enough fields on disk to take a turn.
    var isReady: Bool { (pending ?? window).map { store.missing(in: $0).count <= Self.holesAllowed } ?? false }

    /// A newer window waits for the end of the loop, so the date never jumps mid-turn. True if it is shown at once.
    func offer(_ next: FieldWindow) -> Bool {
        let next = complete(next)
        guard next != window else { pending = nil; return false }
        let holes = window.map { store.missing(in: $0).count } ?? .max
        if holes > Self.holesAllowed, next.newest != window?.newest, store.missing(in: next).count <= holes {
            window = next
            pending = nil
            return true
        }
        pending = store.missing(in: next).count <= Self.holesAllowed ? next : nil
        return false
    }

    func dropForecast() {
        window?.run = nil
        pending?.run = nil
    }

    /// Only while nothing of this layer is on screen.
    func takePending() {
        if !includesForecast { dropForecast() }
        guard let next = pending else { return }
        window = next
        pending = nil
        store.prune(before: next.oldest)
        store.pruneForecasts(for: next)
    }

    func prepareMotion(at phase: Double) {
        guard let window = pending ?? window else { return }
        let a = window.bracket(at: phase).a
        motions.prepare((-1...2).map { a.advanced(by: $0) }.filter { $0 >= window.oldest && $0 < window.last }.map(window.pair))
    }
}
