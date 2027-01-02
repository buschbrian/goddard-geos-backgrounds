import Foundation

/// How current one layer is, for the menu.
struct Freshness: Equatable {
    /// The newest analysis field on this Mac.
    var newest: ModelStep?
    /// Fields on this Mac, of the newest 30 days.
    var here: Int
    /// When NASA last answered about this layer, since the app started.
    var checked: Date?
    /// Nil for a layer that is not kept current, and while a check is under way.
    var next: Date?
    /// One plain sentence without a period.
    var state: String

    /// The least current of the layers shown, in words. Nil until one is whole, because its download then says more.
    static func summary(_ all: [Freshness], in zone: TimeZone = .current) -> (title: String, times: String)? {
        guard !all.isEmpty, all.allSatisfy({ $0.here == FieldWindow.count }), let oldest = all.min(by: { ($0.newest?.date ?? .distantPast) < ($1.newest?.date ?? .distantPast) }) else { return nil }
        let clock = DateFormatter()
        clock.locale = .current
        clock.timeZone = zone
        clock.setLocalizedDateFormatFromTemplate("jmm")
        var times: [String] = []
        if let checked = all.compactMap(\.checked).min() { times.append("Checked at \(clock.string(from: checked))") }
        if let next = oldest.next { times.append("\(times.isEmpty ? "Next" : "next") check at \(clock.string(from: next))") }
        return ("Data: " + oldest.state, times.isEmpty ? "Checking now" : times.joined(separator: ", "))
    }
}

/// Keeps every layer in use current. Downloads a few fields at a time, in the order they will play.
@MainActor
final class Updater {
    private let engine: Engine
    private var task: Task<Void, Never>?
    private var nap: Task<Void, Never>?
    private var work: Task<Bool, Never>?
    /// The layer a check or download is about now, and with it any layer loaded side by side.
    private(set) var loading: Species?
    private var beside: [Species] = []
    private var choices = 0
    /// What this pass of downloads was begun for.
    private var passSpecies: [Species] = []
    /// The layers on screen are done, and the others are loading.
    private var isBehind = false
    /// The others were left when the layer on screen was due for a check.
    private var isCutShort = false
    /// A check was asked for while another was under way.
    private var isAskedAgain = false
    private var lastSuccess: ContinuousClock.Instant?
    private var next: Date?
    var onChange: () -> Void = {}
    /// Layers already here stay current while another is on screen, until nobody has looked at them for 30 days.
    var keepsOtherLayers = true
    /// New fields are stored packed.
    var compresses = false

    private let feed: NASAFeed
    // Tests replace these three.
    /// Waits this many seconds.
    var rest: @MainActor (Double) async -> Void = { _ = try? await Task.sleep(for: .seconds($0)) }
    var now: () -> Date = { .now }
    /// Bytes the Mac can make free for a folder.
    var room: (URL) -> Int64 = {
        (try? $0.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? .max
    }

    init(engine: Engine, feed: NASAFeed = NASAFeed()) { (self.engine, self.feed) = (engine, feed) }

    func start() {
        task = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                guard let self else { return }
                let choices = self.choices
                (self.isAskedAgain, self.next) = (false, nil)
                let work = Task { await self.update() }
                self.work = work
                let ok = await work.value
                if self.choices != choices { failures = 0; continue }
                if !ok, self.isAskedAgain { failures = 0; continue }
                failures = ok ? 0 : failures + 1
                let seconds = ok ? (self.isCutShort ? 0 : self.wait) : Double(Self.minutes(afterFailures: failures) * 60)
                if ok { self.lastSuccess = .now }
                self.next = self.now().addingTimeInterval(seconds)
                let nap = Task { await self.rest(seconds) }
                self.nap = nap
                await nap.value
                self.nap = nil
                if nap.isCancelled { failures = 0 }
            }
        }
    }

    // MARK: When to check

    /// 1, 2, 4, 8, then every 15. The cap comes before the shift, which overflows after 63 failures.
    nonisolated static func minutes(afterFailures failures: Int) -> Int { min(1 << min(failures - 1, 4), 15) }

    /// When NASA usually has the field after this one. Analyses come in sets of 6 hours that end at 03, 09, 15 and 21 UTC,
    /// two fields of a layer at a time.
    nonisolated static func due(after newest: ModelStep, of species: Species = .salt) -> Date {
        // The last of a field's half-hours is listed about 6 hours after the field's end.
        guard species.isModel else { return newest.advanced(by: 1).date.addingTimeInterval(Double(ModelStep.seconds / 2) + 6 * 3600) }
        let set = 21_600.0, field = newest.advanced(by: 1).date.timeIntervalSince1970
        let end = ((field - 10_800) / set).rounded(.up) * set + 10_800
        let hour = Int(end) % 86_400 / 3600
        return Date(timeIntervalSince1970: end + lag[hour, default: 7] * 3600)
    }
    /// Hours from the end of a set to its fields on the server.
    nonisolated private static let lag: [Int: Double] = [3: 8, 9: 5.75, 15: 6.5, 21: 5.75]

    /// Seconds to the next check: when the next field is due, then every 15 minutes, and hourly once it is 3 hours late.
    /// Never more than 3 hours, in case NASA's times change or the Mac's clock is wrong.
    nonisolated static func wait(after newest: ModelStep, of species: Species = .salt, now: Date) -> Double {
        let left = due(after: newest, of: species).timeIntervalSince(now)
        return left > 0 ? min(max(left, 60), 10_800) : left > -10_800 ? 900 : 3600
    }
    private var wait: Double {
        engine.choice.species.compactMap { species in engine[species].store.available.max().map { Self.wait(after: $0, of: species, now: now()) } }.min() ?? 3600
    }

    /// Called when the Mac wakes or the network returns. Does nothing if data was checked in the last 10 minutes.
    func checkSoon() {
        if let lastSuccess, lastSuccess.duration(to: .now) < .seconds(600) { return }
        if let nap { nap.cancel() } else { isAskedAgain = true }
    }

    /// Called when another layer or subject is chosen. A pass under way goes on if the same has to be loaded, as for rain in another subject.
    func choiceChanged() {
        if nap != nil || passSpecies != engine.choice.species { checkNow() }
    }

    /// Called when what has to be loaded changes, the forecast is turned on or off, or someone asks.
    func checkNow() {
        choices += 1
        nap?.cancel()
        // A pass begun for another choice, or one that has come to the others, must not hold up what was just chosen. Its finished fields stay.
        if isBehind || passSpecies != engine.choice.species { work?.cancel() }
    }

    /// Stops loading a layer that is not on screen, so that it can be removed.
    func stop(_ species: Species) async {
        guard isBehind, loading == species, let work else { return }
        checkNow()
        _ = await work.value
    }

    // MARK: How current it is

    func freshness(of species: Species) -> Freshness {
        let track = engine[species], newest = track.store.available.max()
        let inUse = engine.choice.species.contains(species) || isKept(track)
        var state: String {
            if loading == species || beside.contains(species), track.here < FieldWindow.count { return "Loading, \(track.here) of \(FieldWindow.count) fields" }
            guard let newest else { return inUse ? track.problem ?? "Waiting to load" : "Not downloaded" }
            if !inUse { return track.isReady ? "Not updated since it was last shown" : "Partly downloaded, goes on when shown" }
            if let problem = track.problem { return problem }
            if track.isFilling { return "Partly downloaded" }
            if track.checked == nil { return "Not checked yet" }
            return now().timeIntervalSince(Self.due(after: newest, of: species)) > 10_800 ? "NASA's next fields are late" : "Up to date"
        }
        return Freshness(newest: newest, here: track.here, checked: track.checked, next: inUse ? next : nil, state: state)
    }

    /// Begun or whole, and looked at in the last 30 days. After that none of its days would be shown again anyway.
    /// A layer once chosen goes on loading behind the one on screen.
    private func isKept(_ track: Track) -> Bool {
        keepsOtherLayers && (!track.store.available.isEmpty || track.store.wasShown) && now().timeIntervalSince(track.store.lastShown) < Double(FieldWindow.count * ModelStep.seconds)
    }

    // MARK: Downloads

    func update() async -> Bool {
        passSpecies = engine.choice.species
        isCutShort = false
        let choice = choices
        // The layer on screen comes first.
        let layers = engine.choice.species.filter(engine.layers.contains) + engine.choice.species.filter { !engine.layers.contains($0) }
        var ok = true
        // Two layers shown together load side by side, since a field missing from one hides both.
        for group in engine.show == .together ? [engine.choice.species] : layers.map({ [$0] }) where group.allSatisfy(engine.choice.species.contains) {
            for species in group { engine[species].store.markShown() }
            ok = await update(group) && ok
        }
        var trouble: (species: Species, words: String)?
        for species in layers where engine.includesForecast && species.hasForecast && engine.choice.species.contains(species) {
            let isWell = await updateForecast(species)
            if !isWell, trouble == nil, let words = engine.forecastStatus { trouble = (species, words) }
            ok = isWell && ok
        }
        // One that loaded does not hide that another did not.
        if let trouble, engine.choice.species.contains(trouble.species) { engine.forecastStatus = trouble.words }
        // The others wait until all is well with these, and one that fails is tried again at the next check.
        // Whole ones take a moment. Then the one with the least to go.
        isBehind = true
        defer { isBehind = false }
        let due = now().addingTimeInterval(wait)
        for species in engine.others.sorted(by: { engine[$0].here > engine[$1].here }) where ok && choices == choice && !isCutShort && !Task.isCancelled && isKept(engine[species]) {
            _ = await update([species], isShown: false, until: due)
            // Also after the last of them, or the check would wait once more.
            isCutShort = now() >= due
            if !engine.layers.contains(species), !engine.choice.species.contains(species) { engine[species].takePending() }
        }
        return ok
    }

    /// Fields to get for one layer, all of the analysis or all of one run.
    private struct Job {
        let species: Species, track: Track, catalog: Catalog, window: FieldWindow
        var run: ForecastRun?
    }

    /// Gets these fields, a few at once, in this order. True if nothing is left to ask for now, and any problem for each layer.
    /// Stops when the choice of layers changes, a field cannot be saved, or six fail with none arriving between them.
    private func download(_ steps: [(job: Job, step: ModelStep)], while goesOn: () -> Bool, each: () async -> Void) async -> (isWhole: Bool, problems: [Species: Error]) {
        guard let first = steps.first else { return (true, [:]) }
        let jobs = Dictionary(steps.map { ($0.job.species, $0.job) }) { a, _ in a }, feed = feed
        // Leave the Mac 1 GB, and never download what cannot be saved.
        guard room(first.job.track.store.folder) > Int64(steps.count * FieldStore.fileSize) + 1_000_000_000 else {
            return (false, jobs.mapValues { _ in CocoaError(.fileWriteOutOfSpace) })
        }
        var queue = steps[...], failures: [(species: Species, id: FieldID, error: Error)] = [], arrived = 0, inARow = 0, unsaved: Error?
        await withTaskGroup(of: Download.self) { group in
            func addNext() {
                guard let (job, step) = queue.popFirst() else { return }
                let species = job.species, catalog = job.catalog, address = job.run.map { NASAFeed.address(of: $0, for: species) }
                group.addTask { await Download(step, of: species) { try await feed.field($0, of: species, in: catalog, at: address) } }
            }
            for _ in 0..<NASAFeed.atOnce(first.job.species) { addNext() }
            await each()
            for await download in group {
                let job = jobs[download.species]!, track = job.track, id = FieldID(step: download.step, run: job.run)
                switch download.result {
                case .success(let field):
                    let packed = compresses ? await Task.detached(priority: .utility) { FieldStore.pack(field) }.value : nil
                    do { try (id.run.map(track.store.forecast) ?? track.store)?.save(field, for: id.step, packed: packed) } catch {
                        unsaved = error
                        group.cancelAll()
                        return
                    }
                    track.arrived(id)
                    (arrived, inARow) = (arrived + 1, 0)
                case .failure(let error):
                    if Task.isCancelled { continue }
                    failures.append((track.species, id, error))
                    inARow += 1
                    if id.run == nil { track.failed.insert(id.step) }
                }
                await each()
                if inARow < 6, !Task.isCancelled, goesOn() { addNext() }
            }
        }
        if Task.isCancelled { return (false, [:]) }
        if let unsaved { return (false, jobs.mapValues { _ in unsaved }) }
        for case let (species, id, error as FeedError) in failures {
            // An error page counts against a field only if the server was well enough to send others.
            if case .badReply = error, arrived == 0 { continue }
            jobs[species]!.track.refuse(id, now: now())
        }
        // One that is left alone for a while is not a problem.
        let open = failures.filter { jobs[$0.species]!.track.mayAsk($0.id, now: now()) }.map { ($0.species, $0.error) }
        // Not empty if it left early because the choice changed.
        return (queue.isEmpty && open.isEmpty, Dictionary(open) { a, _ in a })
    }

    /// The 5 days after the newest analysis, all from one run. The one on screen stays until the loop restarts.
    private func updateForecast(_ species: Species) async -> Bool {
        let track = engine[species], store = track.store
        guard let newest = (track.pending ?? track.window)?.newest else { return true }
        loading = species
        defer { loading = nil; onChange() }
        // A reply may land just after another layer was chosen.
        func say(_ words: String?) { if engine.choice.species.contains(species) { engine.forecastStatus = words } }
        do {
            guard let (run, catalog) = try await feed.run(of: species, after: newest), let fields = store.forecast(run) else {
                say(track.window?.run == nil ? "No forecast to show yet" : "No newer forecast yet")
                return true
            }
            let window = FieldWindow(newest: newest, run: run), job = Job(species: species, track: track, catalog: catalog, window: window, run: run)
            let steps = track.queue(window.forecast.filter { !fields.available.contains($0.step) }, now: now()).map { (job: job, step: $0.step) }
            let (isWhole, problems) = await download(steps, while: { engine.includesForecast && engine.choice.species.contains(species) }) { say("Loading the forecast") }
            if Task.isCancelled { return false }
            await engine.readJoins(offering: [species: window])
            if Task.isCancelled { return false }
            engine.offer(FieldWindow(newest: newest), for: species)
            store.pruneForecasts(keeping: [track.window?.run, track.pending?.run].compactMap { $0 })
            if let problem = problems[species] { throw problem }
            say(nil)
            return isWhole
        } catch {
            if Task.isCancelled { return false }
            NSLog("Forecast update, %@: %@", species.name, String(describing: error))
            say("The forecast did not load. Trying again soon")
            return false
        }
    }

    private func update(_ layers: [Species], isShown: Bool = true, until due: Date = .distantFuture) async -> Bool {
        (loading, beside) = (layers.first, layers)
        defer { (loading, beside) = (nil, []); onChange() }
        func fail(_ species: Species, _ error: Error) {
            NSLog("Update, %@: %@", species.name, String(describing: error))
            engine[species].problem = Self.reason(for: error)
        }
        var jobs: [Job] = []
        for species in layers {
            let track = engine[species]
            do {
                let catalog = try await feed.catalog(of: species)
                if Task.isCancelled { return false }
                // NASA's catalog can step back, as its servers do not all change at once. Whole days that are here stay.
                // A lone field from later cannot be the end of anything, because what lies between is not on the server.
                let window = ([track.window, track.pending].compactMap { $0 }.filter(track.isNearlyWhole) + [FieldWindow(newest: catalog.newest)]).max { $0.newest < $1.newest }.map { FieldWindow(newest: $0.newest) }!
                track.store.ignore(after: window.newest)
                track.load(window, from: catalog, now: now())
                // With nothing worth showing yet, switch now and fill in as fields arrive.
                if track.window.map({ track.holes(in: $0) > Track.holesAllowed }) ?? true {
                    await engine.readJoins(offering: [species: window])
                    if Task.isCancelled { return false }
                    engine.offer(window, for: species)
                }
                jobs.append(Job(species: species, track: track, catalog: catalog, window: window))
            } catch {
                if Task.isCancelled { return false }
                fail(species, error)
            }
        }
        // In the order they will play, the same time of both layers together, and what was refused before at the end.
        let next = layers.contains(where: engine.layers.contains) ? engine.window?.bracket(at: engine.phase).a : nil
        var steps: [(job: Job, step: ModelStep)] = [], again: [(job: Job, step: ModelStep)] = []
        for job in jobs {
            let missing = job.track.store.missing(in: job.window).filter { (job.catalog.first...job.catalog.newest).contains($0) }
            for id in job.track.queue(missing.map { FieldID(step: $0) }, now: now()) {
                if job.track.failed.contains(id.step) { again.append((job, id.step)) } else { steps.append((job, id.step)) }
            }
        }
        func inOrder(_ steps: [(job: Job, step: ModelStep)]) -> [(job: Job, step: ModelStep)] {
            let all = steps.enumerated().sorted { ($0.element.step, $0.offset) < ($1.element.step, $1.offset) }.map(\.element)
            guard let next, jobs.allSatisfy({ $0.window.newest == engine.window?.newest }) else { return all }
            return all.filter { $0.step >= next } + all.filter { $0.step < next }
        }
        let (isWhole, problems) = await download(inOrder(steps) + inOrder(again), while: { isShown ? layers.contains(where: engine.choice.species.contains) : now() < due }) {
            // Days that are no longer loaded give way to the new ones.
            for job in jobs where job.track.isFilling && job.track.window?.newest != job.window.newest {
                await engine.readJoins(offering: [job.species: job.window])
                engine.offer(job.window, for: job.species)
            }
            onChange()
        }
        await engine.readJoins(offering: Dictionary(jobs.map { ($0.species, $0.window) }) { a, _ in a })
        if Task.isCancelled { return false }
        for job in jobs {
            engine.offer(job.window, for: job.species)
            if job.track.mayPrune, let shown = job.track.window { job.track.store.prune(before: job.window.oldest, except: shown) }
            if let problem = problems[job.species] { fail(job.species, problem) }
        }
        return isWhole && problems.isEmpty && jobs.count == layers.count
    }

    nonisolated static func reason(for error: Error) -> String {
        guard let error = error as? URLError else {
            if error is FeedError { return "NASA's server sent no usable data. Trying again soon" }
            return (error as? CocoaError)?.code == .fileWriteOutOfSpace ? "The disk is nearly full. New data waits for room" : "The data could not be saved. Trying again soon"
        }
        switch error.networkUnavailableReason {
        case .expensive, .constrained: return "Waiting for Wi-Fi to load NASA data"
        default: break
        }
        switch error.code {
        case .notConnectedToInternet: return "No internet connection. Trying again soon"
        // A network that wants a sign-in, or a Mac with the wrong date.
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .secureConnectionFailed:
            return "No secure connection. Check the network's sign-in page and the Mac's clock"
        default: return "NASA's server is not answering. Trying again soon"
        }
    }
}
