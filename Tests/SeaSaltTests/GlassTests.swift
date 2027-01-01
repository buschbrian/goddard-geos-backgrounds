import AppKit
import ImageIO
import SaltCore
import Testing
import UniformTypeIdentifiers
@testable import SeaSaltBackground

private func row(_ id: CGWindowID, _ owner: Int, _ box: CGRect, layer: Int = 0) -> [String: Any] {
    [kCGWindowNumber as String: id, kCGWindowOwnerPID as String: owner, kCGWindowLayer as String: layer, kCGWindowBounds as String: box.dictionaryRepresentation]
}

@Test func theGlassFindsTheFrontWindow() {
    let big = CGRect(x: 10, y: 40, width: 1200, height: 800), other = CGRect(x: 90, y: 60, width: 900, height: 700), small = CGRect(x: 0, y: 0, width: 300, height: 200)
    // Front to back: a menu, a note, another program, and two windows.
    let rows = [row(1, 7, big, layer: 101), row(2, 7, small), row(3, 8, other), row(4, 7, big), row(5, 7, other)]
    let found = Glass.find(in: rows, owners: [7], glass: 99)
    #expect(found?.id == 4 && found?.box == big && found?.isCovered == false)
    // The glass lies right on it, or something has come between them.
    #expect(Glass.find(in: [rows[2], row(99, 7, big), rows[3]], owners: [7], glass: 99)?.isCovered == true)
    #expect(Glass.find(in: [row(99, 7, big), rows[2], rows[3]], owners: [7], glass: 99)?.isCovered == false)
    #expect(Glass.find(in: rows, owners: [9], glass: 99) == nil && Glass.find(in: [], owners: [7], glass: 99) == nil)
}

/// Red, green, blue and alpha at a point of the glass, 0 to 1, as macOS blends them.
private struct Sheet {
    let bytes: [UInt8], width: Int
    init(_ image: CGImage) { (bytes, width) = ([UInt8](image.dataProvider!.data! as Data), image.width) }
    func at(_ x: Int, _ y: Int) -> (r: Double, g: Double, b: Double, a: Double) {
        let i = (y * width + x) * 4
        return (Double(bytes[i + 2]) / 255, Double(bytes[i + 1]) / 255, Double(bytes[i]) / 255, Double(bytes[i + 3]) / 255)
    }
}

@MainActor private func globe(_ value: Float16, _ body: (Painter, FieldStore, Engine.Moment, Layout) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try FieldStore(folder: folder), step = ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-31T13:30:00Z")!)!
    try store.save([Float16](repeating: value, count: Int(SALT_CELLS)).withUnsafeBytes { Data($0) }, for: step)
    let painter = try Painter(earth: URL(filePath: "Resources/black-marble-2016.jpg"), widestGlobe: 400)
    let screen = CGSize(width: 800, height: 600)
    try body(painter, store, Engine.Moment(phase: 0, longitude: 0, saltOpacity: 1, pair: (step, step, 0)), Layout(size: screen, free: CGRect(origin: .zero, size: screen)))
}

private let pane = Painter.Pane(box: CGRect(x: 20, y: 20, width: 760, height: 560), screen: CGSize(width: 800, height: 600), strength: GlassStrength.strong.amount(isLight: false), lamp: CGPoint(x: -900, y: -900))

@MainActor @Test func theGlassKeepsWordsReadable() throws {
    try globe(0.2) { painter, store, moment, layout in
        let night = Sheet(painter.snapshot(pane, moment, store: store, layout: layout, scale: 1)!)
        var ink = pane
        ink.isLight = true
        let day = Sheet(painter.snapshot(ink, moment, store: store, layout: layout, scale: 1)!)
        let middle = (x: 380, y: 280)
        // Over the globe there is something to see. White stays white on a dark window and black stays black on a light one.
        let n = night.at(middle.x, middle.y), d = day.at(middle.x, middle.y)
        #expect(n.a > 0.15 && abs(max(n.r, n.g, n.b) - n.a) < 0.01)
        #expect(d.a > 0.15 && min(d.r, d.g, d.b) < 0.01)
        // Beside the globe the window is as it was, but for a level or two of grain.
        for sheet in [night, day] { #expect(sheet.at(50, 50).a < 0.02) }
        // Round corners, and a rim.
        for sheet in [night, day] { #expect(sheet.at(0, 0).a == 0 && sheet.at(759, 559).a == 0) }
        #expect(night.at(380, 0).a > 0.1)
    }
}

@MainActor @Test func theGlassIsOffUntilItIsChosen() throws {
    try globe(0.2) { painter, store, moment, layout in
        var clear = pane
        clear.strength = 0
        #expect(Sheet(painter.snapshot(clear, moment, store: store, layout: layout, scale: 1)!).at(380, 280).a < 0.01)
        #expect(MenuContents(engine: Engine(stores: [store])).glass == nil)
    }
    #expect(GlassStrength.allCases.map { $0.amount(isLight: false) } == [0, 0.3, 0.5, 0.75])
}

/// The globe's own look is not changed by what lies over another window.
@MainActor @Test func theGlassLeavesTheDesktopAlone() throws {
    try globe(0.2) { painter, store, moment, layout in
        @MainActor func desktop() -> Data { painter.snapshot(moment, store: store, layout: layout, size: pane.screen, scale: 1, labels: nil)!.dataProvider!.data! as Data }
        painter.style = Style(theme: .day)
        let before = desktop()
        #expect(painter.styleBehindGlass(isLight: false) == Style(theme: .night, globe: .dark) && painter.styleBehindGlass(isLight: true).theme == .day)
        _ = painter.snapshot(pane, moment, store: store, layout: layout, scale: 1)
        #expect(desktop() == before)
    }
}

/// GLASS_PICTURES=folder draws the glass at every strength from the fields on this Mac, to lay over a picture of a window.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["GLASS_PICTURES"] != nil)) func picturesOfTheGlass() throws {
    let environment = ProcessInfo.processInfo.environment, folder = URL(filePath: environment["GLASS_PICTURES"]!)
    let screen = CGSize(width: 1512, height: 982), box = CGRect(x: 56, y: 62, width: 1400, height: 830)
    let painter = try Painter(earth: App.earth, borders: App.borders, widestGlobe: 1964, format: .bgra8Unorm)
    let layout = Layout(size: screen, free: CGRect(x: 0, y: 70, width: screen.width, height: screen.height - 104))
    func save(_ image: CGImage?, _ name: String) throws {
        let out = try #require(CGImageDestinationCreateWithURL(folder.appending(path: name + ".png") as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(out, try #require(image), nil)
        #expect(CGImageDestinationFinalize(out))
    }
    for (name, show, palette, phase) in [("together", Show.together, Palette.aurora, 0.35), ("salt", .salt, .aurora, 0.6)] {
        painter.style = Style(theme: .day, palette: palette, tilt: .equator)
        let engine = Engine(stores: try show.species.map { try FieldStore(species: $0, folder: FieldStore.defaultFolder($0), isReadOnly: true) }, show: show)
        engine.seek(phase)
        let moment = engine.advance(to: 0), second = moment.second.map { engine[$0].store }
        try save(painter.snapshot(moment, store: engine.store, second: second, layout: layout, size: screen, scale: 2, labels: nil), "\(name)-desktop")
        for strength in GlassStrength.allCases.dropFirst() {
            for isLight in [false, true] {
                let pane = Painter.Pane(box: box, screen: screen, strength: strength.amount(isLight: isLight), isLight: isLight, lamp: CGPoint(x: 1100, y: 0))
                try save(painter.snapshot(pane, moment, store: engine.store, second: second, layout: layout, scale: 2), "\(name)-\(strength.rawValue)-\(isLight ? "light" : "dark")")
            }
        }
    }
}

/// GLASS_LIVE=1 lays the glass on a small window of its own for a few seconds, in a corner of the real screen.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["GLASS_LIVE"] != nil)) func theGlassFollowsARealWindow() throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let main = try #require(NSScreen.screens.first), free = main.visibleFrame
    let engine = Engine(stores: try [Species.salt].map { try FieldStore(species: $0, folder: FieldStore.defaultFolder($0), isReadOnly: true) })
    let painter = try Painter(earth: App.earth, widestGlobe: 1000)
    let target = NSWindow(contentRect: CGRect(x: free.minX + 20, y: free.minY + 20, width: 420, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
    target.isReleasedWhenClosed = false
    target.backgroundColor = .black
    target.orderFrontRegardless()
    let glass = Glass(engine: engine, painter: painter)
    defer { glass.strength = .off; target.close() }
    glass.owners = { [Int(getpid())] }
    glass.screens = NSScreen.screens.map { ($0.frame, Layout(size: $0.frame.size, free: $0.visibleFrame.offsetBy(dx: -$0.frame.minX, dy: -$0.frame.minY))) }
    // macOS says what can be seen in an event, which a bare run loop leaves waiting.
    func wait(_ seconds: Double) {
        let end = Date(timeIntervalSinceNow: seconds)
        while let event = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
    }
    func isRightAbove() -> Bool {
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as! [[String: Any]]
        return Glass.find(in: rows, owners: [Int(getpid())], glass: CGWindowID(glass.window.windowNumber))?.isCovered == true
    }
    wait(0.3)
    #expect(!glass.window.isVisible)
    glass.strength = .medium
    wait(0.8)
    #expect(glass.window.isVisible && glass.window.frame == target.frame && isRightAbove() && glass.isMoving && glass.window.ignoresMouseEvents && !glass.window.isKeyWindow)
    // Moved and made larger.
    target.setFrame(CGRect(x: free.minX + 60, y: free.minY + 50, width: 500, height: 340), display: true)
    wait(0.3)
    #expect(glass.window.frame == target.frame && isRightAbove())
    // What it costs.
    var before = rusage(), after = rusage()
    let phase = engine.phase
    getrusage(RUSAGE_SELF, &before)
    wait(3)
    getrusage(RUSAGE_SELF, &after)
    func seconds(_ u: rusage) -> Double { Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6 }
    print("The glass took \((seconds(after) - seconds(before)) / 3 * 100)% of a core")
    #expect(engine.phase != phase)
    // Paused, it is still, and it follows all the same.
    engine.paused = true
    glass.redraw()
    wait(0.3)
    #expect(!glass.isMoving && glass.window.isVisible)
    target.setFrameOrigin(CGPoint(x: free.minX + 20, y: free.minY + 20))
    wait(0.3)
    #expect(glass.window.frame == target.frame && !glass.isMoving)
    engine.paused = false
    glass.redraw()
    wait(0.3)
    #expect(glass.isMoving)
    // It goes with the window.
    target.orderOut(nil)
    wait(0.8)
    #expect(!glass.window.isVisible && !glass.isMoving)
}
