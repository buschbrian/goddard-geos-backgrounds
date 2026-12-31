import Foundation
import SaltCore

/// Decides what every screen shows: which layer, where the loop is, which fields, how the globe is turned.
@MainActor
final class Engine {
    struct Moment {
        var species = Species.salt
        var phase: Double
        var window: FieldWindow?
        var label: String?
        var longitude: Double
        var saltOpacity: Double
        var pair: (a: ModelStep, b: ModelStep, mix: Double)?
        var path: Path?
    }

    /// Movement across the pair, and across the intervals on both sides, which only bend the path.
    struct Path { let before: NSData?, across: NSData?, after: NSData? }

    private let tracks: [Species: Track]
    private(set) var species: Species
    private(set) var phase = 0.0
    private var lastTime: CFTimeInterval?
    private var opacity = 0.0
    private var path: Path?
    private var shown: (a: ModelStep, b: ModelStep, mix: Double)?

    var secondsPerTurn = 240.0
    var paused = false
    /// Shown on the desktop only while there is something to say.
    var status: String?

    var show: Show {
        didSet { if !show.species.contains(species) { wanted = show.species[0]; tracks[show.species[0]]!.prepareMotion(at: phase) } else { wanted = nil } }
    }
    /// A layer chosen from the menu. The one on screen fades out first.
    private var wanted: Species?

    var track: Track { tracks[species]! }
    var store: FieldStore { track.store }
    var statistics: StatsCache { track.statistics }
    var window: FieldWindow? { track.window }

    init(stores: [FieldStore], show: Show = .salt) {
        let tracks = Dictionary(uniqueKeysWithValues: stores.map { ($0.species, Track(store: $0)) })
        self.tracks = tracks
        self.show = show
        species = show.species.first { tracks[$0]?.isReady ?? false } ?? show.species[0]
    }

    subscript(species: Species) -> Track { tracks[species]! }

    func offer(_ next: FieldWindow, for species: Species) {
        if tracks[species]!.offer(next), species == self.species { phase = 0 }
    }

    func seek(_ phase: Double) {
        self.phase = phase
        lastTime = nil
        opacity = 1
    }

    /// The layer after this one, if it has its data.
    private var next: Species {
        let turns = show.species
        guard let i = turns.firstIndex(of: species) else { return species }
        return (1...turns.count).map { turns[(i + $0) % turns.count] }.first { tracks[$0]?.isReady ?? false } ?? species
    }

    /// Only while the layer on screen is invisible.
    private func change(to next: Species) {
        if next != species {
            track.motions.clear()
            species = next
            shown = nil
            path = nil
        }
        track.takePending()
    }

    func advance(to now: CFTimeInterval) -> Moment {
        // Hidden or asleep time does not count, so the loop resumes where it was.
        // A second screen may ask for a slightly earlier moment. Stepping back for it keeps both on time.
        let elapsed = min(max(now - (lastTime ?? now), -0.05), 0.25)
        lastTime = now
        if let wanted, paused || opacity < 0.01 {
            change(to: wanted)
            self.wanted = nil
            opacity = paused ? 1 : 0
        }
        if !paused {
            phase = max(phase + elapsed / secondsPerTurn, 0)
            if phase >= 1 {
                phase -= 1
                if wanted == nil { change(to: next) }
            }
        }

        var target = 0.0
        let store = store, motions = track.motions
        if let window, case let pair = window.bracket(at: phase), store.available.contains(pair.a), store.available.contains(pair.b) {
            if shown?.a != pair.a {
                // Set once per pair. Arriving halfway through would make the salt jump.
                path = Path(before: pair.a > window.oldest ? motions.now(pair.a.advanced(by: -1)) : nil,
                            across: motions.now(pair.a),
                            after: pair.b < window.newest ? motions.now(pair.b) : nil)
                // Ready well before they are needed, including across the restart of the loop.
                let ahead = (2...4).map { pair.a.advanced(by: $0) }
                motions.prepare(ahead.filter { $0 < window.newest })
                if ahead.contains(where: { $0 >= window.newest }) { tracks[next]!.prepareMotion(at: 0) }
            }
            shown = pair
            target = wanted == nil ? 1 : 0
        }
        opacity += (target - opacity) * (1 - exp(-max(elapsed, 0) * 2.5))

        // The last field is 17 days from the first, so fade between them instead of blending them.
        let edge = min(phase, 1 - phase) / 0.01
        let loopFade = min(max(edge, 0), 1)
        return Moment(species: species, phase: phase, window: window,
                      label: window.map { w in let p = w.bracket(at: phase); return (p.mix < 0.5 ? p.a : p.b).label },
                      longitude: -150 - 360 * phase,
                      saltOpacity: opacity * loopFade * loopFade * (3 - 2 * loopFade),
                      pair: shown, path: path)
    }
}

/// Keeps every layer in use current. Downloads three fields at a time, in the order they will play.
@MainActor
final class Updater {
    private let engine: Engine
    private var task: Task<Void, Never>?
    private var nap: Task<Void, Never>?
    private var lastSuccess: ContinuousClock.Instant?
    var onChange: () -> Void = {}

    init(engine: Engine) { self.engine = engine }

    func start() {
        task = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                guard let self else { return }
                let show = self.engine.show
                let ok = await self.update()
                if self.engine.show != show { continue }
                failures = ok ? 0 : failures + 1
                let minutes = ok ? 60 : min(1 << (failures - 1), 15)
                if ok { self.lastSuccess = .now }
                let nap = Task { _ = try? await Task.sleep(for: .seconds(minutes * 60)) }
                self.nap = nap
                await nap.value
                self.nap = nil
            }
        }
    }

    /// Called when the Mac wakes or the network returns. Does nothing if data was checked in the last 10 minutes.
    func checkSoon() {
        if let lastSuccess, lastSuccess.duration(to: .now) < .seconds(600) { return }
        nap?.cancel()
    }

    /// Called when the choice of layers changes.
    func checkNow() { nap?.cancel() }

    private func update() async -> Bool {
        // The layer on screen comes first.
        let layers = engine.show.species.filter { $0 == engine.species } + engine.show.species.filter { $0 != engine.species }
        var ok = true
        for species in layers where engine.show.species.contains(species) { ok = await update(species) && ok }
        return ok
    }

    private func update(_ species: Species) async -> Bool {
        let track = engine[species], store = track.store
        do {
            let catalog = try await NASAFeed.catalog(of: species)
            let window = FieldWindow(newest: catalog.newest)
            // With nothing worth showing yet, switch now and fill in as fields arrive.
            if track.window.map({ store.missing(in: $0).count > Track.holesAllowed }) ?? true { engine.offer(window, for: species) }
            var queue = store.missing(in: window)
            if track.window == window, engine.species == species {
                let next = window.bracket(at: engine.phase).a
                queue = queue.filter { $0 >= next } + queue.filter { $0 < next }
            }
            var problem: Error?
            await withTaskGroup(of: Download.self) { group in
                func addNext() {
                    guard !queue.isEmpty else { return }
                    let step = queue.removeFirst()
                    group.addTask { await Download(step) { try await NASAFeed.field($0, of: species, in: catalog) } }
                }
                for _ in 0..<3 { addNext() }
                report(window, track)
                var failed = 0
                for await download in group {
                    do { try store.save(download.result.get(), for: download.step) } catch { problem = error; failed += 1 }
                    report(window, track)
                    if failed < 6, engine.show.species.contains(species) { addNext() }
                }
            }
            engine.offer(window, for: species)
            if let shown = track.window { store.prune(before: min(shown.oldest, window.oldest)) }
            if let problem { throw problem }
            set(nil)
            return true
        } catch {
            NSLog("Sea salt update, %@: %@", species.name, String(describing: error))
            let have = track.window.map { FieldWindow.count - store.missing(in: $0).count } ?? 0
            let reason: String
            switch (error as? URLError)?.networkUnavailableReason {
            case .expensive, .constrained: reason = "Waiting for Wi-Fi to load NASA data"
            default: reason = "NASA's server is not answering. Trying again soon"
            }
            set(FieldWindow.count - have <= Track.holesAllowed ? nil : reason)
            return false
        }
    }

    private func report(_ window: FieldWindow, _ track: Track) {
        let have = FieldWindow.count - track.store.missing(in: window).count
        // A few new fields at a time is routine. Only a first load is worth a line on the desktop.
        set(track.window == window && FieldWindow.count - have > Track.holesAllowed ? "Loading \(track.species.name.lowercased()), \(have) of \(FieldWindow.count)" : nil)
    }

    private func set(_ status: String?) {
        engine.status = status
        onChange()
    }
}
