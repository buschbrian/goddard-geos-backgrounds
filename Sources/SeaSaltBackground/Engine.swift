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
        /// Another layer at the same time, and its own movement.
        var second: Species?
        var secondPath: Path?
        /// The end of the color scale, if it is not the layer's own.
        var top: Float?
        var layers: [Species] { [species] + [second].compactMap { $0 } }
        /// Set while any forecast field is on screen.
        var run: ForecastRun?
        /// The words fade out with a layer that is leaving, so they never describe an empty globe or another layer.
        var captions = 1.0
        /// A first load has not reached this place yet, so there is no field to date or describe.
        var isWaiting = false
        /// During a first load, which fields are here, as ranges of places in the loop.
        var loaded: [ClosedRange<Int>]?
    }

    /// Movement across the pair, and across the intervals on both sides, which only bend the path.
    struct Path { let before: NSData?, across: NSData?, after: NSData? }

    private var tracks: [Species: Track]
    /// On screen now: one layer, or two at the same time.
    private(set) var layers: [Species]
    var species: Species { layers[0] }
    private(set) var phase = 0.0
    /// Turns of the globe before this loop. A loop with a forecast is more than one turn.
    private var turned = 0.0
    private var lastTime: CFTimeInterval?
    private var opacity = 0.0, captions = 1.0
    private var paths: [Path] = []
    private var shown: (a: ModelStep, b: ModelStep, mix: Double)?

    var secondsPerTurn = 240.0
    var paused = false
    /// Off keeps the globe still while the data goes on.
    var turnsGlobe = true
    /// About what is on screen.
    var status: String? { layers.lazy.compactMap { self.tracks[$0]!.status }.first }
    /// About every layer in use.
    var statuses: [String] { show.species.compactMap { tracks[$0]!.status } }
    /// Shown in the menu only.
    var forecastStatus: String?

    var show: Show {
        didSet {
            let chosen = show == .together ? show.species : [show.species.contains(species) ? species : show.species[0]]
            wanted = chosen == layers ? nil : chosen
            forecastStatus = nil
            if wanted != nil { prepareMotion(of: chosen, at: phase) }
        }
    }
    /// Chosen from the menu. What is on screen fades out first.
    private var wanted: [Species]?
    /// Turning it off takes effect at once. Turning it on waits for the loop to restart, like any other new data.
    var includesForecast: Bool {
        didSet {
            guard includesForecast != oldValue else { return }
            for track in tracks.values {
                track.includesForecast = includesForecast
                if let newest = (track.pending ?? track.window)?.newest { _ = track.offer(FieldWindow(newest: newest)) }
                if !includesForecast, !layers.contains(track.species) { track.dropForecast() }
            }
            leaving = !includesForecast && window?.run != nil
            // Before the last analysis field, only the length of the loop changes.
            if leaving, phase * span < 0.99 {
                keepingDate { for layer in layers { tracks[layer]!.dropForecast() } }
                leaving = false
            }
        }
    }
    /// The forecast on screen is fading out because it was turned off.
    private var leaving = false

    /// Length of this loop, where 1 is the 17 days.
    private var span: Double { window?.span ?? 1 }

    /// For a change that makes the loop longer or shorter. A date past the new end restarts it.
    private func keepingDate(_ change: () -> Void) {
        let old = span
        change()
        guard span != old else { return }
        let position = phase * old
        phase = position <= span - 0.01 ? position / span : paused ? 1 - 0.01 / span : 0
        turned += position - phase * span
    }

    var track: Track { tracks[species]! }
    var store: FieldStore { track.store }
    var statistics: StatsCache { track.statistics }
    var window: FieldWindow? { track.window }

    init(stores: [FieldStore], show: Show = .salt, includesForecast: Bool = false) {
        let tracks = Dictionary(uniqueKeysWithValues: stores.map { ($0.species, Track(store: $0, includesForecast: includesForecast)) })
        self.includesForecast = includesForecast
        self.tracks = tracks
        self.show = show
        layers = show == .together ? show.species : [show.species.first { tracks[$0]?.isReady ?? false } ?? show.species[0]]
        if layers.count > 1 { align() }
        settle()
    }

    // MARK: First load

    /// With this many intervals ahead the date moves at full speed. NASA sends fields slower than they play.
    private static let ease = 8
    private var loaded: (window: FieldWindow, stored: [Int], ranges: [ClosedRange<Int>])?
    private var shownTracks: [Track] { layers.map { tracks[$0]! } }
    private var isFilling: Bool { shownTracks.contains(where: \.isFilling) }

    /// Both fields of an interval are here. With orFailed, or NASA would not give them. A run is used only with a few forecast fields missing.
    private func isHere(_ i: Int, in window: FieldWindow, orFailed: Bool = false) -> Bool {
        [i, i + 1].map(window.oldest.advanced(by:)).allSatisfy { step in
            shownTracks.allSatisfy { $0.store.has(window.id(step)) || orFailed && (step > window.newest || $0.failed.contains(step)) }
        }
    }

    /// The loop passes a gap only when there is something on the other side.
    private func isPassable(_ i: Int, in window: FieldWindow) -> Bool {
        let n = window.intervals
        for j in i..<i + n {
            if isHere(j % n, in: window) { return true }
            if !isHere(j % n, in: window, orFailed: true) { return false }
        }
        return false
    }

    /// How fast the date moves, where 1 is the chosen speed. During a first load it eases down to the pace at which fields arrive
    /// and never reaches a place without them. The globe turns at its usual speed.
    private var pace: Double {
        guard isFilling else { return 1 }
        guard let window else { return 0 }
        let n = window.intervals, position = phase * Double(n), i = min(Int(position), n - 1)
        // The ends of the loop are faded, so its start must be here before it goes into them.
        func canPlay(_ i: Int) -> Bool { ([i % n] + (i % n >= n - 2 ? [0, 1, 2] : [])).allSatisfy { isPassable($0, in: window) } }
        let ahead = (0...Self.ease).first { !canPlay(i + $0) } ?? Self.ease + 1
        return min(max(Double(ahead) - (position - Double(i)), 0) / Double(Self.ease), 1)
    }

    /// Moves a first load to the nearest fields it has, or at least away from the faded ends of the loop. The globe stays where it is.
    /// Only while the layer is invisible.
    private func settle() {
        guard isFilling, let window else { return }
        let n = window.intervals, i = min(Int(phase * Double(n)), n - 1), old = phase
        if i < n - 2, (i...max(i, 2)).allSatisfy({ isHere($0, in: window) }) { return }
        let here = (0..<n).lazy.map { (i + $0) % n }.first { (2..<n - 2).contains($0) && self.isHere($0, in: window) }
        phase = (Double(here ?? min(max(i, 2), n - 3)) + 0.001) / Double(n)
        turned += (old - phase) * span
    }

    private func loadedRanges() -> [ClosedRange<Int>]? {
        guard isFilling, let window else { return nil }
        let stored = shownTracks.map(\.store.available.count)
        if let loaded, loaded.window == window, loaded.stored == stored { return loaded.ranges }
        var ranges: [ClosedRange<Int>] = []
        for i in 0...window.intervals where shownTracks.allSatisfy({ $0.store.has(window.id(window.oldest.advanced(by: i))) }) {
            if let last = ranges.last, last.upperBound == i - 1 { ranges[ranges.count - 1] = last.lowerBound...i } else { ranges.append(i...i) }
        }
        loaded = (window, stored, ranges)
        // New fields may be the next to play, so their movement is worked out before then.
        prepareMotion(of: layers, at: phase)
        return ranges
    }

    /// The run that will play from the next restart on.
    var nextRun: ForecastRun? { layers.count > 1 ? common(layers)?.run : track.pending?.run }

    /// Two layers show only days that both have: the newest both offer, else the one with the fewest fields to wait for.
    /// They show a forecast only from a run that both have and that meets those days.
    private func common(_ layers: [Species]) -> FieldWindow? {
        let offers = layers.map { tracks[$0]!.offered }
        let all = offers.joined().sorted { $0.newest > $1.newest }
        func forecast(_ window: FieldWindow) -> FieldWindow {
            guard includesForecast else { return window }
            let runs = layers.map { tracks[$0]!.store.runs(after: window.newest) }
            return FieldWindow(newest: window.newest, run: runs[0].first { run in runs.allSatisfy { $0.contains(run) } })
        }
        if let shared = all.first(where: { window in offers.allSatisfy { $0.contains(window) } }) { return forecast(shared) }
        func holes(_ window: FieldWindow) -> Int { layers.map { max(tracks[$0]!.store.missing(in: window).count - Track.holesAllowed, 0) }.reduce(0, +) }
        return all.min { holes($0) < holes($1) }.map(forecast)
    }

    /// Only while the layers on screen are invisible.
    private func align() {
        guard let window = common(layers) else { return }
        for layer in layers { tracks[layer]!.show(window) }
    }

    private func prepareMotion(of layers: [Species], at phase: Double) {
        let shared = layers.count > 1 ? common(layers) : nil
        for layer in layers { tracks[layer]!.prepareMotion(at: phase, in: shared) }
    }

    subscript(species: Species) -> Track { tracks[species]! }

    func offer(_ next: FieldWindow, for species: Species) {
        let before = window, position = phase * span, wasFilling = isFilling
        guard tracks[species]!.offer(next), layers.contains(species) else { return }
        if layers.count > 1 {
            align()
            if window == before { return }
        }
        // During a first load the same field stays on screen, if the new days have it.
        if wasFilling, let before, let window {
            let pair = before.bracket(at: phase), i = window.oldest.distance(to: pair.a), n = window.intervals
            if (2..<n - 2).contains(i), isHere(i, in: window) {
                phase = (Double(i) + pair.mix) / Double(n)
                turned = (turned + position - phase * span).truncatingRemainder(dividingBy: 1)
                return
            }
        }
        opacity = 0
        // The loop restarts. The globe stays where it is.
        // While paused nothing moves on from the faded edge of the loop, so start just past it.
        phase = paused ? 0.01 / span : 0
        turned = (turned + position - phase * span).truncatingRemainder(dividingBy: 1)
        settle()
    }

    func seek(_ phase: Double) {
        self.phase = phase
        lastTime = nil
        opacity = 1
    }

    /// From the menu, to a place in the loop. The globe stays where it is and the layer fades in there.
    func jump(to place: Double) {
        turned += (phase - place) * span
        phase = place
        opacity = 0
        settle()
        prepareMotion(of: layers, at: phase)
    }
    /// Just past the faded edge, so that a paused loop is not blank.
    func jumpToStart() { jump(to: 0.01 / span) }
    /// The last 24 hours of analysis. A forecast comes after them.
    func jumpToNewestDay() {
        guard let window else { return }
        jump(to: Double(FieldWindow.count - 1 - 8) / Double(window.intervals))
    }

    /// Deletes a layer's data, forecasts included. Does nothing to a layer in use.
    func remove(_ species: Species) throws {
        guard !show.species.contains(species), !layers.contains(species) else { return }
        let folder = self[species].store.folder
        let result = Result { try FileManager.default.removeItem(at: folder) }
        // Reads the folder again, whatever is left in it.
        tracks[species] = Track(store: try FieldStore(species: species, folder: folder), includesForecast: includesForecast)
        try result.get()
    }

    /// The layer after this one, if it has its data.
    private var next: [Species] {
        if show == .together { return show.species }
        let turns = show.species
        guard let i = turns.firstIndex(of: species) else { return [species] }
        return [(1...turns.count).map { turns[(i + $0) % turns.count] }.first { tracks[$0]?.isReady ?? false } ?? species]
    }

    /// Only while the layer on screen is invisible.
    private func change(to next: [Species]) {
        if next != layers {
            for layer in layers where !next.contains(layer) {
                tracks[layer]!.motions.clear()
                tracks[layer]!.leaveOther()
            }
            layers = next
            shown = nil
            paths = []
        }
        let old = window
        if layers.count > 1 { align() } else { track.takePending() }
        leaving = false
        if (old?.run ?? window?.run) != nil {
            shown = nil
            paths = []
        }
    }

    func advance(to now: CFTimeInterval) -> Moment {
        // Hidden or asleep time does not count, so the loop resumes where it was.
        // A second screen may ask for a slightly earlier moment. Stepping back for it keeps both on time.
        let gap = now - (lastTime ?? now)
        let elapsed = gap > 0.25 ? 1.0 / 60 : max(gap, -0.05)
        lastTime = now
        // Left in a gap, as after an outage, the loop goes on from what is here.
        if isFilling, !paused, wanted == nil, opacity < 0.01 { settle() }
        captions += ((wanted == nil ? 1 : 0) - captions) * (1 - exp(-max(elapsed, 0) * 8))
        if wanted != nil || leaving, paused || opacity < 0.01 && (wanted == nil || captions < 0.01) {
            keepingDate { change(to: wanted ?? layers) }
            wanted = nil
            settle()
            opacity = paused ? 1 : 0
        }
        if paused {
            captions = 1
        } else {
            let pace = pace
            let before = phase
            phase = max(phase + elapsed * pace / (secondsPerTurn * span), 0)
            if !turnsGlobe {
                turned -= (phase - before) * span
            } else if pace < 1 { turned = (turned + elapsed * (1 - pace) / secondsPerTurn).truncatingRemainder(dividingBy: 1) }
            if phase >= 1 {
                phase -= 1
                turned = (turned + span).truncatingRemainder(dividingBy: 1)
                if wanted == nil { change(to: next) }
            }
        }

        var target = 0.0, isWaiting = isFilling
        let shownTracks = shownTracks
        // With two layers, a field missing from one hides both.
        if let window, case let pair = window.bracket(at: phase),
           shownTracks.allSatisfy({ $0.window == window && $0.store.has(window.id(pair.a)) && $0.store.has(window.id(pair.b)) }) {
            if shown?.a != pair.a {
                // Set once per pair. Arriving halfway through would make the salt jump.
                let around = [pair.a.advanced(by: -1), pair.a, pair.b].filter { $0 >= window.oldest && $0 < window.last }.map(window.pair)
                MotionCache.fill(shownTracks.flatMap { track in around.map { (track.motions, $0) } })
                paths = shownTracks.map(\.motions).map { motions in
                    Path(before: pair.a > window.oldest ? motions.now(window.pair(pair.a.advanced(by: -1))) : nil,
                         across: motions.now(window.pair(pair.a)),
                         after: pair.b < window.last ? motions.now(window.pair(pair.b)) : nil)
                }
                // Ready well before they are needed, including across the restart of the loop.
                let ahead = (2...4).map { pair.a.advanced(by: $0) }
                for track in shownTracks { track.motions.prepare(ahead.filter { $0 < window.last }.map(window.pair)) }
                if ahead.contains(where: { $0 >= window.last }) { prepareMotion(of: next, at: 0) }
            }
            shown = pair
            isWaiting = false
            target = wanted == nil && !leaving ? 1 : 0
        }
        // While paused there is one picture and no later frame to finish a fade.
        opacity = paused ? target : opacity + (target - opacity) * (1 - exp(-max(elapsed, 0) * (wanted == nil ? 2.5 : 8)))

        // The last field is 17 days or more from the first, so fade between them instead of blending them.
        let edge = min(phase, 1 - phase) * span / 0.01
        let loopFade = min(max(edge, 0), 1)
        return Moment(species: species, phase: phase, window: window,
                      label: isWaiting ? nil : window?.shown(at: phase).step.label,
                      longitude: -150 - 360 * (phase * span + turned),
                      saltOpacity: opacity * loopFade * loopFade * (3 - 2 * loopFade),
                      pair: shown, path: paths.first, second: layers.count > 1 ? layers[1] : nil,
                      secondPath: paths.count > 1 ? paths[1] : nil, top: layers.count > 1 ? Species.sharedTop : nil,
                      run: isWaiting ? nil : window?.shown(at: phase).run, captions: captions, isWaiting: isWaiting, loaded: loadedRanges())
    }
}

/// Keeps every layer in use current. Downloads a few fields at a time, in the order they will play.
@MainActor
final class Updater {
    private let engine: Engine
    private var task: Task<Void, Never>?
    private var nap: Task<Void, Never>?
    private var work: Task<Bool, Never>?
    private(set) var loading: Species?
    private var choices = 0
    private var lastSuccess: ContinuousClock.Instant?
    var onChange: () -> Void = {}

    init(engine: Engine) { self.engine = engine }

    func start() {
        task = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                guard let self else { return }
                let choices = self.choices
                let work = Task { await self.update() }
                self.work = work
                let ok = await work.value
                if self.choices != choices { failures = 0; continue }
                failures = ok ? 0 : failures + 1
                let minutes = ok ? 60 : Self.minutes(afterFailures: failures)
                if ok { self.lastSuccess = .now }
                let nap = Task { _ = try? await Task.sleep(for: .seconds(minutes * 60)) }
                self.nap = nap
                await nap.value
                self.nap = nil
            }
        }
    }

    /// 1, 2, 4, 8, then every 15. The cap comes before the shift, which overflows after 63 failures.
    nonisolated static func minutes(afterFailures failures: Int) -> Int { min(1 << min(failures - 1, 4), 15) }

    /// Called when the Mac wakes or the network returns. Does nothing if data was checked in the last 10 minutes.
    func checkSoon() {
        if let lastSuccess, lastSuccess.duration(to: .now) < .seconds(600) { return }
        nap?.cancel()
    }

    /// Called when the choice of layers changes, or the forecast is turned on or off.
    func checkNow() {
        choices += 1
        nap?.cancel()
        // A layer nobody is waiting for must not hold up the one just chosen. Its finished fields stay.
        if let loading, !engine.show.species.contains(loading) { work?.cancel() }
    }

    private func update() async -> Bool {
        // The layer on screen comes first.
        let layers = engine.show.species.filter(engine.layers.contains) + engine.show.species.filter { !engine.layers.contains($0) }
        var ok = true
        for species in layers where engine.show.species.contains(species) { ok = await update(species) && ok }
        for species in layers where engine.includesForecast && species.hasForecast && engine.show.species.contains(species) { ok = await updateForecast(species) && ok }
        return ok
    }

    /// The 5 days after the newest analysis, all from one run. The one on screen stays until the loop restarts.
    private func updateForecast(_ species: Species) async -> Bool {
        let track = engine[species], store = track.store
        guard let newest = (track.pending ?? track.window)?.newest else { return true }
        loading = species
        defer { onChange(); loading = nil }
        do {
            guard let (run, catalog) = try await NASAFeed.run(of: species, after: newest), let fields = store.forecast(run) else {
                engine.forecastStatus = "No forecast to show yet"
                return true
            }
            var queue = FieldWindow(newest: newest, run: run).forecast.map(\.step).filter { !fields.available.contains($0) }
            var problem: Error?
            await withTaskGroup(of: Download.self) { group in
                func addNext() {
                    guard !queue.isEmpty else { return }
                    let step = queue.removeFirst()
                    group.addTask { await Download(step) { try await NASAFeed.field($0, of: species, in: catalog, at: NASAFeed.address(of: run, for: species)) } }
                }
                for _ in 0..<NASAFeed.atOnce { addNext() }
                engine.forecastStatus = "Loading the forecast"
                var failed = 0
                for await download in group {
                    do { try fields.save(download.result.get(), for: download.step) } catch { problem = error; failed += 1 }
                    if failed < 6, engine.includesForecast, engine.show.species.contains(species) { addNext() }
                }
            }
            if Task.isCancelled { return false }
            engine.offer(FieldWindow(newest: newest), for: species)
            store.pruneForecasts(keeping: [track.window?.run, track.pending?.run].compactMap { $0 })
            if let problem { throw problem }
            engine.forecastStatus = nil
            // Left early because the choice changed.
            return queue.isEmpty
        } catch {
            if Task.isCancelled { return false }
            NSLog("Forecast update, %@: %@", species.name, String(describing: error))
            engine.forecastStatus = "The forecast did not load. Trying again soon"
            return false
        }
    }

    private func update(_ species: Species) async -> Bool {
        let track = engine[species], store = track.store
        loading = species
        defer { onChange(); loading = nil }
        do {
            let catalog = try await NASAFeed.catalog(of: species)
            (track.problem, track.failed) = (nil, [])
            let window = FieldWindow(newest: catalog.newest)
            // With nothing worth showing yet, switch now and fill in as fields arrive.
            if track.window.map({ store.missing(in: $0).count > Track.holesAllowed }) ?? true { engine.offer(window, for: species) }
            var queue = store.missing(in: window)
            if let playing = track.window, playing.newest == window.newest, engine.layers.contains(species) {
                let next = playing.bracket(at: engine.phase).a
                queue = queue.filter { $0 >= next } + queue.filter { $0 < next }
            }
            var problem: Error?
            await withTaskGroup(of: Download.self) { group in
                func addNext() {
                    guard !queue.isEmpty else { return }
                    let step = queue.removeFirst()
                    group.addTask { await Download(step) { try await NASAFeed.field($0, of: species, in: catalog) } }
                }
                for _ in 0..<NASAFeed.atOnce { addNext() }
                onChange()
                var failed = 0
                for await download in group {
                    do { try store.save(download.result.get(), for: download.step) } catch {
                        problem = error
                        failed += 1
                        if !Task.isCancelled { track.failed.insert(download.step) }
                    }
                    onChange()
                    if failed < 6, engine.show.species.contains(species) { addNext() }
                }
            }
            if Task.isCancelled { return false }
            engine.offer(window, for: species)
            if track.mayPrune, let shown = track.window { store.prune(before: window.oldest, except: shown) }
            if let problem { throw problem }
            // Left early because the choice changed.
            return queue.isEmpty
        } catch {
            if Task.isCancelled { return false }
            NSLog("Update, %@: %@", species.name, String(describing: error))
            track.problem = Self.reason(for: error)
            return false
        }
    }

    nonisolated static func reason(for error: Error) -> String {
        guard let error = error as? URLError else {
            return error is FeedError ? "NASA's server sent no usable data. Trying again soon" : "The data could not be saved. Trying again soon"
        }
        switch error.networkUnavailableReason {
        case .expensive, .constrained: return "Waiting for Wi-Fi to load NASA data"
        default: return error.code == .notConnectedToInternet ? "No internet connection. Trying again soon" : "NASA's server is not answering. Trying again soon"
        }
    }
}
