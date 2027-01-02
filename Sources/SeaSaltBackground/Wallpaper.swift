import AppKit
import QuartzCore

/// One borderless window per screen, above the system wallpaper and below the desktop icons.
@MainActor
final class Wallpaper: NSObject, CAMetalDisplayLinkDelegate {
    let window: NSWindow
    private let view = NSView()
    /// Gone while nothing of the wallpaper can be seen, and its drawables with it. Its last frame then stays in front of its place.
    private(set) var metal: CAMetalLayer?
    private let still = CALayer(), drawn: CGRect, scale: CGFloat, pixels: CGSize
    var picture: IOSurface? { still.contents as? IOSurface }
    private var stillTime: CFTimeInterval?, hiddenAt: CFTimeInterval = 0, rest: Timer?, isAsleep = false
    /// Counts the layers, so that news of a frame is never taken for news of another layer's. And the frames drawn on this one.
    private var generation = 0, fresh = 0, swap: Timer?
    /// Calls back once macOS has shown the frame.
    var whenShown: (CAMetalDrawable, @escaping () -> Void) -> Void = { drawable, done in
        drawable.addPresentedHandler { if $0.presentedTime > 0 { DispatchQueue.main.async(execute: done) } }
    }
    /// The globe as a picture, or nil without room for one.
    lazy var makeStill: (Engine.Moment) -> IOSurface? = { [unowned self] in painter.still($0, store: engine.store, second: $0.second.map { engine[$0].store }, layout: layout, in: drawn, scale: scale, size: pixels) }
    /// Drawn behind the picture, with no words about it yet. They come when the picture goes.
    private var unsaid: (moment: Engine.Moment, time: CFTimeInterval?)?
    /// Whether other windows cover all of it.
    lazy var isCovered: () -> Bool = { [window] in !window.occlusionState.contains(.visible) }
    /// Whether its screen is off, for a wake that nothing told of.
    lazy var isScreenOff: () -> Bool = { [screenID] in CGDisplayIsAsleep(screenID) != 0 }
    private var isHidden: Bool { isAsleep || isCovered() }
    /// What was last drawn, and how many frames, for the tests.
    private(set) var last: (moment: Engine.Moment, count: Int)?
    private let labels: LabelsLayer
    private let panels: PanelsLayer
    private let events: EventsLayer
    private let places: PlacesLayer
    private let satellites: SatellitesLayer
    private let words: SatelliteWords
    private var showsPanels = true, showsHomeValue = true
    private let home: Place?
    private let forecast: ForecastWord
    private let credit: CreditLine
    private let present: NowLine
    let layout: Layout
    /// With the card of a satellite, which takes the room under the title.
    private let besideCard: Layout
    var frame: CGRect { window.frame }
    /// Whether the legend and the numbers stand beside the globe, where they can change places.
    var hasSides: Bool { layout.flanks != nil }
    let textSizes: Set<TextSize>, globeSizes: Set<GlobeSize>
    private let engine: Engine, screenID: UInt32
    private let painter: Painter
    /// Only while frames follow one another. The layer gives out no drawables of its own as long as it has one.
    private var link: CAMetalDisplayLink?
    private(set) var frameRate = CAFrameRateRange.default
    private var saving = false, isPressed = false, isFlying = false
    /// Satellites follow the real time, so they move on while everything else is paused.
    private var satelliteTimer: Timer?, satelliteStep = 0.25, saysMissing = false, lastMoment: Engine.Moment?
    private var isClosed = false
    /// Set once the first pair's movement is ready, so that no frame works it out on the main thread.
    private var isReady = false

    /// The tests give a box of their own to stand in for the screen.
    init(screen: NSScreen, box: CGRect? = nil, engine: Engine, painter: Painter, arrangement: Arrangement, own: [Place], cities: CityDensity, fadeIn: Bool) {
        (self.engine, screenID) = (engine, ScreenShape(screen).id)
        self.painter = painter
        home = own.first(where: \.isHome)
        engine.homeCell = home.map(GridCell.init)
        let frame = box ?? screen.frame, size = frame.size, free = (box ?? screen.visibleFrame).offsetBy(dx: -frame.minX, dy: -frame.minY)
        layout = Layout(size: size, free: free, arrangement: arrangement)
        besideCard = layout.making(room: true)
        (textSizes, globeSizes) = (Layout.textSizes(size: size, free: free, arrangement), Layout.globeSizes(size: size, free: free, arrangement))
        labels = LabelsLayer(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style)
        panels = PanelsLayer(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style, home: home)
        events = EventsLayer(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style)
        places = PlacesLayer(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style, own: own, cities: cities)
        satellites = SatellitesLayer(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style)
        words = SatelliteWords(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style, layout: layout)
        forecast = ForecastWord(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style, layout: layout)
        credit = CreditLine(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style, layout: layout)
        present = NowLine(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style, layout: layout)
        drawn = layout.drawn(in: size)
        scale = screen.backingScaleFactor * Lighter.detail(isOn: painter.isLighter, size: size, scale: screen.backingScaleFactor)
        pixels = CGSize(width: (drawn.width * scale).rounded(), height: (drawn.height * scale).rounded())
        window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        super.init()

        window.isReleasedWhenClosed = false
        window.level = box != nil ? .normal : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.canHide = false
        window.hasShadow = false
        window.backgroundColor = NSColor(cgColor: painter.style.theme.pageColor)

        view.wantsLayer = true
        view.frame = CGRect(origin: .zero, size: size)
        view.layer?.backgroundColor = painter.style.theme.pageColor
        layout.cover(labels, size: size)
        layout.cover(panels, size: size)
        layout.cover(events, size: size)
        layout.cover(places, size: size)
        for layer in [satellites, satellites.trails, words] { layout.cover(layer, size: size) }
        satellites.setTracks(nil)
        satellites.place(layout)
        places.place(layout)
        events.isHidden = true
        events.place(layout)
        still.frame = drawn
        still.isOpaque = true
        still.isHidden = true
        view.layer?.addSublayer(still)
        unpack()
        view.layer?.addSublayer(satellites.trails)
        view.layer?.addSublayer(places)
        view.layer?.addSublayer(events)
        view.layer?.addSublayer(satellites)
        view.layer?.addSublayer(labels)
        labels.place(layout)
        view.layer?.addSublayer(panels)
        layout.cover(forecast, size: size)
        view.layer?.addSublayer(forecast)
        layout.cover(credit, size: size)
        view.layer?.addSublayer(credit)
        layout.cover(present, size: size)
        view.layer?.addSublayer(present)
        view.layer?.addSublayer(words)
        panels.place(layout)

        window.contentView = view
        window.setFrame(frame, display: false)
        window.animationBehavior = .none
        window.orderFront(nil)

        NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged),
                                               name: NSWindow.didChangeOcclusionStateNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(homeValuesArrived), name: HomeCache.arrived, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screensSlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screensWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)
        start()
        if fadeIn { fade() }
    }

    /// The first frame waits for its movement, worked out in the background. Later screens find it ready.
    private func start() {
        for layer in engine.layers { engine[layer].prepareMotion(at: engine.phase) }
        let motions = engine.layers.map { engine[$0].motions }
        guard motions.contains(where: \.isPreparing) else {
            isReady = true
            return draw()
        }
        Task { [weak self] in
            for cache in motions { await cache.prepared() }
            guard let self, !isClosed else { return }
            isReady = true
            draw()
        }
    }

    /// Fades over the old desktop picture. The layer itself stays opaque, so a skipped animation still ends visible.
    private func fade() {
        window.isOpaque = false
        window.backgroundColor = .clear
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 0
        animation.toValue = 1
        animation.duration = 2
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [window, page = NSColor(cgColor: painter.style.theme.pageColor)] in
            window.isOpaque = true
            window.backgroundColor = page
        }
        view.layer?.add(animation, forKey: "fade")
        CATransaction.commit()
    }

    /// Every frame a fast screen can show. The slowest speed looks the same with fewer, and a Mac under pressure is spared.
    nonisolated static func framesPerSecond(screen: Int, slow: Bool, saving: Bool, lowPower: Bool, isLighter: Bool = false, isPressed: Bool = false) -> Float {
        if lowPower { return slow ? 15 : 30 }
        if slow || isPressed || isLighter && saving { return 30 }
        return screen >= 120 && !saving && !isLighter ? Float(screen) : 60
    }

    /// Saving holds a fast screen to about 60, and pressure every screen to 30.
    func setFrameRate(saving: Bool, isPressed: Bool) {
        (self.saving, self.isPressed, isFlying) = (saving, isPressed, engine.flight != nil)
        let rate = Self.framesPerSecond(screen: window.screen?.maximumFramesPerSecond ?? 60, slow: engine.secondsPerDay > 20 && engine.flight == nil,
                                        saving: saving, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, isLighter: painter.isLighter, isPressed: isPressed)
        frameRate = CAFrameRateRange(minimum: rate / 2, maximum: rate, preferred: rate)
        link?.preferredFrameRateRange = frameRate
        satelliteStep = ProcessInfo.processInfo.isLowPowerModeEnabled ? 2 : 0.25
    }

    /// Paused, nothing else would draw the values just read.
    @objc private func homeValuesArrived() { if engine.paused { draw() } }

    /// The model's value under the home's name.
    func setHomeValue(visible: Bool) {
        showsHomeValue = visible
        draw()
    }

    /// Names of cities on the globe.
    func setPlaces(visible: Bool) {
        places.isHidden = !visible
        if visible { draw() }
    }

    func setPanels(visible: Bool) {
        showsPanels = visible
        panels.isHidden = !visible
        labels.isHidden = !visible
        events.showsPanels = visible
        draw()
    }

    /// Nil hides them.
    func setEvents(_ list: [NaturalEvent]?) {
        events.isHidden = list == nil
        guard let list else { return }
        events.events = list
        draw()
    }

    /// Nil hides them. Before the center's first answer, nothing is said about positions that are missing.
    func setSatellites(_ tracks: [SatelliteTrack]?, hasAnswer: Bool, isUnanswered: Bool) {
        satellites.setTracks(tracks)
        (saysMissing, words.isUnanswered) = (hasAnswer, isUnanswered)
        matchSatelliteTimer()
        draw()
    }

    /// Only while the desktop shows and no frames follow one another.
    private func matchSatelliteTimer() {
        let runs = !satellites.isHidden && link == nil && !isClosed && window.occlusionState.contains(.visible)
        guard runs != (satelliteTimer != nil) else { return }
        satelliteTimer?.invalidate()
        satelliteTimer = !runs ? nil : .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let self, let moment = self.lastMoment { self.updateNames(moment, at: nil) } }
        }
        satelliteTimer?.tolerance = 0.5
    }

    /// The names on the globe, and what is said about the satellites.
    private func updateNames(_ moment: Engine.Moment, at time: CFTimeInterval?) {
        let now = Date.now, knows = satellites.knows(now)
        words.update(moment, at: now, knows: knows, isMissing: saysMissing && !knows && !satellites.isHidden, showsPanels: !labels.isHidden, hasEvents: !events.isHidden,
                     describing: satellites.described) { satellites.card(at: now) }
        if panels.makesRoom != words.isCard {
            let layout = words.isCard ? besideCard : layout
            labels.place(layout)
            panels.place(layout)
            events.place(layout)
            satellites.place(layout)
            panels.makesRoom = words.isCard
        }
        let taken = satellites.isHidden ? [] : words.taken + [labels, panels, forecast, credit, present, events].flatMap(\.lineFrames)
        satellites.arrange(moment, now: now, at: time, every: satelliteStep, secondsPerDay: engine.paused ? .infinity : engine.secondsPerDay, showsWords: !labels.isHidden, words: taken,
                           events: events, places: places)
    }

    /// Names still fade for a moment after a visit ends.
    private var restsFrom: CFTimeInterval = 0
    private func isStill(at time: CFTimeInterval) -> Bool { engine.isStill && time >= restsFrom }

    /// Nothing is drawn while other windows cover the desktop, or while paused.
    @objc func visibilityChanged() {
        let isStill = isStill(at: CACurrentMediaTime())
        if !isHidden { unpack() } else if rest == nil { beginRest() }
        if isStill || isHidden {
            link?.invalidate()
            link = nil
        } else if link == nil, let metal {
            // It hands over a drawable that is ready and the time that frame will be seen. Asking the layer for one at 120 Hz
            // held the main thread until the next refresh, on every frame.
            let link = CAMetalDisplayLink(metalLayer: metal)
            link.delegate = self
            link.preferredFrameLatency = 2
            link.preferredFrameRateRange = frameRate
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        matchSatelliteTimer()
        if isStill || isHidden { draw() }
    }

    // MARK: Out of sight

    @objc private func screensSlept() { isAsleep = true; visibilityChanged() }
    @objc private func screensWoke() { isAsleep = false; visibilityChanged() }
    /// A window that comes into view is on a screen that is awake, whether or not the wake was told.
    @objc private func occlusionChanged() {
        if !isCovered() { isAsleep = false }
        visibilityChanged()
    }

    /// Hidden for a second, the last frame is kept as a picture and every drawable goes. Nothing says that the desktop is about to be seen,
    /// so the picture has to be right at any time: when the glass or another screen moves the globe on, it is drawn again.
    private func beginRest() {
        hiddenAt = CACurrentMediaTime()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, CACurrentMediaTime() - self.hiddenAt > 1 else { return }
                if self.isAsleep, !self.isCovered(), !self.isScreenOff() { return self.screensWoke() }
                guard self.isHidden, self.isReady else { return }
                if self.picture == nil || self.stillTime != self.engine.lastTime { self.keepStill() }
            }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        rest = timer
    }

    private func keepStill() {
        // At the time the globe is at already, so that this does not move it.
        let time = engine.lastTime ?? CACurrentMediaTime()
        var new: IOSurface?
        draw(at: time) { new = makeStill($0); return new != nil }
        stillTime = new == nil ? nil : time
        guard let new else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        still.contents = new
        still.isHidden = false
        // A smaller drawable size alone would leave drawables behind. They go with their layer.
        metal?.removeFromSuperlayer()
        metal = nil
        CATransaction.commit()
    }

    /// Ready to draw again, behind the picture. That goes when the first new frame is on the screen.
    private func unpack() {
        rest?.invalidate()
        rest = nil
        guard metal == nil else { return }
        (generation, fresh) = (generation + 1, 0)
        if picture != nil { awaitNewFrame() }
        let metal = CAMetalLayer()
        metal.device = painter.device
        metal.pixelFormat = .bgr10a2Unorm
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.isOpaque = true
        metal.contentsScale = window.backingScaleFactor
        metal.maximumDrawableCount = 3
        metal.frame = drawn
        metal.drawableSize = pixels
        metal.opacity = still.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.layer?.insertSublayer(metal, below: still)
        CATransaction.commit()
        self.metal = metal
    }

    /// News of the first frame can fail to come, and a paused globe draws no other. So every half second, until the picture is gone: with fewer than
    /// two frames drawn, one more, and with two, the last of them has had its time and the picture goes without the news.
    private func awaitNewFrame() {
        swap?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.picture != nil, !self.isHidden else { return timer.invalidate() }
                if self.fresh < 2 { self.draw() } else { self.dropStill(for: self.generation) }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        swap = timer
    }

    private func dropStill(for shown: Int) {
        guard shown == generation, picture != nil, !isHidden, metal != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        still.isHidden = true
        still.contents = nil
        if let unsaid { say(unsaid.moment, at: unsaid.time) }
        CATransaction.commit()
    }

    /// One picture now. A running link shows any change with its next frame.
    private func draw() {
        guard isReady, link == nil else { return }
        // One made while covered has no frame yet, and could be seen the next moment.
        if isHidden { return picture == nil && last != nil ? () : keepStill() }
        guard let drawable = metal?.nextDrawable() else { return }
        draw(on: drawable, at: CACurrentMediaTime())
    }

    /// Draws for the moment the frame will be seen, so late callbacks do not make the motion uneven.
    nonisolated func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        MainActor.assumeIsolated {
            guard isReady else { return }
            draw(on: update.drawable, at: update.targetPresentationTimestamp)
            // Paused, the globe moves only for a visit. Then it is still again.
            if isStill(at: update.targetPresentationTimestamp) { visibilityChanged() }
        }
    }

    private func draw(on drawable: CAMetalDrawable, at time: CFTimeInterval) {
        if picture != nil {
            whenShown(drawable) { [weak self, generation] in MainActor.assumeIsolated { self?.dropStill(for: generation) } }
        }
        fresh += 1
        draw(at: time) {
            painter.present($0, store: engine.store, second: $0.second.map { engine[$0].store }, layout: layout, in: drawn, scale: scale, drawable: drawable)
            return picture == nil
        }
    }

    /// The globe, in the way given, and everything over it if that globe is the one in front.
    private func draw(at time: CFTimeInterval, globe: (Engine.Moment) -> Bool) {
        // One for the whole frame. Each layer's own then costs next to nothing.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let moment = engine.advance(to: time)
        if engine.flight != nil { restsFrom = time + 1 }
        let moves = isStill(at: time) ? nil : time
        last = (moment, (last?.count ?? 0) + 1)
        let isInFront = globe(moment)
        if isFlying != (engine.flight != nil) { setFrameRate(saving: saving, isPressed: isPressed) }
        if isInFront { say(moment, at: moves) } else { unsaid = (moment, moves) }
    }

    /// Everything over the globe.
    private func say(_ moment: Engine.Moment, at time: CFTimeInterval?) {
        unsaid = nil
        places.note = showsHomeValue && !places.isHidden ? home.flatMap { engine.homeNote(moment, at: $0) } : nil
        setOpacity(Float(moment.view?.opacity ?? 1))
        // An empty globe says why, whatever else is hidden.
        let hidden = !showsPanels && !moment.isWaiting
        if labels.isHidden != hidden { labels.isHidden = hidden }
        updateNames(moment, at: time)
        forecast.update(moment, showsPanels: !hidden)
        lastMoment = moment
        credit.update(moment, showsPanels: !hidden)
        present.update(moment, showsPanels: !hidden)
        events.showsPanels = !hidden
        labels.update(moment, status: engine.status)
        panels.update(moment, stats: moment.layers.map { engine[$0].statistics }, homes: moment.layers.map { engine[$0].home })
    }

    /// The globe with its names, over the page. The events fade their own.
    private func setOpacity(_ opacity: Float) {
        guard places.opacity != opacity else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in [metal, still, places] { layer?.opacity = opacity }
        CATransaction.commit()
    }

    func close() {
        isClosed = true
        link?.invalidate()
        link = nil
        rest?.invalidate()
        swap?.invalidate()
        matchSatelliteTimer()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        window.close()
    }
}
