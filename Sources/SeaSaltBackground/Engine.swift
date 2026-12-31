import Foundation
import SaltCore

/// Decides what every screen shows: where the loop is, which fields, how the globe is turned.
@MainActor
final class Engine {
    struct Moment {
        var phase: Double
        var window: FieldWindow?
        var label: String?
        var longitude: Double
        var saltOpacity: Double
        var pair: (a: ModelStep, b: ModelStep, mix: Double)?
    }

    let store: FieldStore
    private(set) var window: FieldWindow?
    private var pending: FieldWindow?
    private(set) var phase = 0.0
    private var lastTime: CFTimeInterval?
    private var opacity = 0.0
    private var shown: (a: ModelStep, b: ModelStep, mix: Double)?

    var secondsPerTurn = 240.0
    var paused = false
    /// Shown on the desktop only while there is something to say.
    var status: String?

    init(store: FieldStore) {
        self.store = store
        window = store.bestWindow
    }

    /// A newer window waits for the end of the loop, so the date never jumps mid-turn.
    func offer(_ next: FieldWindow) {
        guard next != window else { pending = nil; return }
        if window == nil || store.missing(in: window!).count > FieldWindow.count / 2 {
            window = next
            pending = nil
            phase = 0
        } else {
            pending = next
        }
    }

    func seek(_ phase: Double) {
        self.phase = phase
        lastTime = nil
        opacity = 1
    }

    func advance(to now: CFTimeInterval) -> Moment {
        // Hidden or asleep time does not count, so the loop resumes where it was.
        let elapsed = min(max(now - (lastTime ?? now), 0), 0.25)
        lastTime = now
        if !paused {
            phase += elapsed / secondsPerTurn
            if phase >= 1 {
                phase -= 1
                if let next = pending, store.missing(in: next).count <= store.missing(in: window!).count {
                    window = next
                    pending = nil
                    store.prune(before: next.oldest)
                }
            }
        }

        var target = 0.0
        if let pair = window?.bracket(at: phase), store.available.contains(pair.a), store.available.contains(pair.b) {
            shown = pair
            target = 1
        }
        opacity += (target - opacity) * (1 - exp(-elapsed * 2.5))

        // The last field is 17 days from the first, so fade between them instead of blending them.
        let edge = min(phase, 1 - phase) / 0.01
        let loopFade = min(max(edge, 0), 1)
        return Moment(phase: phase, window: window,
                      label: window.map { w in let p = w.bracket(at: phase); return (p.mix < 0.5 ? p.a : p.b).label },
                      longitude: -150 - 360 * phase,
                      saltOpacity: opacity * loopFade * loopFade * (3 - 2 * loopFade),
                      pair: shown)
    }
}

/// Keeps the store current. Downloads three fields at a time, in the order they will play.
@MainActor
final class Updater {
    private let engine: Engine
    private var task: Task<Void, Never>?
    var onChange: () -> Void = {}

    init(engine: Engine) { self.engine = engine }

    func start() {
        task = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                guard let self else { return }
                let ok = await self.update()
                failures = ok ? 0 : failures + 1
                let minutes = ok ? 60 : min(1 << (failures - 1), 15)
                try? await Task.sleep(for: .seconds(minutes * 60))
            }
        }
    }

    private func update() async -> Bool {
        let store = engine.store
        do {
            let catalog = try await NASAFeed.catalog()
            let window = FieldWindow(newest: catalog.newest)
            engine.offer(window)
            var queue = store.missing(in: window)
            if engine.window == window {
                let next = window.bracket(at: engine.phase).a
                queue = queue.filter { $0 >= next } + queue.filter { $0 < next }
            }
            var problem: Error?
            await withTaskGroup(of: Download.self) { group in
                func addNext() {
                    guard !queue.isEmpty else { return }
                    let step = queue.removeFirst()
                    group.addTask { await Download(step) { try await NASAFeed.field($0, in: catalog) } }
                }
                for _ in 0..<3 { addNext() }
                report(window)
                var failed = 0
                for await download in group {
                    do { try store.save(download.result.get(), for: download.step) } catch { problem = error; failed += 1 }
                    report(window)
                    if failed < 6 { addNext() }
                }
            }
            if let problem { throw problem }
            set(nil)
            return true
        } catch {
            NSLog("Sea salt update: %@", String(describing: error))
            let have = engine.window.map { FieldWindow.count - store.missing(in: $0).count } ?? 0
            let reason: String
            switch (error as? URLError)?.networkUnavailableReason {
            case .expensive, .constrained: reason = "Waiting for Wi-Fi to load NASA data"
            default: reason = "NASA's server is not answering. Trying again soon"
            }
            set(have == FieldWindow.count ? nil : reason)
            return false
        }
    }

    private func report(_ window: FieldWindow) {
        let have = FieldWindow.count - engine.store.missing(in: window).count
        // A few new fields at a time is routine. Only a first load is worth a line on the desktop.
        set(engine.window == window && have < FieldWindow.count ? "Loading NASA data, \(have) of \(FieldWindow.count)" : nil)
    }

    private func set(_ status: String?) {
        engine.status = status
        onChange()
    }
}
