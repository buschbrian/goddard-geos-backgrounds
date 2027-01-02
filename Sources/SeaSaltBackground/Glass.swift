import AppKit
import QuartzCore

/// How much of the globe shows through the glass.
enum GlassStrength: String, CaseIterable, Sendable {
    case off, faint, medium, strong

    var name: String { rawValue.capitalized }
    /// Ink takes more from words than light does, so a light window gets less of it.
    func amount(isLight: Bool) -> Float {
        let light: Float = switch self {
        case .off: 0
        case .faint: 0.3
        case .medium: 0.5
        case .strong: 0.75
        }
        return isLight ? light * 0.7 : light
    }
}

/// A sheet of glass over the front window of Visual Studio Code, through which the globe behind it shows.
///
/// Nothing in that program is changed. The sheet is this app's own window: it lets every click through, follows the other
/// window about and lies just above it, so whatever covers that window covers the glass too. macOS tells any app where
/// windows and the pointer are, which program is in front and how long ago a key was pressed. This asks for nothing more: not
/// their titles, not what is in them, and not which key.
@MainActor
final class Glass: NSObject, CAMetalDisplayLinkDelegate {
    static let program = "com.microsoft.VSCode"

    private let engine: Engine
    var painter: Painter { didSet { if painter !== oldValue { prepared = nil } } }
    /// Each screen's frame, and where its globe is.
    var screens: [(frame: CGRect, layout: Layout)] = [] { didSet { redraw() } }
    var strength = GlassStrength.off { didSet { (chosenAt, share) = (.now, 1); redraw() } }
    /// On battery, unless the smoothest motion is chosen.
    var saving = false { didSet { pace() } }
    /// Steps back while that program is in use, so that words are easy to read, and is clear again after a pause.
    var fades = true { didSet { redraw() } }
    /// Seconds since a key, a click or a scroll, while that program is in front.
    var idle: () -> Double = {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == program else { return .infinity }
        return [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel].map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min()!
    }
    /// The processes whose front window gets the glass.
    var owners: () -> Set<Int> = { Set(NSRunningApplication.runningApplications(withBundleIdentifier: program).map { Int($0.processIdentifier) }) }

    let window: NSPanel
    private let view = NSView(), metal = CAMetalLayer()
    private var link: CAMetalDisplayLink?, timer: Timer?
    private(set) var over: CGWindowID = 0
    var isMoving: Bool { link != nil }
    private var movedAt = Date.distantPast, chosenAt = Date.distantPast, lamp: CGPoint?
    private var isInUse = false { didSet { if isInUse != oldValue { pace() } } }
    /// The share of the chosen strength that shows now, and when it was last brought nearer to where it is going.
    private(set) var share: Float = 1
    private var sharedAt: CFTimeInterval?
    private var goal: Float { isInUse ? 0.4 : 1 }
    /// What a still glass shows now, to draw it again only when that changes.
    private var drawn: Painter.Pane?
    private var prepared: Style?
    /// The credit, and what it was last written for.
    private(set) var credit: TextLine?
    private var credited: (look: Style, species: Species, isForecast: Bool, size: CGSize, scale: CGFloat)?
    /// What the last frame drawn was of, which the credit then says.
    private var shown: (species: Species, isForecast: Bool)?

    init(engine: Engine, painter: Painter) {
        (self.engine, self.painter) = (engine, painter)
        window = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.isFloatingPanel = false
        window.level = .normal
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        window.setAccessibilityElement(false)
        metal.device = painter.device
        metal.pixelFormat = .bgra8Unorm
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.isOpaque = false
        view.wantsLayer = true
        view.layer?.addSublayer(metal)
        window.contentView = view
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(follow), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(pace), name: NSWindow.didChangeOcclusionStateNotification, object: window)
    }

    /// The front window of these processes in macOS's list, which runs from front to back, and whether the glass already lies right on it.
    nonisolated static func find(in rows: [[String: Any]], owners: Set<Int>, glass: CGWindowID) -> (id: CGWindowID, box: CGRect, isCovered: Bool)? {
        let rows = rows.filter { $0[kCGWindowLayer as String] as? Int == 0 }
        func id(_ row: [String: Any]) -> CGWindowID { row[kCGWindowNumber as String] as? CGWindowID ?? 0 }
        for (i, row) in rows.enumerated() where owners.contains(row[kCGWindowOwnerPID as String] as? Int ?? -1) && id(row) != glass {
            // Small ones are menus and notes.
            guard let bounds = row[kCGWindowBounds as String] as? NSDictionary, let box = CGRect(dictionaryRepresentation: bounds), box.width > 380, box.height > 260 else { continue }
            return (id(row), box, i > 0 && id(rows[i - 1]) == glass)
        }
        return nil
    }

    /// The click that chose a strength does not count, so that the choice can be seen.
    nonisolated static func isInUse(idle: Double, sinceChosen: Double) -> Bool { idle < min(10, sinceChosen) }

    /// A share of the strength, some seconds nearer to its goal: back quickly, and clear again slowly. It gets there, so that a still glass can rest.
    nonisolated static func fade(_ share: Float, to goal: Float, after seconds: Double) -> Float {
        let next = goal + (share - goal) * Float(exp(-max(seconds, 0) / (goal < share ? 0.25 : 0.8)))
        return abs(next - goal) < 0.004 ? goal : next
    }

    /// Looks for the window and lies down on it: often while it moves, and seldom while the glass cannot be seen.
    @objc func follow() {
        timer?.invalidate()
        timer = nil
        guard strength != .off else { return leave() }
        defer {
            let next = Timer(timeInterval: movedAt.timeIntervalSinceNow > -0.6 ? 1 / 60 : over == 0 || !window.occlusionState.contains(.visible) ? 0.5 : 0.1, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.follow() } }
            RunLoop.main.add(next, forMode: .common)   // also while a menu is open
            timer = next
        }
        let owners = owners()
        guard !owners.isEmpty, let first = NSScreen.screens.first,
              let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let found = Self.find(in: rows, owners: owners, glass: CGWindowID(window.windowNumber)) else { return leave() }
        // Windows are listed from the top of the first screen, and placed from its foot.
        let frame = CGRect(x: found.box.minX, y: first.frame.maxY - found.box.maxY, width: found.box.width, height: found.box.height)
        if window.frame != frame || metal.drawableSize.width == 0 {
            movedAt = .now
            window.setFrame(frame, display: false)
        }
        fit()
        if over != found.id || !found.isCovered { window.order(.above, relativeTo: Int(found.id)) }
        over = found.id
        isInUse = fades && Self.isInUse(idle: idle(), sinceChosen: -chosenAt.timeIntervalSinceNow)
        let seen = painter.styleBehindGlass(isLight: isLight)
        if seen != prepared { (prepared, _) = (seen, painter.prepare(seen)) }
        sayCredit(seen, shown?.species ?? engine.species, isForecast: shown?.isForecast ?? false)
        pace()
        // Asked of a window no one can see, the layer makes the app wait.
        if link == nil, window.occlusionState.contains(.visible), let pane = pane(), pane != drawn, let drawable = metal.nextDrawable() { draw(pane, on: drawable, at: CACurrentMediaTime()) }
    }

    private func fit() {
        let scale = window.backingScaleFactor, size = CGSize(width: window.frame.width * scale, height: window.frame.height * scale)
        guard metal.drawableSize != size || metal.contentsScale != scale else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metal.contentsScale = scale
        metal.frame = CGRect(origin: .zero, size: window.frame.size)
        metal.drawableSize = size
        CATransaction.commit()
    }

    /// In the middle of the status bar, where that program keeps no words of its own. A third of the width is free there, and the most words that fit it are said.
    private func sayCredit(_ look: Style, _ species: Species, isForecast: Bool) {
        let size = window.frame.size, scale = window.backingScaleFactor
        if let credited, credited == (look, species, isForecast, size, scale) { return }
        credited = (look, species, isForecast, size, scale)
        let line = TextLine(size: 11, alpha: TextLine.quiet, scale: scale, theme: look.theme), all = CreditLine.underGlass(look, species, isForecast: isForecast)
        line.say(all.first { line.width(of: $0) < size.width / 3 } ?? all[all.count - 1])
        line.put(x: size.width / 2, baseline: 7, edge: .center)
        credit?.removeFromSuperlayer()
        view.layer?.addSublayer(line)
        credit = line
    }

    /// With each frame, so that no layer shows under the credit of another.
    func sayCredit(of moment: Engine.Moment, isLight: Bool) {
        shown = (moment.species, moment.run != nil)
        sayCredit(painter.styleBehindGlass(isLight: isLight), moment.species, isForecast: moment.run != nil)
    }

    private func leave() {
        over = 0
        pace()
        if window.isVisible { window.orderOut(nil) }
    }

    /// Something other than the window changed.
    func redraw() {
        drawn = nil
        follow()
    }

    /// It moves only while it can be seen, and not while paused.
    @objc private func pace() {
        guard over != 0, !engine.isStill || share != goal, window.occlusionState.contains(.visible) else {
            link?.invalidate()
            (link, sharedAt) = (nil, nil)
            return
        }
        let rate: Float = ProcessInfo.processInfo.isLowPowerModeEnabled ? 15 : saving || isInUse || engine.secondsPerDay > 20 && engine.flight == nil ? 30 : 60
        if link == nil {
            let link = CAMetalDisplayLink(metalLayer: metal)
            link.delegate = self
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: rate / 2, maximum: rate, preferred: rate)
    }

    nonisolated func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        MainActor.assumeIsolated {
            share = Self.fade(share, to: goal, after: update.targetPresentationTimestamp - (sharedAt ?? update.targetPresentationTimestamp))
            sharedAt = update.targetPresentationTimestamp
            guard var pane = pane() else { return }
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { (lamp, pane.lamp) = (nil, Painter.Pane.unlit) } else {
                // The light follows the pointer, a little behind the hand.
                let mouse = NSEvent.mouseLocation, to = CGPoint(x: mouse.x - window.frame.minX, y: window.frame.maxY - mouse.y), from = lamp ?? to
                lamp = CGPoint(x: from.x + (to.x - from.x) * 0.22, y: from.y + (to.y - from.y) * 0.22)
                pane.lamp = lamp!
            }
            draw(pane, on: update.drawable, at: update.targetPresentationTimestamp)
            if engine.isStill { pace() }
        }
    }

    /// The screen that holds most of the window. Its globe is the one behind the glass.
    private var screen: (frame: CGRect, layout: Layout)? {
        func shared(_ frame: CGRect) -> CGFloat { let r = frame.intersection(window.frame); return r.width * r.height }
        return screens.max { shared($0.frame) < shared($1.frame) }
    }

    /// Nothing tells another app whether VS Code is light or dark, so it is taken to match the Mac.
    private var isLight: Bool { NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua }

    private func pane() -> Painter.Pane? {
        guard let screen else { return nil }
        return Painter.Pane(box: CGRect(x: window.frame.minX - screen.frame.minX, y: screen.frame.maxY - window.frame.maxY, width: window.frame.width, height: window.frame.height),
                            screen: screen.frame.size, scale: window.backingScaleFactor, corner: window.frame == screen.frame ? 0 : 16, strength: strength.amount(isLight: isLight) * share, isLight: isLight, lamp: lamp ?? Painter.Pane.unlit)
    }

    private func draw(_ pane: Painter.Pane, on drawable: CAMetalDrawable, at time: CFTimeInterval) {
        guard let screen else { return }
        drawn = pane
        let moment = engine.advance(to: time)
        sayCredit(of: moment, isLight: pane.isLight)
        painter.present(pane, moment, store: engine.store, second: moment.second.map { engine[$0].store }, layout: screen.layout, drawable: drawable)
    }
}
