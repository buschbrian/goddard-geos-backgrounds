import AppKit
import QuartzCore

/// One borderless window per screen, above the system wallpaper and below the desktop icons.
@MainActor
final class Wallpaper: NSObject {
    private let window: NSWindow
    private let view = NSView()
    private let metal = CAMetalLayer()
    private let labels: LabelsLayer
    private let layout: Layout
    private let engine: Engine
    private let painter: Painter
    private var link: CADisplayLink?

    init(screen: NSScreen, engine: Engine, painter: Painter) {
        self.engine = engine
        self.painter = painter
        let size = screen.frame.size
        layout = Layout(size: size, free: screen.visibleFrame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY))
        labels = LabelsLayer(pixelsPerPoint: screen.backingScaleFactor)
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
        metal.pixelFormat = .bgra8Unorm
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.isOpaque = true
        metal.contentsScale = screen.backingScaleFactor
        metal.drawableSize = CGSize(width: size.width * screen.backingScaleFactor, height: size.height * screen.backingScaleFactor)
        view.wantsLayer = true
        view.frame = CGRect(origin: .zero, size: size)
        metal.frame = view.bounds
        labels.frame = view.bounds
        view.layer?.addSublayer(metal)
        view.layer?.addSublayer(labels)
        labels.place(layout)

        window.contentView = view
        window.setFrame(screen.frame, display: false)
        window.orderFront(nil)

        let link = view.displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        NotificationCenter.default.addObserver(self, selector: #selector(visibilityChanged),
                                               name: NSWindow.didChangeOcclusionStateNotification, object: window)
        tick()
    }

    func setFrameRate(_ rate: Float) {
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: rate / 2, maximum: rate, preferred: rate)
    }

    func setLabels(visible: Bool) { labels.isHidden = !visible }

    /// Nothing is drawn while other windows cover the desktop, or while paused.
    @objc func visibilityChanged() {
        link?.isPaused = engine.paused || !window.occlusionState.contains(.visible)
        if engine.paused { tick() }
    }

    @objc private func tick() {
        let moment = engine.advance(to: CACurrentMediaTime())
        painter.present(moment, store: engine.store, layout: layout, on: metal)
        labels.update(moment, status: engine.status)
    }

    func close() {
        link?.invalidate()
        NotificationCenter.default.removeObserver(self)
        window.close()
    }
}
