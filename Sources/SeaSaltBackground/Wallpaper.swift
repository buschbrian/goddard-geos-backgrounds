import AppKit
import QuartzCore

/// One borderless window per screen, above the system wallpaper and below the desktop icons.
@MainActor
final class Wallpaper: NSObject, CAMetalDisplayLinkDelegate {
    private let window: NSWindow
    private let view = NSView()
    private let metal = CAMetalLayer()
    private let labels: LabelsLayer
    private let panels: PanelsLayer
    private let events: EventsLayer
    private let places: PlacesLayer
    private let satellites: SatellitesLayer
    private let caption: NowCaption
    private var showsPanels = true, showsHomeValue = true
    private let home: Place?
    private let forecast: ForecastWord
    private let credit: CreditLine, positionsCredit: PositionsCredit
    private let layout: Layout
    /// Whether the legend and the numbers stand beside the globe, where they can change places.
    var hasSides: Bool { layout.flanks != nil }
    /// Whether there is room for the words about what is shown as it is now.
    var hasNow: Bool { layout.now != nil }
    let textSizes: Set<TextSize>, globeSizes: Set<GlobeSize>
    private let engine: Engine
    private let painter: Painter
    /// Only while frames follow one another. The layer gives out no drawables of its own as long as it has one.
    private var link: CAMetalDisplayLink?
    private var frameRate = CAFrameRateRange.default
    private var saving = false, isFlying = false
    /// Satellites follow the real time, so they move on while everything else is paused.
    private var satelliteTimer: Timer?, satelliteStep = 0.25, saysMissing = false, lastMoment: Engine.Moment?
    private var isClosed = false
    /// Set once the first pair's movement is ready, so that no frame works it out on the main thread.
    private var isReady = false

    init(screen: NSScreen, engine: Engine, painter: Painter, arrangement: Arrangement, own: [Place], cities: CityDensity, hasNow: Bool, fadeIn: Bool) {
        self.engine = engine
        self.painter = painter
        home = own.first(where: \.isHome)
        engine.homeCell = home.map(GridCell.init)
        let size = screen.frame.size, free = screen.visibleFrame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        layout = Layout(size: size, free: free, arrangement: arrangement, hasNow: hasNow)
        (textSizes, globeSizes) = (Layout.textSizes(size: size, free: free, arrangement), Layout.globeSizes(size: size, free: free, arrangement))
        labels = LabelsLayer(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style)
        panels = PanelsLayer(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style, home: home)
        events = EventsLayer(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style)
        places = PlacesLayer(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style, own: own, cities: cities)
        satellites = SatellitesLayer(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style)
        caption = NowCaption(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style)
        forecast = ForecastWord(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style, layout: layout)
        credit = CreditLine(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style, layout: layout)
        positionsCredit = PositionsCredit(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style, layout: layout)
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        super.init()

        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.canHide = false
        window.hasShadow = false
        window.backgroundColor = NSColor(cgColor: painter.style.theme.pageColor)

        metal.device = painter.device
        metal.pixelFormat = .bgr10a2Unorm
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.isOpaque = true
        metal.contentsScale = screen.backingScaleFactor
        metal.maximumDrawableCount = 3
        view.wantsLayer = true
        view.frame = CGRect(origin: .zero, size: size)
        view.layer?.backgroundColor = painter.style.theme.pageColor
        metal.frame = layout.drawn(in: size)
        metal.drawableSize = CGSize(width: metal.frame.width * screen.backingScaleFactor, height: metal.frame.height * screen.backingScaleFactor)
        layout.cover(labels, size: size)
        layout.cover(panels, size: size)
        layout.cover(events, size: size)
        layout.cover(places, size: size)
        for layer in [satellites, satellites.trails, caption] { layout.cover(layer, size: size) }
        satellites.setTracks(nil)
        satellites.place(layout)
        caption.place(layout)
        places.place(layout)
        events.isHidden = true
        events.place(layout)
        view.layer?.addSublayer(metal)
        view.layer?.addSublayer(satellites.trails)
        view.layer?.addSublayer(places)
        view.layer?.addSublayer(events)
        view.layer?.addSublayer(satellites)
        view.layer?.addSublayer(caption)
        view.layer?.addSublayer(labels)
        labels.place(layout)
        view.layer?.addSublayer(panels)
        layout.cover(forecast, size: size)
        view.layer?.addSublayer(forecast)
        layout.cover(credit, size: size)
        view.layer?.addSublayer(credit)
        layout.cover(positionsCredit, size: size)
        view.layer?.addSublayer(positionsCredit)
        panels.place(layout)

        window.contentView = view
        window.setFrame(screen.frame, display: false)
        window.animationBehavior = .none
        window.orderFront(nil)

        NotificationCenter.default.addObserver(self, selector: #selector(visibilityChanged),
                                               name: NSWindow.didChangeOcclusionStateNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(homeValuesArrived), name: HomeCache.arrived, object: nil)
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

    /// Every frame a fast screen can show. The slowest speed looks the same with fewer.
    nonisolated static func framesPerSecond(screen: Int, slow: Bool, saving: Bool, lowPower: Bool) -> Float {
        if lowPower { return slow ? 15 : 30 }
        if slow { return 30 }
        return screen >= 120 && !saving ? Float(screen) : 60
    }

    /// Saving holds a fast screen to about 60.
    func setFrameRate(saving: Bool) {
        (self.saving, isFlying) = (saving, engine.flight != nil)
        let rate = Self.framesPerSecond(screen: window.screen?.maximumFramesPerSecond ?? 60, slow: engine.secondsPerDay > 20 && engine.flight == nil,
                                        saving: saving, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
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
    func setSatellites(_ tracks: [SatelliteTrack]?, hasAnswer: Bool) {
        satellites.setTracks(tracks)
        saysMissing = hasAnswer
        matchSatelliteTimer()
        draw()
    }

    /// Only while the desktop shows and no frames follow one another.
    private func matchSatelliteTimer() {
        let runs = hasNow && link == nil && !isClosed && window.occlusionState.contains(.visible)
        guard runs != (satelliteTimer != nil) else { return }
        satelliteTimer?.invalidate()
        satelliteTimer = !runs ? nil : .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if let self, let moment = self.lastMoment { self.updateNames(moment, at: nil) } }
        }
        satelliteTimer?.tolerance = 0.5
    }

    /// The names on the globe, and what is said about those shown as they are now.
    private func updateNames(_ moment: Engine.Moment, at time: CFTimeInterval?) {
        let now = Date.now, knows = satellites.knows(now)
        if hasNow {
            caption.update(knows ? [SatellitesLayer.thing] : [], credits: knows ? [SatellitesLayer.credit] : [], at: now, day: moment.globeDay,
                           missing: saysMissing && !knows && !satellites.isHidden ? SatellitesLayer.missing : nil)
        }
        positionsCredit.update(shows: knows, showsPanels: !labels.isHidden, hasEvents: !events.isHidden, caption: caption.words)
        satellites.arrange(moment, now: now, at: time, every: satelliteStep, secondsPerDay: engine.paused ? .infinity : engine.secondsPerDay, showsWords: !labels.isHidden, caption: caption.words,
                           events: events, places: places)
    }

    /// Names still fade for a moment after a visit ends.
    private var restsFrom: CFTimeInterval = 0
    private func isStill(at time: CFTimeInterval) -> Bool { engine.isStill && time >= restsFrom }

    /// Nothing is drawn while other windows cover the desktop, or while paused.
    @objc func visibilityChanged() {
        let isStill = isStill(at: CACurrentMediaTime())
        if isStill || !window.occlusionState.contains(.visible) {
            link?.invalidate()
            link = nil
        } else if link == nil {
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
        if isStill { draw() }
    }

    /// One picture now. A running link shows any change with its next frame, and a covered desktop is drawn when it is uncovered.
    private func draw() {
        guard isReady, link == nil, window.occlusionState.contains(.visible), let drawable = metal.nextDrawable() else { return }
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
        // One for the whole frame. Each layer's own then costs next to nothing.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let moment = engine.advance(to: time)
        if engine.flight != nil { restsFrom = time + 1 }
        let moves = isStill(at: time) ? nil : time
        painter.present(moment, store: engine.store, second: moment.second.map { engine[$0].store }, layout: layout, on: metal, drawable: drawable)
        if isFlying != (engine.flight != nil) { setFrameRate(saving: saving) }
        places.note = showsHomeValue && !places.isHidden ? home.flatMap { engine.homeNote(moment, at: $0) } : nil
        setOpacity(Float(moment.view?.opacity ?? 1))
        // An empty globe says why, whatever else is hidden.
        let hidden = !showsPanels && !moment.isWaiting
        if labels.isHidden != hidden { labels.isHidden = hidden }
        updateNames(moment, at: moves)
        forecast.update(moment, showsPanels: !hidden)
        lastMoment = moment
        credit.update(showsPanels: !hidden)
        events.showsPanels = !hidden
        labels.update(moment, status: engine.status)
        panels.update(moment, stats: moment.layers.map { engine[$0].statistics }, homes: moment.layers.map { engine[$0].home })
    }

    /// The globe with its names, over the page. The events fade their own.
    private func setOpacity(_ opacity: Float) {
        guard metal.opacity != opacity else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in [metal, places] { layer.opacity = opacity }
        CATransaction.commit()
    }

    func close() {
        isClosed = true
        link?.invalidate()
        link = nil
        matchSatelliteTimer()
        NotificationCenter.default.removeObserver(self)
        window.close()
    }
}
