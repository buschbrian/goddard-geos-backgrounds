import AppKit
import QuartzCore

/// One borderless window per screen, above the system wallpaper and below the desktop icons.
@MainActor
final class Wallpaper: NSObject {
    private let window: NSWindow
    private let view = NSView()
    private let metal = CAMetalLayer()
    private let labels: LabelsLayer
    private let panels: PanelsLayer
    private let events: EventsLayer
    private let layout: Layout
    private let engine: Engine
    private let painter: Painter
    private var link: CADisplayLink?
    /// Set once the first pair's movement is ready, so that no frame works it out on the main thread.
    private var isReady = false

    init(screen: NSScreen, engine: Engine, painter: Painter, fadeIn: Bool) {
        self.engine = engine
        self.painter = painter
        let size = screen.frame.size
        layout = Layout(size: size, free: screen.visibleFrame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY))
        labels = LabelsLayer(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style)
        panels = PanelsLayer(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style)
        events = EventsLayer(pixelsPerPoint: screen.backingScaleFactor * layout.zoom, look: painter.style)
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
        events.isHidden = true
        events.place(layout)
        view.layer?.addSublayer(metal)
        view.layer?.addSublayer(events)
        view.layer?.addSublayer(labels)
        labels.place(layout)
        view.layer?.addSublayer(panels)
        panels.place(layout)

        window.contentView = view
        window.setFrame(screen.frame, display: false)
        window.animationBehavior = .none
        window.orderFront(nil)

        let link = view.displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        NotificationCenter.default.addObserver(self, selector: #selector(visibilityChanged),
                                               name: NSWindow.didChangeOcclusionStateNotification, object: window)
        link.isPaused = engine.paused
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
            guard let self, link != nil else { return }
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

    /// The slowest speed looks the same with fewer frames. onBattery holds a 120 Hz screen to 60.
    func setFrameRate(saving onBattery: Bool) {
        let slow = engine.secondsPerTurn > 600
        let rate: Float = if ProcessInfo.processInfo.isLowPowerModeEnabled { slow ? 15 : 30 }
            else if slow { 30 }
            else if onBattery { 60 }
            else { (window.screen?.maximumFramesPerSecond ?? 60) >= 120 ? 120 : 60 }
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: rate / 2, maximum: rate, preferred: rate)
    }

    func setLabels(visible: Bool) { labels.isHidden = !visible }

    func setPanels(visible: Bool) {
        panels.isHidden = !visible
        if visible { draw() }
    }

    /// Nil hides them.
    func setEvents(_ list: [NaturalEvent]?) {
        events.isHidden = list == nil
        guard let list else { return }
        events.events = list
        draw()
    }

    /// Nothing is drawn while other windows cover the desktop, or while paused.
    @objc func visibilityChanged() {
        link?.isPaused = engine.paused || !window.occlusionState.contains(.visible)
        if engine.paused { draw() }
    }

    /// Draws for the moment the frame will be seen, so late callbacks do not make the motion uneven.
    @objc private func tick(_ link: CADisplayLink) { draw(at: link.targetTimestamp) }

    private func draw(at time: CFTimeInterval = CACurrentMediaTime()) {
        guard isReady else { return }
        let moment = engine.advance(to: time)
        painter.present(moment, store: engine.store, second: moment.second.map { engine[$0].store }, layout: layout, on: metal, at: time)
        events.update(moment, at: engine.paused ? nil : time, secondsPerDay: engine.paused ? .infinity : engine.secondsPerTurn / 17)
        labels.update(moment, status: engine.status)
        panels.update(moment, stats: moment.layers.map { engine[$0].statistics })
    }

    func close() {
        link?.invalidate()
        link = nil
        NotificationCenter.default.removeObserver(self)
        window.close()
    }
}
