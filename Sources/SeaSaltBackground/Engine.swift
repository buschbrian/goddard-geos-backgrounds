import Foundation

/// Decides what every screen shows: which layer, where the loop is, which fields, how the globe is turned.
@MainActor
final class Engine {
    struct Moment {
        var species = Species.salt
        var phase: Double
        var window: FieldWindow?
        var label: String?
        var longitude: Double
        /// During a visit to a city. The longitude is then that of the visit.
        var view: Flight.View?
        var saltOpacity: Double
        /// Nil shows every place at night.
        var sun: Sun?
        /// Set while the sun is that of this moment and not of the data.
        var now: Date?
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
    /// Called when the numbers of a layer are worked out.
    var onStatistics: () -> Void = {} { didSet { tracks.values.forEach { $0.statistics.onFinish = onStatistics } } }
    /// On screen now: one layer, or two at the same time.
    private(set) var layers: [Species]
    var species: Species { layers[0] }
    private(set) var phase = 0.0
    /// Turns of the globe before this loop. A loop with a forecast is more than one turn.
    private var turned = 0.0
    private(set) var lastTime: CFTimeInterval?
    /// The value under the home's name in words, made once for each field.
    var homeWords = HomeWords()
    private var opacity = 0.0, captions = 1.0
    private var paths: [Path] = []
    /// Seconds the fade has waited for movement.
    private var waited = 0.0
    private var shown: (a: ModelStep, b: ModelStep, mix: Double)?

    var secondsPerDay = 8.0
    /// The analysis from its first field to its last, and one turn of the globe.
    var secondsPerTurn: Double { secondsPerDay * Double((FieldWindow.count - 1) * ModelStep.seconds) / 86_400 }
    var paused = false
    var flight: Flight?
    /// For Reduce Motion: a fade in place of a flight, and no day that sweeps round.
    var cutsFlights = false {
        didSet {
            // Turned on during a flight, what is left of it is a cut too.
            guard cutsFlights, let old = flight, !old.isCut else { return }
            guard !old.isReturning else { return flight = old.next.map { Flight(to: $0, isCut: true) } }
            flight = Flight(to: old.place, isCut: true)
            flight!.seek(1)
        }
    }
    var daylight = Daylight.off
    /// The present time. A still may give another.
    var now: () -> Date = { .now }
    private var sunPath = SunPath()
    /// The last time shown. The sun stays there while the loop waits for a field.
    private var lit: Date?
    /// Nothing changes until something is chosen.
    var isStill: Bool { paused && flight == nil }
    /// Off keeps the globe still while the data goes on.
    var turnsGlobe = true
    /// About what is on screen.
    var status: String? { layers.lazy.compactMap { self.tracks[$0]!.status }.first }
    /// About every layer in use.
    var statuses: [String] { choice.species.compactMap { tracks[$0]!.status } }
    /// Shown in the menu only.
    var forecastStatus: String?

    /// What is chosen in the subject. One that the subject does not have brings its own subject.
    var show: Show {
        get { choice.show }
        set { choice = Choice(newValue, in: choice.subject, last: choice.last, offer: choice.offer) }
    }
    var choice: Choice {
        didSet {
            let chosen = show != .together && choice.species.contains(species) ? [species] : first(of: choice)
            wanted = chosen == layers ? nil : chosen
            forecastStatus = nil
            if wanted != nil { prepareMotion(of: chosen, at: phase) }
        }
    }
    /// Taking turns starts with the first layer that has its data.
    private func first(of choice: Choice) -> [Species] {
        choice.show == .together ? choice.species : [choice.species.first { tracks[$0]?.isReady ?? false } ?? choice.species[0]]
    }
    /// The choice with another subject, as it was left. The first time, that is its first layer already here, so that it starts no download if it can.
    func choice(in subject: Subject) -> Choice {
        let shows = subject.shows.filter(choice.offer.includes), here = shows.first { $0 != .turns && $0.species.allSatisfy { tracks[$0]?.isReady ?? false } }
        return Choice(choice.last[subject] ?? here ?? shows[0], in: subject, last: choice.last, offer: choice.offer)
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

    /// Length of this loop, where 1 is the analysis.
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

    /// For a still and for tests, which may ask for any layer.
    convenience init(stores: [FieldStore], show: Show = .salt, includesForecast: Bool = false) {
        self.init(stores: stores, choice: Choice(show, offer: Offer(unconfirmed: .on, unchecked: .on)), includesForecast: includesForecast)
    }

    init(stores: [FieldStore], choice: Choice, includesForecast: Bool = false) {
        let tracks = Dictionary(uniqueKeysWithValues: stores.map { ($0.species, Track(store: $0, includesForecast: includesForecast)) })
        self.includesForecast = includesForecast
        self.tracks = tracks
        self.choice = choice
        layers = []
        layers = first(of: choice)
        if layers.count > 1 { align() }
        settle()
        // Begun here, it goes on while the app sets up its drawing.
        prepareMotion(of: layers, at: phase)
    }

    // MARK: First load

    /// With this many intervals ahead the date moves at full speed. NASA sends fields slower than they play.
    private static let ease = 8
    private var loaded: (layers: [Species], window: FieldWindow, stored: [Int], ranges: [ClosedRange<Int>])?
    private var shownTracks: [Track] { layers.map { tracks[$0]! } }
    private var isFilling: Bool { shownTracks.contains(where: \.isFilling) }

    /// Both fields of an interval are here. With orFailed, or NASA would not give them. A run is used only with a few forecast fields missing.
    private func isHere(_ i: Int, in window: FieldWindow, orFailed: Bool = false) -> Bool {
        [i, i + 1].map(window.oldest.advanced(by:)).allSatisfy { step in
            shownTracks.allSatisfy { $0.store.has(window.id(step)) || orFailed && (step > window.newest || $0.willNotCome(step)) }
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
        if let loaded, loaded.layers == layers, loaded.window == window, loaded.stored == stored { return loaded.ranges }
        var ranges: [ClosedRange<Int>] = []
        for i in 0...window.intervals where shownTracks.allSatisfy({ $0.store.has(window.id(window.oldest.advanced(by: i))) }) {
            if let last = ranges.last, last.upperBound == i - 1 { ranges[ranges.count - 1] = last.lowerBound...i } else { ranges.append(i...i) }
        }
        loaded = (layers, window, stored, ranges)
        // New fields may be the next to play, so their movement is worked out before then.
        prepareMotion(of: layers, at: phase)
        return ranges
    }

    /// The run that will play from the next restart on.
    var nextRun: ForecastRun? { layers.count > 1 ? common(layers)?.run : track.pending?.run }

    /// Two layers show only days that both have: the newest both offer, else the one with the fewest fields to wait for.
    /// They show a forecast only from a run that both have and that meets those days.
    private func common(_ layers: [Species]) -> FieldWindow? {
        guard let window = days(layers, of: layers.map { tracks[$0]!.offered }) else { return nil }
        guard includesForecast else { return window }
        let runs = layers.map { tracks[$0]!.store.runs(after: window.newest) }
        return FieldWindow(newest: window.newest, run: runs[0].first { run in runs.allSatisfy { $0.contains(run) } })
    }

    /// The days of common, before any forecast.
    private func days(_ layers: [Species], of offers: [[FieldWindow]]) -> FieldWindow? {
        let all = offers.joined().sorted { $0.newest > $1.newest }
        // One may be a few fields ahead of the other, so this is not always a day that either offers.
        if let last = all.first?.newest {
            let here = layers.map { tracks[$0]!.store.available }, both = here.dropFirst().reduce(here[0]) { $0.intersection($1) }
            for window in both.filter({ $0 <= last }).sorted(by: >).prefix(FieldWindow.count).map({ FieldWindow(newest: $0) })
            where layers.allSatisfy({ tracks[$0]!.isNearlyWhole(window) }) { return window }
        }
        if let shared = all.first(where: { window in offers.allSatisfy { $0.contains(window) } }) { return shared }
        func holes(_ window: FieldWindow) -> Int { layers.map { max(tracks[$0]!.holes(in: window) - Track.holesAllowed, 0) }.reduce(0, +) }
        return all.min { holes($0) < holes($1) }
    }

    /// Reads on another thread what offering these days asks of the forecasts on disk, so that the offer waits for no field.
    func readJoins(offering next: [Species: FieldWindow]) async {
        guard includesForecast else { return }
        var asked = next.map { ($0.key, $0.value.newest) }
        for both in [layers, choice.show == .together ? choice.species : []] where both.count > 1 {
            let now = both.map { tracks[$0]!.offered }, then = both.map { [next[$0]].compactMap { $0 } + tracks[$0]!.offered }
            for window in [days(both, of: now), days(both, of: then)] { if let window { asked += both.map { ($0, window.newest) } } }
        }
        for (species, newest) in asked { await tracks[species]?.store.readJoins(after: newest) }
    }

    /// Only while the layers on screen are invisible.
    private func align() {
        guard let window = common(layers) else { return }
        for layer in layers { tracks[layer]!.show(window) }
    }

    /// Read for the next layer before it shows, as its numbers are.
    var homeCell: GridCell?

    private func prepareMotion(of layers: [Species], at phase: Double) {
        let shared = layers.count > 1 ? common(layers) : nil
        for layer in layers { tracks[layer]!.prepareMotion(at: phase, in: shared, home: homeCell) }
    }

    subscript(species: Species) -> Track { tracks[species]! }
    /// Layers not chosen now, in the order of the menu.
    var others: [Species] { Species.allCases.filter { !choice.species.contains($0) && tracks[$0] != nil && choice.offer.includes($0) } }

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
        (opacity, waited) = (0, 0)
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
        guard !choice.species.contains(species), !layers.contains(species) else { return }
        let folder = self[species].store.folder
        let result = Result { try FileManager.default.removeItem(at: folder) }
        // Reads the folder again, whatever is left in it.
        tracks[species] = Track(store: try FieldStore(species: species, folder: folder), includesForecast: includesForecast)
        tracks[species]!.statistics.onFinish = onStatistics
        try result.get()
    }

    /// The layer after this one, if it has its data.
    private var next: [Species] {
        if show == .together { return choice.species }
        let turns = choice.species
        guard let i = turns.firstIndex(of: species) else { return [species] }
        return [(1...turns.count).map { turns[(i + $0) % turns.count] }.first { tracks[$0]?.isReady ?? false } ?? species]
    }

    /// Only while the layer on screen is invisible.
    private func change(to next: [Species]) {
        waited = 0
        if next != layers {
            for layer in layers where !next.contains(layer) { tracks[layer]!.leaveOther() }
            // One chosen and given up before it was shown has some too.
            for track in tracks.values where !next.contains(track.species) {
                track.motions.clear()
                track.store.keepOpen([])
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

    /// The date in words, made once for each field because it is asked for at every frame.
    private var dated: (step: ModelStep, hours: Int, label: String)?

    /// Sets the movement across a new pair, once. Arriving halfway through would make the salt jump.
    /// While nothing is visible yet, it is worked out in the background and the fade waits for it: false until then.
    /// The first frame never waits, because a still has no other.
    private func takeMotion(from a: ModelStep, in window: FieldWindow, elapsed: Double, isFirst: Bool) -> Bool {
        let around = (-1...1).map(a.advanced(by:)).filter { $0 >= window.oldest && $0 < window.last }.map(window.pair)
        if opacity < 0.01, !paused, !isFirst, waited < 0.25 {
            for track in shownTracks { track.motions.prepare(around) }
            if shownTracks.contains(where: { $0.motions.isPreparing(around) }) {
                waited += max(elapsed, 1.0 / 240)
                paths = []
                return false
            }
        }
        waited = 0
        MotionCache.fill(shownTracks.flatMap { track in around.map { (track.motions, $0) } })
        paths = shownTracks.map(\.motions).map { motions in
            Path(before: a > window.oldest ? motions.now(window.pair(a.advanced(by: -1))) : nil,
                 across: motions.now(window.pair(a)),
                 // A forecast must not bend the path between two analyses.
                 after: a.advanced(by: 1) < window.last && a.advanced(by: 1) != window.newest ? motions.now(window.pair(a.advanced(by: 1))) : nil)
        }
        // Ready well before they are needed, including across the restart of the loop.
        let ahead = (2...4).map(a.advanced(by:))
        for track in shownTracks { track.motions.prepare(ahead.filter { $0 < window.last }.map(window.pair)) }
        let isEnding = ahead.contains { $0 >= window.last }
        if isEnding { prepareMotion(of: next, at: 0) }
        // The date moves on while the old layer fades out.
        if let wanted { prepareMotion(of: wanted, at: phase) } else if !isEnding {
            let near = Set((-1...5).map { window.id(a.advanced(by: $0)) })
            for track in shownTracks { track.store.keepOpen(near) }
        }
        return true
    }

    /// The two fields to draw, if every layer on screen has both. In a still, a field exactly at its own time needs no other.
    private func drawable(at phase: Double, in window: FieldWindow, still: Bool) -> (a: ModelStep, b: ModelStep, mix: Double)? {
        func isHere(_ step: ModelStep) -> Bool { shownTracks.allSatisfy { $0.window == window && $0.store.field(window.id(step)) != nil } }
        let pair = window.bracket(at: phase)
        if isHere(pair.a), isHere(pair.b) { return pair }
        guard still else { return nil }
        for (step, distance) in [(pair.a, pair.mix), (pair.b, 1 - pair.mix)] where distance < 1e-6 && isHere(step) { return (step, step, 0) }
        return nil
    }

    func advance(to now: CFTimeInterval) -> Moment {
        // Hidden or asleep time does not count, so the loop resumes where it was.
        // A second screen may ask for a slightly earlier moment. Stepping back for it keeps both on time.
        let gap = now - (lastTime ?? now)
        let elapsed = gap > 0.25 ? 1.0 / 60 : max(gap, -0.05), isFirst = lastTime == nil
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
        // With two layers, a field missing from one hides both.
        var gapFade = 1.0
        if let window, let pair = drawable(at: phase, in: window, still: paused || isFirst) {
            isWaiting = false
            if shown?.a == pair.a && !paths.isEmpty || takeMotion(from: pair.a, in: window, elapsed: elapsed, isFirst: isFirst) { target = wanted == nil && !leaving ? 1 : 0 }
            shown = pair
            // Before a field that is missing the picture is gone by the time of the last one, so it never stands under another date.
            // During a first load the loop waits there instead.
            let i = window.oldest.distance(to: pair.a) + 1
            if !paused, !isFirst, pair.b > pair.a, i < window.intervals, !isHere(i, in: window), !isFilling || isPassable(i, in: window) { gapFade = min((1 - pair.mix) * 2, 1) }
        } else {
            (shown, paths, opacity) = (nil, [], 0)
        }
        // While paused there is one picture and no later frame to finish a fade.
        opacity = paused ? target : opacity + (target - opacity) * (1 - exp(-max(elapsed, 0) * (wanted == nil ? 2.5 : 8)))

        var longitude = -150 - 360 * (phase * span + turned)
        if flight != nil {
            longitude = flight!.advance(by: elapsed, longitude: longitude)
            if flight!.isOver { flight = flight!.next.map { Flight(to: $0, isCut: cutsFlights) } }
        }

        // The last field is 30 days or more from the first, so fade between them instead of blending them.
        let edge = min(phase, 1 - phase) * span / 0.01
        let loopFade = min(max(edge, 0), 1)
        let field = isWaiting ? nil : window?.shown(at: phase)
        let hours = species.hours
        if field?.step != dated?.step || field?.step.offset != dated?.step.offset || hours != dated?.hours { dated = field.map { ($0.step, hours, $0.step.label(hours: hours)) } }
        if !isWaiting { lit = window?.date(at: phase) }
        let time = daylight.time(shown: lit, now: self.now(), secondsPerDay: secondsPerDay, reducesMotion: cutsFlights)
        return Moment(species: species, phase: phase, window: window, label: dated?.label,
                      longitude: longitude, view: flight?.view,
                      saltOpacity: opacity * gapFade * loopFade * loopFade * (3 - 2 * loopFade), sun: sunPath.follow(time.map(Sun.init), elapsed: paused ? nil : elapsed), now: daylight == .now ? time : nil,
                      pair: shown, path: paths.first, second: layers.count > 1 ? layers[1] : nil,
                      secondPath: paths.count > 1 ? paths[1] : nil, top: layers.count > 1 ? Species.sharedTop : nil,
                      run: field?.run, captions: captions, isWaiting: isWaiting, loaded: loadedRanges())
    }
}
