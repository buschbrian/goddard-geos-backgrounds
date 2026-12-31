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
    private let layout: Layout
    private let engine: Engine
    private let painter: Painter
    private var link: CADisplayLink?

    init(screen: NSScreen, engine: Engine, painter: Painter, fadeIn: Bool) {
        self.engine = engine
        self.painter = painter
        let size = screen.frame.size
        layout = Layout(size: size, free: screen.visibleFrame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY))
        labels = LabelsLayer(pixelsPerPoint: screen.backingScaleFactor)
        panels = PanelsLayer(pixelsPerPoint: screen.backingScaleFactor)
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        super.init()

        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.canHide = false
        window.hasShadow = false
        window.backgroundColor = .black

        metal.device = painter.device
        metal.pixelFormat = .bgr10a2Unorm
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.isOpaque = true
        metal.contentsScale = screen.backingScaleFactor
        metal.maximumDrawableCount = 2
        view.wantsLayer = true
        view.frame = CGRect(origin: .zero, size: size)
        view.layer?.backgroundColor = .black
        metal.frame = layout.drawn(in: size)
        metal.drawableSize = CGSize(width: metal.frame.width * screen.backingScaleFactor, height: metal.frame.height * screen.backingScaleFactor)
        labels.frame = view.bounds
        view.layer?.addSublayer(metal)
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
        tick()
        if fadeIn { fade() }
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
        CATransaction.setCompletionBlock { [window] in
            window.isOpaque = true
            window.backgroundColor = .black
        }
        view.layer?.add(animation, forKey: "fade")
        CATransaction.commit()
    }

    /// Fast enough that the globe moves about a pixel per frame. More frames than that look the same.
    func setFrameRate(saving: Bool) {
        let pixelsPerSecond = 2 * .pi * layout.radius * metal.contentsScale / engine.secondsPerTurn
        let rate: Float = pixelsPerSecond > 60 && !saving ? 60 : pixelsPerSecond > 15 ? 30 : 15
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: rate / 2, maximum: rate, preferred: rate)
    }

    func setLabels(visible: Bool) { labels.isHidden = !visible }

    func setPanels(visible: Bool) {
        panels.isHidden = !visible
        if visible { tick() }
    }

    /// Nothing is drawn while other windows cover the desktop, or while paused.
    @objc func visibilityChanged() {
        link?.isPaused = engine.paused || !window.occlusionState.contains(.visible)
        if engine.paused { tick() }
    }

    @objc private func tick() {
        let moment = engine.advance(to: CACurrentMediaTime())
        painter.present(moment, store: engine.store, layout: layout, on: metal)
        labels.update(moment, status: engine.status)
        panels.update(moment, stats: engine.statistics)
    }

    func close() {
        link?.invalidate()
        NotificationCenter.default.removeObserver(self)
        window.close()
    }
}
