import Foundation

/// One layer's fields, statistics and motion, and the 30 days it shows.
@MainActor
final class Track {
    let store: FieldStore
    let statistics: StatsCache
    /// The home city's own values.
    private(set) lazy var home = HomeCache(store: store)
    let motions: MotionCache
    private(set) var window: FieldWindow?
    private(set) var pending: FieldWindow?

    var species: Species { store.species }

    /// Fields NASA would not give on the last try. The loop passes them instead of waiting.
    var failed: Set<ModelStep> = []
    /// When NASA's catalog last answered.
    private(set) var checked: Date?
    /// The days being loaded. The window on screen may still be older.
    private(set) var target: FieldWindow?
    private var seriesStart: ModelStep?
    /// How often NASA refused a field, and when to ask again.
    private var refusals: [FieldID: (count: Int, again: Date)] = [:]
    /// Why the last download stopped, in words for the desktop.
    var problem: String?

    private var counted: (window: FieldWindow, stored: Int, missing: Int)?
    private var missing: Int {
        guard let window else { return FieldWindow.count }
        if let counted, counted.window == window, counted.stored == store.available.count { return counted.missing }
        let missing = holes(in: window)
        counted = (window, store.available.count, missing)
        return missing
    }
    /// Fields that are not here and may still come.
    func holes(in window: FieldWindow) -> Int { store.missing(in: window).filter { !isGone(FieldID(step: $0)) }.count }
    /// NASA does not have it: from before its series starts, or refused three times.
    private func isGone(_ id: FieldID) -> Bool { seriesStart.map { id.step < $0 } ?? false || refusals[id]?.count ?? 0 >= Self.tries }
    /// Nobody is waiting for this field.
    func willNotCome(_ step: ModelStep) -> Bool {
        failed.contains(step) || isGone(FieldID(step: step))
    }

    /// A new check found these days. What was refused before is asked for last, so the loop does not wait for it.
    func load(_ next: FieldWindow, from catalog: Catalog, now: Date) {
        (target, seriesStart, checked, problem, counted) = (next, catalog.first, now, nil, nil)
        refusals = refusals.filter { $0.key.step >= next.oldest }
        failed = Set(refusals.keys.filter { $0.run == nil }.map(\.step))
    }

    /// A new field can fail its check while NASA is still writing it, so three tries come soon. Then 1, 2, 4 hours and so on, to a day.
    private static let tries = 3
    func refuse(_ id: FieldID, now: Date) {
        let count = (refusals[id]?.count ?? 0) + 1
        refusals[id] = (count, now.addingTimeInterval(count < Self.tries ? 0 : 3600 * Double(min(1 << min(count - Self.tries, 5), 24))))
        counted = nil
    }
    func arrived(_ id: FieldID) {
        refusals[id] = nil
        if id.run == nil { failed.remove(id.step) }
    }
    /// A clock set back must not stretch the wait.
    func mayAsk(_ id: FieldID, now: Date) -> Bool {
        guard let again = refusals[id]?.again else { return true }
        return again <= now || again > now.addingTimeInterval(86_400)
    }
    /// What to ask for now, with what was refused before at the end.
    func queue(_ ids: [FieldID], now: Date) -> [FieldID] {
        let asked = ids.filter { mayAsk($0, now: now) }
        return asked.filter { refusals[$0] == nil } + asked.filter { refusals[$0] != nil }
    }
    /// Too few fields yet for the whole loop. A few new ones a day are routine and do not count.
    var isFilling: Bool { missing > Self.holesAllowed }
    /// Shown on the desktop only while there is something to say.
    var status: String? {
        guard isFilling else { return nil }
        return problem ?? "Loading \(species.name.lowercased()), \(here) of \(FieldWindow.count) fields"
    }
    /// Fields on disk, of the days being loaded.
    var here: Int { (target ?? window).map { FieldWindow.count - store.missing(in: $0).count } ?? 0 }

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
        store.onLoss = { [weak self] id in
            self?.statistics.forget(id)
            self?.home.forget(id)
        }
        store.onRead = { [weak self] id, source in
            self?.statistics.check(id, against: source)
            self?.home.check(id, against: source)
        }
    }

    /// A few fields that keep failing may fade out. They must not hold back everything newer.
    static let holesAllowed = 4

    /// Enough fields on disk to take a turn.
    var isReady: Bool { (pending ?? window).map(isNearlyWhole) ?? false }
    /// Days that NASA does not have are no holes, so a new series can have none and still be almost empty. It must not take the place of days that play.
    func isNearlyWhole(_ window: FieldWindow) -> Bool { holes(in: window) <= Self.holesAllowed && hasEnough(window) }
    /// Half of the days on disk, or no fewer than there are of other days.
    private func hasEnough(_ window: FieldWindow) -> Bool {
        let have = FieldWindow.count - store.missing(in: window).count
        return have >= FieldWindow.count / 2 || have >= store.available.count - have
    }

    /// A newer window waits for the end of the loop, so the date never jumps mid-turn. True if it is shown at once.
    func offer(_ next: FieldWindow) -> Bool {
        let next = complete(next)
        guard next != window else { pending = nil; return false }
        // Downloads go only to the newest days, so a first load must follow them there or it never ends.
        if isFilling, next.newest != window?.newest, holes(in: next) > Self.holesAllowed || hasEnough(next) {
            window = next
            pending = nil
            return true
        }
        pending = isNearlyWhole(next) ? next : nil
        return false
    }

    func dropForecast() {
        window?.run = nil
        pending?.run = nil
    }

    /// Only while nothing of this layer is on screen.
    func takePending() {
        if !includesForecast { dropForecast() }
        leaveOther()
        guard let next = pending else { return }
        window = next
        pending = nil
        store.prune(before: next.oldest)
        store.pruneForecasts(for: next)
    }

    /// The analysis days this layer can show now. Two layers settle on a forecast between them.
    var offered: [FieldWindow] { [pending, window].compactMap { $0.map { FieldWindow(newest: $0.newest) } } }
    /// Set while the window was chosen to suit another layer too.
    private var isBeside = false
    /// Older days stay until half of the new ones are here.
    var mayPrune: Bool { (!isBeside || isReady) && here >= FieldWindow.count / 2 }

    /// Only while nothing of this layer is on screen. Used to keep two layers on the same days.
    func show(_ next: FieldWindow) {
        window = next
        isBeside = true
        if let pending, pending.newest <= next.newest { self.pending = nil }
        // Older days stay until the new ones are here.
        guard isNearlyWhole(next) else { return }
        store.prune(before: next.oldest)
        store.pruneForecasts(for: next)
    }

    /// Beside another layer it may have moved to days it has not loaded, or left out its own forecast.
    func leaveOther() {
        guard isBeside else { return }
        isBeside = false
        if !isReady, let best = store.bestWindow, isNearlyWhole(best) { window = best }
        window = window.map(complete)
    }

    /// The numbers too, so that both are here when the layer is.
    func prepareMotion(at phase: Double, in shared: FieldWindow? = nil, home cell: GridCell? = nil) {
        guard let window = shared ?? pending ?? window else { return }
        statistics.prepare(window)
        if let cell { home.prepare(window, at: cell) }
        let a = window.bracket(at: phase).a
        motions.prepare((-1...2).map { a.advanced(by: $0) }.filter { $0 >= window.oldest && $0 < window.last }.map(window.pair))
    }
}
