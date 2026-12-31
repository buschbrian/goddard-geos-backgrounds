import Foundation

/// Keeps every layer in use current. Downloads a few fields at a time, in the order they will play.
@MainActor
final class Updater {
    private let engine: Engine
    private var task: Task<Void, Never>?
    private var nap: Task<Void, Never>?
    private var work: Task<Bool, Never>?
    private var loading: Species?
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
