import AppKit
import ImageIO
import SaltCore
import Testing
import UniformTypeIdentifiers
@testable import SeaSaltBackground

private let gigabyte: UInt64 = 1 << 30
private let earth = URL(filePath: "Resources/black-marble-2016.jpg")

@Test func lighterIsOnByItselfWithLittleMemory() {
    #expect(Lighter.automatic.isOn(memory: 8 * gigabyte) && !Lighter.automatic.isOn(memory: 16 * gigabyte))
    for memory: UInt64 in [8, 16, 32] { #expect(Lighter.on.isOn(memory: memory * gigabyte) && !Lighter.off.isOn(memory: memory * gigabyte)) }
}

@Test func onlyAScreenLargerThan4KLosesDetail() {
    func detail(_ w: Double, _ h: Double, _ scale: CGFloat, isOn: Bool = true) -> CGFloat { Lighter.detail(isOn: isOn, size: CGSize(width: w, height: h), scale: scale) }
    #expect(detail(1440, 900, 2) == 1 && detail(1512, 982, 2) == 1 && detail(1920, 1080, 2) == 1 && detail(3840, 2160, 1) == 1)
    #expect(detail(2560, 1440, 2) == 0.75 && detail(3008, 1692, 2) == 0.75)
    #expect(detail(2560, 1440, 2, isOn: false) == 1)
}

@Test func lighterAndPressureDrawFewerFrames() {
    func rate(_ screen: Int, slow: Bool = false, saving: Bool = false, lowPower: Bool = false, lighter: Bool = false, pressed: Bool = false) -> Float {
        Wallpaper.framesPerSecond(screen: screen, slow: slow, saving: saving, lowPower: lowPower, isLighter: lighter, isPressed: pressed)
    }
    #expect([60, 120, 144].map { rate($0, lighter: true) } == [60, 60, 60])
    #expect([60, 120, 144].map { rate($0, saving: true, lighter: true) } == [30, 30, 30])
    #expect([60, 120, 144].map { rate($0, pressed: true) } == [30, 30, 30])
    #expect(rate(120, lowPower: true, pressed: true) == 30 && rate(120, slow: true, lowPower: true, lighter: true, pressed: true) == 15)
}

@MainActor @Test func pressureHoldsUntilItClears() async throws {
    var heat: (ProcessInfo.ThermalState) -> Void = { _ in }, memory: (DispatchSource.MemoryPressureEvent) -> Void = { _ in }, changes = 0
    let pressure = Pressure(.init { heat = $0; memory = $1 }) { changes += 1 }
    @MainActor func rate() -> Float { Wallpaper.framesPerSecond(screen: 120, slow: false, saving: false, lowPower: false, isPressed: pressure.isOn) }
    #expect(rate() == 120)
    for (state, expected) in [(ProcessInfo.ThermalState.fair, Float(120)), (.serious, 30), (.critical, 30), (.fair, 120)] { heat(state); #expect(rate() == expected) }
    #expect(changes == 2)
    for (event, expected) in [(DispatchSource.MemoryPressureEvent.warning, Float(30)), (.critical, 30), (.normal, 120)] { memory(event); #expect(rate() == expected) }
    // Both, and one of them clears.
    heat(.serious); memory(.warning); heat(.nominal)
    #expect(rate() == 30)
    memory(.normal)
    #expect(rate() == 120 && changes == 6)

    // The same time passes on screen, whatever the rate.
    var ends: [(phase: Double, longitude: Double)] = []
    for rate in [120, 30] {
        try await withEngine([.salt], show: .salt) { engine in
            engine.seek(0.3)
            for i in 0...(4 * rate) { _ = engine.advance(to: 100 + Double(i) / Double(rate)) }
            let moment = engine.advance(to: 104)
            ends.append((moment.phase, moment.longitude))
        }
    }
    #expect(abs(ends[0].phase - ends[1].phase) < 1e-9 && ends[0].phase > 0.3 && abs(ends[0].longitude - ends[1].longitude) < 1e-6, "\(ends)")
}

@MainActor @Test func lighterIsChosenUnderPlayback() throws {
    try withLayers([.salt: 240]) { stores in
        @MainActor func rows(_ lighter: Lighter, _ memory: UInt64) -> [NSMenuItem] {
            var contents = MenuContents(engine: Engine(stores: stores))
            (contents.lighter, contents.memory) = (lighter, memory * gigabyte)
            return contents.items().first { $0.title == "Playback" }!.submenu!.items
        }
        @MainActor func chosen(_ items: [NSMenuItem]) -> [String] { items.filter { $0.action == #selector(App.setLighter) && $0.state == .on }.map(\.title) }
        @MainActor func canSmooth(_ items: [NSMenuItem]) -> Bool { items.contains { $0.action == #selector(App.toggleFullRate) } }
        #expect(chosen(rows(.automatic, 8)) == ["Automatic (on for this Mac)"] && chosen(rows(.automatic, 16)) == ["Automatic (off for this Mac)"])
        #expect(chosen(rows(.on, 16)) == ["On"] && chosen(rows(.off, 8)) == ["Off"])
        #expect(canSmooth(rows(.automatic, 16)) && canSmooth(rows(.off, 8)) && !canSmooth(rows(.automatic, 8)) && !canSmooth(rows(.on, 32)))
    }
}

/// Fields with a pattern, and an engine halfway between two of them.
@MainActor private func scene(_ body: (Engine, Layout, CGSize) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try FieldStore(folder: folder), newest = ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-31T13:30:00Z")!)!
    for i in 0..<FieldWindow.count where i < 12 || i > FieldWindow.count - 3 {
        let cells = (0..<Int(SALT_CELLS)).map { Float16(0.1 + 0.1 * sin(Double($0 % 1152) / 30 + Double(i) / 5) * cos(Double($0 / 1152) / 25)) }
        try store.save(cells.withUnsafeBytes { Data($0) }, for: FieldWindow(newest: newest).oldest.advanced(by: i))
    }
    let engine = Engine(stores: [try FieldStore(species: .salt, folder: folder)])
    engine.seek(5.4 / Double(FieldWindow.count - 1))
    let size = CGSize(width: 900, height: 700)
    try await body(engine, Layout(size: size, free: CGRect(origin: .zero, size: size)), size)
}

/// The data is drawn from the same fields by the same shader. Only the picture of the lights under it is a smaller one.
@MainActor @Test func lighterChangesOnlyTheLights() async throws {
    // A picture that is the same at any size.
    let flat = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".png")
    defer { try? FileManager.default.removeItem(at: flat) }
    let context = try #require(CGContext(data: nil, width: 8192, height: 4096, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(srgbRed: 0.2, green: 0.2, blue: 0.2, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 8192, height: 4096))
    let out = try #require(CGImageDestinationCreateWithURL(flat as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(out, try #require(context.makeImage()), nil)
    #expect(CGImageDestinationFinalize(out))

    try await scene { engine, layout, size in
        let moment = engine.advance(to: 0)
        @MainActor func picture(_ earth: URL, _ style: Style, _ isLighter: Bool) throws -> Data {
            let painter = try Painter(earth: earth, borders: URL(filePath: "Resources/borders-50m.bin"), widestGlobe: 1400, format: .bgra8Unorm, style: style, isLighter: isLighter)
            return try #require(painter.snapshot(moment, store: engine.store, layout: layout, size: size, scale: 2, labels: nil)?.dataProvider?.data) as Data
        }
        for (source, style, isSame) in [(earth, Style(globe: .dark), true), (earth, Style(globe: .outlines), true), (earth, Style(theme: .day), true), (flat, Style(), true), (earth, Style(), false)] {
            let whole = try picture(source, style, false), lighter = try picture(source, style, true)
            #expect((whole == lighter) == isSame, "\(source.lastPathComponent) \(style)")
        }
    }
}

@MainActor private func bytes(_ surface: IOSurface) -> Data {
    surface.lock(options: .readOnly, seed: nil)
    defer { surface.unlock(options: .readOnly, seed: nil) }
    return Data(bytes: surface.baseAddress, count: surface.allocationSize)
}

/// A wallpaper where no screen is, so that nothing shows.
@MainActor private func unseen(_ engine: Engine, _ painter: Painter) throws -> Wallpaper {
    Wallpaper(screen: try #require(NSScreen.screens.first), box: CGRect(x: -30_000, y: -30_000, width: 400, height: 300), engine: engine, painter: painter, arrangement: Arrangement(), own: [], cities: .few, fadeIn: false)
}

@MainActor private func wait(_ done: () -> Bool) async throws { for _ in 0..<600 where !done() { try await Task.sleep(for: .milliseconds(10)) } }

/// One at a time, because every wallpaper in the process hears the screen go to sleep.
@Suite(.serialized) struct WallpaperTests {
    /// The desktop itself has the line about the sunlight of now, also with the panels off, and only then.
    @MainActor @Test func theDesktopSaysWhenTheLightIsNow() async throws {
        _ = NSApplication.shared
        try await scene { engine, _, _ in
            let wallpaper = try unseen(engine, try Painter(earth: earth, widestGlobe: 400))
            defer { wallpaper.close() }
            wallpaper.isCovered = { true }
            @MainActor func said() -> [String] {
                func walk(_ layer: CALayer) -> [String] { layer.isHidden ? [] : ((layer as? CATextLayer)?.string as? String).map { [$0] } ?? (layer.sublayers ?? []).flatMap(walk) }
                return walk(wallpaper.window.contentView!.layer!).filter { $0.contains("Sunlight") }
            }
            engine.now = { ISO8601DateFormatter().date(from: "2027-01-01T20:30:00Z")! }
            for showsPanels in [true, false] {
                for daylight in Daylight.allCases {
                    engine.daylight = daylight
                    _ = engine.advance(to: (engine.lastTime ?? 0) + 0.01)
                    let count = wallpaper.last?.count ?? 0
                    wallpaper.setPanels(visible: showsPanels)
                    try await wait { wallpaper.last?.count ?? 0 > count }
                    #expect(said() == (daylight == .now ? ["Sunlight: now, 20:30 UTC"] : []), "\(showsPanels) \(daylight)")
                }
            }
        }
    }

    /// A covered wallpaper keeps one picture and no drawables. The picture is that of the moment the globe is at, even when something else moves the globe on.
    @MainActor @Test func aCoveredWallpaperKeepsOnlyItsCurrentFrame() async throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.screens.first)
        try await scene { engine, _, _ in
            let painter = try Painter(earth: earth, widestGlobe: 400)
            let wallpaper = try unseen(engine, painter)
            defer { wallpaper.close() }
            var covered = true
            wallpaper.isCovered = { covered }
            @MainActor func isCurrent() throws -> Bool {
                let moment = engine.advance(to: try #require(engine.lastTime)), box = wallpaper.layout.drawn(in: CGSize(width: 400, height: 300)), scale = screen.backingScaleFactor
                let fresh = try #require(painter.still(moment, store: engine.store, layout: wallpaper.layout, in: box, scale: scale, size: CGSize(width: box.width * scale, height: box.height * scale)))
                return bytes(try #require(wallpaper.picture)) == bytes(fresh)
            }
            wallpaper.visibilityChanged()
            try await wait { wallpaper.metal == nil && wallpaper.picture != nil }
            #expect(wallpaper.metal == nil && wallpaper.picture != nil)
            try #expect(isCurrent())
            // Left alone it is not drawn again, and it does not move the globe.
            let phase = engine.phase, first = wallpaper.picture, count = wallpaper.last?.count
            try await Task.sleep(for: .milliseconds(700))
            #expect(engine.phase == phase && wallpaper.picture === first && wallpaper.last?.count == count)
            // The glass or another screen moves it on.
            let start = CACurrentMediaTime()
            for i in 0..<30 { _ = engine.advance(to: start + Double(i) / 30) }
            #expect(engine.phase > phase && wallpaper.picture === first)
            try #expect(!isCurrent())
            try await wait { wallpaper.picture !== first }
            try #expect(isCurrent())
            // Seen again: the picture stays in front until a new frame is on the screen, which here it never is.
            covered = false
            wallpaper.visibilityChanged()
            let metal = try #require(wallpaper.metal), layers = try #require(metal.superlayer?.sublayers)
            #expect(wallpaper.picture != nil && layers.firstIndex(of: metal) == 0 && layers[1].contents as? IOSurface === wallpaper.picture && !layers[1].isHidden && layers[1].frame == metal.frame)
            // The screen goes to sleep with the desktop in view, and wakes.
            let center = NSWorkspace.shared.notificationCenter, awake = wallpaper.picture
            center.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
            try await wait { wallpaper.metal == nil && wallpaper.picture !== awake }
            #expect(wallpaper.metal == nil)
            try #expect(isCurrent())
            center.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
            #expect(wallpaper.metal != nil && wallpaper.picture != nil)
        }
    }

    /// Paused, one frame is drawn when the desktop is seen again. Without news that it was shown, the kept picture goes all the same, after one more.
    @MainActor @Test func aPausedWallpaperDoesNotKeepItsOldPicture() async throws {
        _ = NSApplication.shared
        try await scene { engine, _, _ in
            let wallpaper = try unseen(engine, try Painter(earth: earth, widestGlobe: 400))
            defer { wallpaper.close() }
            var covered = true, asked = 0
            wallpaper.isCovered = { covered }
            wallpaper.whenShown = { _, _ in asked += 1 }
            engine.paused = true
            wallpaper.visibilityChanged()
            try await wait { wallpaper.metal == nil && wallpaper.picture != nil }
            let count = try #require(wallpaper.last?.count)
            covered = false
            wallpaper.visibilityChanged()
            _ = try #require(wallpaper.metal, "a layer to draw on again")
            #expect(wallpaper.picture != nil && wallpaper.last?.count == count + 1 && asked == 1)
            let start = CACurrentMediaTime()
            try await wait { wallpaper.picture == nil }
            let took = CACurrentMediaTime() - start
            #expect(wallpaper.picture == nil && wallpaper.metal != nil && wallpaper.last?.count == count + 2 && asked == 2 && took > 0.5, "\(took) s")
        }
    }

    /// The words beside the globe are about the picture that is seen: the kept one until the new frame is on the screen, and the old one while no new one can be made.
    @MainActor @Test func theWordsStayWithTheKeptPicture() async throws {
        _ = NSApplication.shared
        try await scene { engine, _, _ in
            let wallpaper = try unseen(engine, try Painter(earth: earth, widestGlobe: 400))
            defer { wallpaper.close() }
            var covered = true, news: [() -> Void] = []
            wallpaper.isCovered = { covered }
            wallpaper.whenShown = { news.append($1) }
            @MainActor func says(_ step: ModelStep) -> Bool {
                func walk(_ layer: CALayer) -> [String] { layer.isHidden ? [] : ((layer as? CATextLayer)?.string as? String).map { [$0] } ?? (layer.sublayers ?? []).flatMap(walk) }
                return walk(wallpaper.window.contentView!.layer!).contains(step.label)
            }
            @MainActor func go(to field: Int) -> ModelStep {
                engine.seek((Double(field) + 0.1) / Double(FieldWindow.count - 1))
                _ = engine.advance(to: CACurrentMediaTime())
                return engine.window!.oldest.advanced(by: field)
            }
            engine.paused = true
            let old = go(to: 5)
            wallpaper.visibilityChanged()
            try await wait { wallpaper.metal == nil && wallpaper.picture != nil && says(old) }
            #expect(says(old))
            // No room for a new picture.
            let make = wallpaper.makeStill, kept = wallpaper.picture
            var tries = 0
            wallpaper.makeStill = { _ in tries += 1; return nil }
            let next = go(to: 7)
            try await wait { tries > 1 }
            #expect(tries > 1 && wallpaper.picture === kept && says(old) && !says(next))
            wallpaper.makeStill = make
            try await wait { wallpaper.picture !== kept }
            #expect(says(next) && !says(old))
            // Seen again just after something else moved the globe on.
            let last = go(to: 9)
            covered = false
            wallpaper.visibilityChanged()
            try #require(news.count == 1 && wallpaper.picture != nil)
            #expect(wallpaper.last?.moment.label == last.label && says(next) && !says(last))
            news[0]()
            #expect(wallpaper.picture == nil && says(last) && !says(next))
        }
    }

    /// A wake that nothing tells of must not leave the desktop frozen.
    @MainActor @Test func aWindowInViewIsAwake() async throws {
        _ = NSApplication.shared
        try await scene { engine, _, _ in
            let wallpaper = try unseen(engine, try Painter(earth: earth, widestGlobe: 400)), center = NSWorkspace.shared.notificationCenter
            defer { wallpaper.close() }
            var isOff = true
            wallpaper.isCovered = { false }
            wallpaper.isScreenOff = { isOff }
            @MainActor func sleep() async throws {
                center.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
                try await wait { wallpaper.metal == nil }
                #expect(wallpaper.metal == nil)
            }
            try await sleep()
            // Something chosen in the menu is no wake.
            wallpaper.visibilityChanged()
            #expect(wallpaper.metal == nil)
            // The window says that it is in view.
            NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: wallpaper.window)
            #expect(wallpaper.metal != nil)
            // It never went out of view, so it says nothing, but the screen is on.
            try await sleep()
            isOff = false
            try await wait { wallpaper.metal != nil }
            #expect(wallpaper.metal != nil)
        }
    }

    /// Seen, covered and seen again in a moment: word of the first layer's frame says nothing of the second's.
    @MainActor @Test func lateNewsOfAnOldLayerKeepsThePicture() async throws {
        _ = NSApplication.shared
        try await scene { engine, _, _ in
            let wallpaper = try unseen(engine, try Painter(earth: earth, widestGlobe: 400))
            defer { wallpaper.close() }
            var covered = true, news: [() -> Void] = []
            wallpaper.isCovered = { covered }
            wallpaper.whenShown = { news.append($1) }
            engine.paused = true
            wallpaper.visibilityChanged()
            try await wait { wallpaper.metal == nil && wallpaper.picture != nil }
            for now in [false, true, false] {
                covered = now
                wallpaper.visibilityChanged()
            }
            try #require(news.count == 2)
            news[0]()
            #expect(wallpaper.picture != nil)
            news[1]()
            #expect(wallpaper.picture == nil && wallpaper.metal != nil)
        }
    }

    /// The app itself, set up but not running: what it is told reaches the wallpapers and the glass.
    @MainActor @Test func theAppFollowsPressureAndLighter() async throws {
        _ = NSApplication.shared
        try await scene { engine, _, _ in
            // Registered only, so that nothing is saved.
            let settings = try #require(UserDefaults(suiteName: settingsName()))
            settings.register(defaults: ["lighter": "off", "fullRateOnBattery": false])
            let app = App(settings: settings), full = try Painter(earth: earth, widestGlobe: 400)
            (app.engine, app.painter, app.glass) = (engine, full, Glass(engine: engine, painter: full))
            var heat: (ProcessInfo.ThermalState) -> Void = { _ in }, memory: (DispatchSource.MemoryPressureEvent) -> Void = { _ in }, onBattery = false
            app.isOnBattery = { onBattery }
            app.pressure = Pressure(.init { heat = $0; memory = $1 }) { [unowned app] in app.matchPower() }
            app.wallpapers = [try unseen(engine, full)]
            defer { app.wallpapers.forEach { $0.close() } }
            @MainActor func rate() -> Float { app.wallpapers[0].frameRate.preferred ?? 0 }

            app.matchPower()
            #expect(rate() >= 60 && !app.glass.saving)
            for (press, clear) in [({ heat(.serious) }, { heat(.nominal) }), ({ memory(.warning) }, { memory(.normal) })] {
                press()
                #expect(rate() == 30 && app.glass.saving)
                clear()
                #expect(rate() >= 60 && !app.glass.saving)
            }

            // Chosen, it brings a painter with the smaller lights, and its wallpapers draw less on battery than others do.
            settings.register(defaults: ["lighter": "on"])
            app.matchPainter()
            #expect(app.painter.isLighter)
            onBattery = true
            app.matchPower()
            #expect(rate() == 60, "a wallpaper of the full painter")
            app.wallpapers[0].close()
            app.wallpapers = [try unseen(engine, app.painter)]
            app.matchPower()
            #expect(rate() == 30)
            settings.register(defaults: ["lighter": "off"])
            app.matchPainter()
            #expect(!app.painter.isLighter)
        }
    }
}

/// Core Animation shows the kept frame in the colors the globe has.
@MainActor @Test func theKeptFrameHasTheColorsOfTheGlobe() async throws {
    try await scene { engine, layout, size in
        let moment = engine.advance(to: 0), all = CGRect(origin: .zero, size: size), w = Int(size.width), h = Int(size.height)
        let deep = try Painter(earth: earth, widestGlobe: 700), plain = try Painter(earth: earth, widestGlobe: 700, format: .bgra8Unorm)
        let kept = try #require(deep.still(moment, store: engine.store, layout: layout, in: all, scale: 1, size: size))
        let wanted = try #require(plain.snapshot(moment, store: engine.store, layout: layout, size: size, scale: 1, labels: nil)?.dataProvider?.data) as Data
        let layer = CALayer(), d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        layer.frame = all
        layer.contents = kept
        layer.isGeometryFlipped = true
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        let target = try #require(deep.device.makeTexture(descriptor: d))
        let renderer = CARenderer(mtlTexture: target, options: [kCARendererColorSpace as String: CGColorSpace(name: CGColorSpace.sRGB)!])
        renderer.layer = layer
        renderer.bounds = all
        CATransaction.flush()
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(all)
        renderer.render()
        renderer.endFrame()
        try await Task.sleep(for: .milliseconds(300))
        var shown = [UInt8](repeating: 0, count: w * h * 4)
        target.getBytes(&shown, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        func away(_ row: (Int) -> Int) -> Int {
            stride(from: 0, to: h, by: 3).flatMap { y in stride(from: 0, to: w, by: 3).flatMap { x in (0..<3).map { abs(Int(shown[(row(y) * w + x) * 4 + $0]) - Int(wanted[(y * w + x) * 4 + $0])) } } }.max()!
        }
        // Each is dithered at its own depth. Which way up Core Animation draws into a texture does not matter here.
        let worst = min(away { $0 }, away { h - 1 - $0 }), brightest = wanted.max()!
        #expect(brightest > 100 && worst <= 2, "\(worst) levels of 255")
    }
}

/// LIGHTER_LIVE=1 covers and uncovers a wallpaper of its own in a corner of the real screen, and measures it.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["LIGHTER_LIVE"] != nil)) func aRealWindowGivesItsDrawablesBack() async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let screen = try #require(NSScreen.screens.first), free = screen.visibleFrame
    // Display links and events need the run loop, and the app's own work the main queue, which waits while this test holds it.
    @MainActor func wait(_ seconds: Double) async {
        let end = Date(timeIntervalSinceNow: seconds)
        repeat {
            while let event = NSApp.nextEvent(matching: .any, until: min(end, Date(timeIntervalSinceNow: 0.02)), inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
            await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        } while Date.now < end
    }
    @MainActor func footprint() -> Double {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
        _ = withUnsafeMutablePointer(to: &info) { p in p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return Double(info.phys_footprint) / 1_048_576
    }
    let engine = Engine(stores: try [Species.salt].map { try FieldStore(species: $0, folder: FieldStore.defaultFolder($0), isReadOnly: true) })
    engine.seek(0.4)
    let painter = try Painter(earth: App.earth, borders: App.borders, widestGlobe: 2000)
    painter.style = Style()
    let side = min(free.height - 40, 900), box = CGRect(x: free.minX + 20, y: free.minY + 20, width: side, height: side)
    await wait(0.5)
    let before = footprint()
    let wallpaper = Wallpaper(screen: screen, box: box, engine: engine, painter: painter, arrangement: Arrangement(), own: [], cities: .standard, fadeIn: false)
    defer { wallpaper.close() }
    wallpaper.visibilityChanged()
    wallpaper.setFrameRate(saving: false, isPressed: false)
    @MainActor func rate() async -> Double { let n = wallpaper.last?.count ?? 0, t = CACurrentMediaTime(), phase = engine.phase; await wait(2); let s = CACurrentMediaTime() - t; print(String(format: "  %.1f frames a second, loop %.6f a second", Double((wallpaper.last?.count ?? 0) - n) / s, (engine.phase - phase) / s)); return Double((wallpaper.last?.count ?? 0) - n) / s }
    await wait(2)
    let one = wallpaper.layout.drawn(in: box.size), frame = Double(one.width * one.height) * 4 * screen.backingScaleFactor * screen.backingScaleFactor / 1_048_576
    print("one drawable is \(frame) MB, the screen shows \(screen.maximumFramesPerSecond) a second")
    let usual = await rate(), playing = footprint()
    wallpaper.setFrameRate(saving: false, isPressed: true)
    await wait(0.5)
    let pressed = await rate()
    wallpaper.setFrameRate(saving: false, isPressed: false)
    await wait(0.5)
    let after = await rate()
    #expect(abs(pressed - 30) < 4 && usual > 50 && after > 50)
    let cover = NSWindow(contentRect: box.insetBy(dx: -4, dy: -4), styleMask: .borderless, backing: .buffered, defer: false)
    cover.isReleasedWhenClosed = false
    cover.backgroundColor = .black
    defer { cover.close() }
    for round in 1...2 {
        cover.orderFrontRegardless()
        await wait(0.6)
        print("round \(round): covered for 0.6 s, \(footprint() - before) MB over the start, \(wallpaper.metal == nil ? "no" : "a") layer")
        await wait(2.5)
        print("  covered for 3 s, \(footprint() - before) MB")
        let isPacked = wallpaper.metal == nil && wallpaper.picture != nil, given = playing - footprint()
        #expect(isPacked && given > 2 * frame, "\(given) MB")
        let kept = try #require(wallpaper.last), t = CACurrentMediaTime()
        cover.orderOut(nil)
        while wallpaper.metal == nil, CACurrentMediaTime() - t < 2 { await wait(0.002) }
        let told = CACurrentMediaTime() - t
        while wallpaper.last!.count == kept.count, CACurrentMediaTime() - t < 2 { await wait(0.002) }
        let first = try #require(wallpaper.last), drew = CACurrentMediaTime() - t
        while wallpaper.picture != nil, CACurrentMediaTime() - t < 2 { await wait(0.002) }
        print(String(format: "  uncovered: told after %.0f ms, first frame drawn after %.0f, seen after %.0f. The globe went on by %.3f degrees", told * 1000, drew * 1000, (CACurrentMediaTime() - t) * 1000, abs(first.moment.longitude - kept.moment.longitude)))
        let isGone = wallpaper.picture == nil, moved = abs(first.moment.longitude - kept.moment.longitude)
        #expect(isGone && moved < 0.1)
        await wait(2)
        print("  playing again, \(footprint() - before) MB")
    }
    print("playing \(playing - before) MB")
}
