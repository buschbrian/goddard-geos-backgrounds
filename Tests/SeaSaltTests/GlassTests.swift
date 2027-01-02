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

@Test func theGlassFadesAndArrives() {
    // Back within a second, and clear again within four, without a jump or going too far.
    for (from, goal, seconds) in [(Float(1), Float(0.4), 1.3), (0.4, 1, 4.1)] {
        var share = from, frames = 0
        while share != goal, frames < 1000 {
            let next = Glass.fade(share, to: goal, after: 1 / 30)
            #expect(abs(next - share) < 0.09 && abs(next - goal) < abs(share - goal))
            (share, frames) = (next, frames + 1)
        }
        #expect(share == goal && Double(frames) / 30 < seconds)
    }
    #expect(Glass.isInUse(idle: 9, sinceChosen: 60) && !Glass.isInUse(idle: 11, sinceChosen: 60) && !Glass.isInUse(idle: .infinity, sinceChosen: 60))
    #expect(!Glass.isInUse(idle: 3.1, sinceChosen: 3) && Glass.isInUse(idle: 1, sinceChosen: 3))
    #expect(Glass.fade(0.7, to: 0.4, after: 0) == 0.7 && Glass.fade(0.7, to: 1, after: -1) == 0.7 && Glass.fade(1, to: 1, after: 1) == 1)
}

/// The glass as macOS lays it over another window.
private struct Sheet {
    let bytes: [UInt8], width: Int
    @MainActor init(_ pane: Painter.Pane, _ painter: Painter, _ store: FieldStore, _ moment: Engine.Moment, _ layout: Layout) {
        (bytes, width) = (painter.pixels(pane, moment, store: store, layout: layout), Int(pane.box.width))
    }
    func over(_ color: [Double], _ x: Int, _ y: Int) -> [Double] {
        let i = (y * width + x) * 4, clear = 1 - Double(bytes[i + 3]) / 255
        return (0..<3).map { min(Double(bytes[i + 2 - $0]) / 255 + color[$0] * clear, 1) }
    }
    /// WCAG contrast of a color on another, both under the glass.
    func contrast(_ ink: [Double], on page: [Double], _ x: Int, _ y: Int) -> Double {
        func light(_ c: [Double]) -> Double { zip([0.2126, 0.7152, 0.0722], over(c, x, y)).map { $0 * Double(toLinear(Float($1))) }.reduce(0, +) + 0.05 }
        return max(light(ink), light(page)) / min(light(ink), light(page))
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

private let pane = Painter.Pane(box: CGRect(x: 20, y: 20, width: 760, height: 560), screen: CGSize(width: 800, height: 600), scale: 1, strength: GlassStrength.strong.amount(isLight: false))

private let white = [1.0, 1, 1], black = [0.0, 0, 0]
private func away(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).map { abs($0 - $1) }.max()! }

@MainActor @Test func theGlassKeepsWordsReadable() throws {
    // More salt than nearly anywhere, across the whole globe.
    try globe(0.2) { painter, store, moment, layout in
        var ink = pane
        (ink.isLight, ink.strength) = (true, GlassStrength.strong.amount(isLight: true))
        let night = Sheet(pane, painter, store, moment, layout), day = Sheet(ink, painter, store, moment, layout), x = 380, y = 280
        // Over the globe there is something to see, and white words on a dark window stay white to the bit.
        #expect(away(night.over(black, x, y), black) > 0.15 && night.over(white, x, y) == white)
        #expect(away(day.over(white, x, y), white) > 0.15)
        // Beside the globe the window is as it was, but for a level or two of grain.
        #expect(away(night.over(black, 50, 50), black) < 0.02 && away(day.over(white, 50, 50), white) < 0.02 && away(day.over(black, 50, 50), black) < 0.02)
        // Round corners, and a rim.
        for (px, py) in [(0, 0), (759, 559)] { #expect(night.over(black, px, py) == black && day.over(white, px, py) == white) }
        #expect(away(night.over(black, x, 0), black) > 0.1)

        // Gray words, as VS Code's own dark and light themes have them.
        @MainActor func usual(_ isLight: Bool) -> Sheet {
            var usual = pane
            (usual.isLight, usual.strength) = (isLight, GlassStrength.medium.amount(isLight: isLight))
            return Sheet(usual, painter, store, moment, layout)
        }
        #expect(usual(false).contrast([0.83, 0.83, 0.83], on: [0.12, 0.12, 0.12], x, y) > 4.5)
        #expect(usual(true).contrast([0.23, 0.23, 0.23], on: white, x, y) > 4.5)
    }
}

@MainActor @Test func theGlassIsOffUntilItIsChosen() throws {
    try globe(0.2) { painter, store, moment, layout in
        var clear = pane
        clear.strength = 0
        #expect(away(Sheet(clear, painter, store, moment, layout).over(black, 380, 280), black) < 0.01)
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
        _ = painter.pixels(pane, moment, store: store, layout: layout)
        #expect(desktop() == before)
    }
}

@MainActor @Test func theGlassCreditsWhatItShows() {
    for theme in [Theme.night, .day] {
        for globe in Globe.allCases {
            let look = Style(theme: theme, globe: globe), line = TextLine(size: 11, scale: 2, theme: theme)
            for species in Species.allCases {
                for isForecast in [false, true] where species.hasForecast || !isForecast {
                    let all = CreditLine.underGlass(look, species, isForecast: isForecast), what = "\(theme) \(globe) \(species) \(isForecast): \(all)"
                    #expect(all[0] == (isForecast ? "Forecast, experimental · " : "") + CreditLine.words(look, species), "\(what)")
                    for words in all {
                        // No width leaves a bare name: each says what kind of data it is, and a forecast is always called experimental.
                        #expect(words.contains(species.isModel ? (isForecast ? "orecast" : "Model: ") : "Satellite estimate: "), "\(what)")
                        #expect(words.lowercased().contains("experimental") == isForecast, "\(what)")
                        #expect(words.contains("GEOS-FP") == species.isModel && words.contains("IMERG") == !species.isModel, "\(what)")
                        #expect(!words.contains("Black Marble") || look.showsLights, "\(what)")
                    }
                    // With room for them, the lights and the map are credited too.
                    for words in all.prefix(2) { #expect(words.contains("NASA") && words.contains("Black Marble") == look.showsLights && words.contains("Natural Earth"), "\(what)") }
                    #expect(zip(all, all.dropFirst()).allSatisfy { line.width(of: $0) > line.width(of: $1) }, "\(what)")
                    // The smallest window that gets the glass has room for the fewest words.
                    #expect(line.width(of: all[all.count - 1]) < 380 / 2, "\(what)")
                }
            }
        }
    }
}

/// The credit changes with the frame that shows another layer or a forecast, not some time after it, and is written only once for each.
@MainActor @Test func theGlassCreditChangesWithTheFrame() throws {
    _ = NSApplication.shared
    try globe(0.2) { painter, store, moment, _ in
        let glass = Glass(engine: Engine(stores: [store]), painter: painter), run = ForecastRun(name: "20261231_00")!
        for (species, forecast) in [(Species.rain, nil), (.observedRain, nil), (.rain, nil), (.rain, run), (.observedRain, nil), (.rain, run)] as [(Species, ForecastRun?)] {
            var shown = moment
            (shown.species, shown.run) = (species, forecast)
            glass.sayCredit(of: shown, isLight: false)
            let line = try #require(glass.credit), words = line.string as? String
            #expect(CreditLine.underGlass(painter.styleBehindGlass(isLight: false), species, isForecast: forecast != nil).contains(words ?? ""), "\(species) \(words ?? "")")
            glass.sayCredit(of: shown, isLight: false)
            #expect(glass.credit === line)
        }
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
    for (name, show, style, phase) in [("together", Show.together, Style(theme: .day, tilt: .equator), 0.35), ("salt", .salt, Style(theme: .day, palette: .aurora, tilt: .equator), 0.6),
                                       ("neon", .salt, Style(palette: .neon, tilt: .north), 0.35), ("vapor", .vapor, Style(palette: .neon, tilt: .north), 0.6)] {
        painter.style = style
        let engine = Engine(stores: try show.species.map { try FieldStore(species: $0, folder: FieldStore.defaultFolder($0), isReadOnly: true) }, show: show)
        engine.seek(phase)
        let moment = engine.advance(to: 0), second = moment.second.map { engine[$0].store }
        try save(painter.snapshot(moment, store: engine.store, second: second, layout: layout, size: screen, scale: 2, labels: nil), "\(name)-desktop")
        let pane = Painter.Pane(box: CGRect(x: 0, y: 39, width: 1512, height: 870), screen: screen, strength: 1), start = CACurrentMediaTime()
        for _ in 0..<20 { _ = painter.pixels(pane, moment, store: engine.store, second: second, layout: layout) }
        print("\(name): \((CACurrentMediaTime() - start) / 20 * 1000) ms a frame, with reading it back")
        for strength in GlassStrength.allCases.dropFirst() {
            for isLight in [false, true] {
                let pane = Painter.Pane(box: box, screen: screen, strength: strength.amount(isLight: isLight), isLight: isLight, lamp: CGPoint(x: 1100, y: 0))
                try Data(painter.pixels(pane, moment, store: engine.store, second: second, layout: layout)).write(to: folder.appending(path: "\(name)-\(strength.rawValue)-\(isLight ? "light" : "dark").bgra"))
            }
        }
    }
}

/// GLASS_LIVE=1 lays the glass on a small window of its own for a few seconds, in a corner of the real screen. Leave that corner clear: covered glass stops.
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
    var idle = Double.infinity
    glass.idle = { idle }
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
    // The data and the map are credited at the foot, in the middle, within a third of the width.
    let words = try #require(glass.credit?.string as? String), line = glass.credit!.frame
    #expect(words.contains("NASA") && words.contains("GEOS-FP") && line.width < 420 / 2 && abs(line.midX - 210) < 3 && line.minY >= 0 && line.maxY < 24)
    #expect(glass.window.contentView?.layer?.sublayers?.last === glass.credit)
    // Moved and made larger.
    target.setFrame(CGRect(x: free.minX + 60, y: free.minY + 50, width: 500, height: 340), display: true)
    wait(0.3)
    #expect(glass.window.frame == target.frame && isRightAbove() && abs(glass.credit!.frame.midX - 250) < 3)
    // What it costs.
    var before = rusage(), after = rusage()
    let phase = engine.phase
    getrusage(RUSAGE_SELF, &before)
    wait(3)
    getrusage(RUSAGE_SELF, &after)
    func seconds(_ u: rusage) -> Double { Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6 }
    print("The glass took \((seconds(after) - seconds(before)) / 3 * 100)% of a core")
    #expect(engine.phase != phase)
    // In use, it steps back, unless that is turned off.
    idle = 0
    wait(1.8)
    #expect(glass.share == 0.4)
    // A strength shows in full as soon as it is chosen, until the next key.
    (idle, glass.strength) = (1, .strong)
    #expect(glass.share == 1)
    wait(0.5)
    #expect(glass.share == 1)
    idle = 0
    wait(1.8)
    #expect(glass.share == 0.4)
    glass.fades = false
    wait(0.5)
    #expect(glass.share > 0.5)
    glass.fades = true
    wait(1.5)
    // Paused, it is still, and it follows all the same. It clears first, and then rests.
    engine.paused = true
    idle = 11
    glass.redraw()
    wait(0.5)
    #expect(glass.isMoving && glass.share > 0.4 && glass.share < 1)
    wait(4)
    #expect(!glass.isMoving && glass.share == 1 && glass.window.isVisible)
    target.setFrameOrigin(CGPoint(x: free.minX + 20, y: free.minY + 20))
    wait(0.3)
    #expect(glass.window.frame == target.frame && !glass.isMoving)
    engine.paused = false
    glass.redraw()
    wait(0.3)
    #expect(glass.isMoving)
    // It goes with the window, and comes back with it.
    target.orderOut(nil)
    wait(0.8)
    #expect(!glass.window.isVisible && !glass.isMoving)
    target.orderFrontRegardless()
    wait(1.2)
    #expect(glass.window.isVisible && glass.isMoving && isRightAbove())
}
