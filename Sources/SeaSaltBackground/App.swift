import AppKit
import IOKit.ps
import Network
import ServiceManagement

/// What a wallpaper is built from. macOS also reports a screen change when none of this has changed.
struct ScreenShape: Equatable {
    var id: UInt32
    var frame: CGRect
    var visible: CGRect
    var scale: CGFloat
    var framesPerSecond: Int

    /// The globe's largest width in pixels, which sets the size of the earth picture.
    var widestGlobe: CGFloat { min(frame.width, frame.height) * scale }
}

extension ScreenShape {
    init(_ screen: NSScreen) {
        self.init(id: (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0,
                  frame: screen.frame, visible: screen.visibleFrame, scale: screen.backingScaleFactor, framesPerSecond: screen.maximumFramesPerSecond)
    }
}

@MainActor
final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let speeds: [(name: String, seconds: Double)] = [
        ("24 seconds a turn", 24), ("4 minutes a turn", 240), ("20 minutes a turn", 1200),
    ]
    private let settings = UserDefaults.standard
    private var engine: Engine!
    private var painter: Painter!
    private var widestGlobe: CGFloat = 2000
    private var shapes: [ScreenShape] = []
    private var updater: Updater!
    private let events = EventStore()
    private var wallpapers: [Wallpaper] = []
    private var statusItem: NSStatusItem!
    private var powerTimer: Timer?
    private let network = NWPathMonitor()
    private var appearance: NSKeyValueObservation?
    private var themeChoice: ThemeChoice { chosen("theme", .night) }
    private var style: Style { Style(theme: themeChoice.theme, palette: chosen("colors", .byLayer), globe: chosen("globe", .lights), tilt: chosen("from", .south)) }
    private func chosen<T: RawRepresentable>(_ key: String, _ standard: T) -> T where T.RawValue == String { settings.string(forKey: key).flatMap(T.init) ?? standard }

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings.register(defaults: ["secondsPerTurn": 240.0, "showLabels": true, "showPanels": true, "show": Show.salt.rawValue, "includeForecast": false])
        do {
            engine = Engine(stores: try Species.allCases.map { try FieldStore(species: $0, folder: FieldStore.defaultFolder($0)) },
                            show: settings.string(forKey: "show").flatMap(Show.init) ?? .salt, includesForecast: settings.bool(forKey: "includeForecast"))
            widestGlobe = NSScreen.screens.map { ScreenShape($0).widestGlobe }.max() ?? widestGlobe
            painter = try Painter(earth: Self.earth, widestGlobe: widestGlobe)
            painter.style = style
        } catch {
            let alert = NSAlert()
            alert.messageText = "Goddard GEOS Backgrounds could not start"
            alert.informativeText = String(describing: error)
            alert.runModal()
            return NSApp.terminate(nil)
        }
        engine.secondsPerTurn = settings.double(forKey: "secondsPerTurn")

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "globe.americas", accessibilityDescription: "Goddard GEOS Backgrounds")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        // The menu is the only control, so the icon comes back even if it was removed before.
        statusItem.isVisible = true

        rebuild()
        appearance = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor in self?.applyStyle() }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(rebuild),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        powerTimer = .scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.matchPower() }
        }
        updater = Updater(engine: engine)
        updater.onChange = { [weak self] in
            guard let self, engine.paused else { return }
            wallpapers.forEach { $0.visibilityChanged() }
        }
        updater.start()
        events.onChange = { [weak self] in self?.showEvents() }
        events.run(settings.bool(forKey: "showEvents"))
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            // Wi-Fi needs a moment after waking.
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { MainActor.assumeIsolated { self?.updater.checkSoon() } }
        }
        network.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            MainActor.assumeIsolated { self?.updater.checkSoon() }
        }
        network.start(queue: .main)
    }

    /// Opening the app again brings up the menu, for when the icon has no room or is turned off.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        DispatchQueue.main.async { [menu = statusItem.menu] in menu?.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) }
        return false
    }

    static var earth: URL {
        Bundle.main.url(forResource: "black-marble-2016", withExtension: "jpg") ?? URL(filePath: "Resources/black-marble-2016.jpg")
    }

    @objc private func rebuild() {
        let now = NSScreen.screens.map { ScreenShape($0) }
        guard wallpapers.isEmpty || now != shapes else { return }
        shapes = now
        build()
    }

    private func applyStyle() {
        guard painter.style != style else { return }
        painter.style = style
        build()
    }

    private func build() {
        // A wider screen than any before needs a larger earth picture, or the lights are soft.
        if let widest = shapes.map(\.widestGlobe).max(), widest > widestGlobe, let larger = try? Painter(earth: Self.earth, widestGlobe: widest) {
            larger.style = painter.style
            (painter, widestGlobe) = (larger, widest)
        }
        // The old windows go once the new ones are up, so the desktop picture never shows between them.
        let old = wallpapers, first = old.isEmpty
        wallpapers = NSScreen.screens.map { Wallpaper(screen: $0, engine: engine, painter: painter, fadeIn: first) }
        wallpapers.forEach { $0.setLabels(visible: settings.bool(forKey: "showLabels")) }
        wallpapers.forEach { $0.setPanels(visible: settings.bool(forKey: "showPanels")) }
        showEvents()
        // A window made while covered is never told so, and would draw unseen.
        wallpapers.forEach { $0.visibilityChanged() }
        old.forEach { $0.close() }
        matchPower()
    }

    private func matchPower() {
        let source = IOPSGetProvidingPowerSourceType(IOPSCopyPowerSourcesInfo().takeRetainedValue())?.takeUnretainedValue() as String?
        let saving = source == kIOPMBatteryPowerKey || ProcessInfo.processInfo.isLowPowerModeEnabled
        wallpapers.forEach { $0.setFrameRate(saving: saving) }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, on: Bool = false, to target: NSMenu? = nil, tag: Int = 0) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = on ? .on : .off
            item.tag = tag
            (target ?? menu).addItem(item)
        }
        if let w = engine.window { add("\(engine.layers.map(\.name).joined(separator: " and ")): \(w.oldest.label) to \(w.newest.label)", nil) }
        if engine.includesForecast, let w = engine.window {
            if !engine.layers.allSatisfy(\.hasForecast) {
                add("Forecast: none for \(engine.species.name.lowercased())", nil)
            } else if let run = w.run {
                add("Forecast: to \(w.last.label), run started \(run.label)", nil)
            } else {
                add(engine.nextRun != nil ? "Forecast: starts when the loop restarts" : engine.forecastStatus ?? "No forecast to show yet", nil)
            }
        }
        for status in engine.statuses { add(status, nil) }
        menu.addItem(.separator())
        add(engine.paused ? "Resume" : "Pause", #selector(togglePause))
        let showMenu = NSMenu()
        for (i, show) in Show.allCases.enumerated() { add(show.name, #selector(setShow), on: engine.show == show, to: showMenu, tag: i) }
        let showItem = NSMenuItem(title: "Show", action: nil, keyEquivalent: "")
        showItem.submenu = showMenu
        menu.addItem(showItem)
        func choices<T: CaseIterable & Equatable>(_ title: String, _ all: T.Type, _ now: T, _ action: Selector, name: (T) -> String, in given: NSMenu? = nil) -> NSMenu {
            let submenu = given ?? NSMenu()
            for (i, choice) in T.allCases.enumerated() { add(name(choice), action, on: choice == now, to: submenu, tag: i) }
            if given == nil {
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.submenu = submenu
                menu.addItem(item)
            }
            return submenu
        }
        let now = painter.style
        _ = choices("Theme", ThemeChoice.self, themeChoice, #selector(setTheme), name: \.name)
        let colors = choices("Colors", Palette.self, now.palette, #selector(setColors), name: \.name)
        for (item, palette) in zip(colors.items, Palette.allCases) { item.image = Self.swatch(Style(theme: now.theme, palette: palette), engine.species) }
        let globe = choices("Globe", Globe.self, now.globe, #selector(setGlobe), name: { $0.name(in: now.theme) })
        globe.addItem(.separator())
        _ = choices("", Tilt.self, now.tilt, #selector(setTilt), name: \.name, in: globe)
        add("Include Forecast", #selector(toggleForecast), on: engine.includesForecast)
        let speedMenu = NSMenu()
        for (i, speed) in Self.speeds.enumerated() {
            add(speed.name, #selector(setSpeed), on: engine.secondsPerTurn == speed.seconds, to: speedMenu, tag: i)
        }
        let speedItem = NSMenuItem(title: "Speed", action: nil, keyEquivalent: "")
        speedItem.submenu = speedMenu
        menu.addItem(speedItem)
        add("Show Labels", #selector(toggleLabels), on: settings.bool(forKey: "showLabels"))
        add("Show Data Panels", #selector(togglePanels), on: settings.bool(forKey: "showPanels"))
        let hasEvents = !settings.bool(forKey: "showEvents") || events.has(engine.layers, in: engine.window, secondsPerDay: engine.paused ? .infinity : engine.secondsPerTurn / 17)
        add("Show Events" + (hasEvents ? "" : " (none to show for \(engine.layers.map(\.name).joined(separator: " and ").lowercased()))"), #selector(toggleEvents), on: settings.bool(forKey: "showEvents"))
        add("Open at Login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        menu.addItem(.separator())
        add("About the Data", #selector(about))
        add("Quit Goddard GEOS Backgrounds", #selector(quit))
    }

    @objc private func togglePause() {
        engine.paused.toggle()
        wallpapers.forEach { $0.visibilityChanged() }
    }

    @objc private func setShow(_ item: NSMenuItem) {
        engine.show = Show.allCases[item.tag]
        settings.set(engine.show.rawValue, forKey: "show")
        updater.checkNow()
        if engine.paused { wallpapers.forEach { $0.visibilityChanged() } }
    }

    @objc private func setTheme(_ item: NSMenuItem) { choose(ThemeChoice.allCases[item.tag].rawValue, "theme") }
    @objc private func setColors(_ item: NSMenuItem) { choose(Palette.allCases[item.tag].rawValue, "colors") }
    @objc private func setGlobe(_ item: NSMenuItem) { choose(Globe.allCases[item.tag].rawValue, "globe") }
    @objc private func setTilt(_ item: NSMenuItem) { choose(Tilt.allCases[item.tag].rawValue, "from") }
    private func choose(_ value: String, _ key: String) {
        settings.set(value, forKey: key)
        applyStyle()
    }

    /// A small color bar for the menu, in the colors of the layer on screen.
    private static func swatch(_ style: Style, _ species: Species) -> NSImage {
        NSImage(size: NSSize(width: 48, height: 12), flipped: false) { box in
            let colors = (0...8).compactMap { NSColor(cgColor: species.color(at: 0.12 + 0.11 * Float($0), alpha: 1, in: style.core(layers: 1))) }
            NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).addClip()
            NSGradient(colors: colors)?.draw(in: box, angle: 0)
            return true
        }
    }

    @objc private func toggleForecast() {
        engine.includesForecast.toggle()
        settings.set(engine.includesForecast, forKey: "includeForecast")
        updater.checkNow()
        if engine.paused { wallpapers.forEach { $0.visibilityChanged() } }
    }

    @objc private func setSpeed(_ item: NSMenuItem) {
        engine.secondsPerTurn = Self.speeds[item.tag].seconds
        settings.set(engine.secondsPerTurn, forKey: "secondsPerTurn")
        matchPower()
    }

    @objc private func toggleLabels() {
        settings.set(!settings.bool(forKey: "showLabels"), forKey: "showLabels")
        wallpapers.forEach { $0.setLabels(visible: settings.bool(forKey: "showLabels")) }
    }

    @objc private func togglePanels() {
        settings.set(!settings.bool(forKey: "showPanels"), forKey: "showPanels")
        wallpapers.forEach { $0.setPanels(visible: settings.bool(forKey: "showPanels")) }
    }

    @objc private func toggleEvents() {
        settings.set(!settings.bool(forKey: "showEvents"), forKey: "showEvents")
        events.run(settings.bool(forKey: "showEvents"))
        showEvents()
    }
    private func showEvents() { wallpapers.forEach { $0.setEvents(settings.bool(forKey: "showEvents") ? events.events : nil) } }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { NSAlert(error: error).runModal() }
    }

    @objc private func about() {
        let alert = NSAlert()
        alert.messageText = "About the data"
        alert.informativeText = """
        NASA GEOS Forward Processing (GEOS-FP). Salt and dust: tavg3_2d_aer_Nx, SSEXTTAU and DUEXTTAU, optical depth at 550 nm, three-hour averages. Carbon: the same collection, OCEXTTAU plus BCEXTTAU plus BREXTTAU, organic, black and brown carbon optical depth. It comes from fire smoke, plants and pollution, so it is not all smoke. Sulfate and nitrate: SUEXTTAU plus NIEXTTAU, which come from people and from nature. All aerosols: TOTEXTTAU, the total of every kind. Water vapor: inst3_2d_asm_Nx, TQV, total water vapor in the air column in kg/m², instants three hours apart. Rain and snow: tavg3_2d_smp_Nx, PRECTOT, total precipitation as millimeters of water per hour, three-hour averages. All are output of a model that takes in observations, not measurements.

        The numbers at the upper right and beside the globe are computed by this app from those fields, weighted by the cosine of latitude. Where the corners beside the globe are too small, the data panels are left out.

        The grid is 0.3125° by 0.25°, about 17 miles north to south. Between two times, the app estimates how what is shown moved and slides the two neighboring fields along that path. The fields on either side help shape the curve. The movement is an estimate, not NASA's wind. Blending softens fine detail, so the app restores that contrast on average, which is also an estimate, not detail from NASA. Each layer fades out where a field is missing and at the end of each loop.

        Include Forecast adds 5 days of any layer but water vapor after the newest analysis, all from one GEOS-FP forecast run. NASA says these forecasts are experimental and produced for research purposes only. The word Forecast, the dashed part of the timeline and a hollow marker show when they are on screen. The 17-day numbers leave them out.

        Show Events adds names of storms, large wildfires and volcanoes from NASA's Earth Observatory Natural Event Tracker (EONET). They are reports, not part of the model, and most come from the Joint Typhoon Warning Center, the Global Disaster Alert and Coordination System and the Smithsonian Institution's Global Volcanism Program. EONET calls its places and times approximate, and for general information only. A storm moves in a straight line between reports at most a day apart. A fire or volcano shows only on the day of its report, and not at 24 seconds a turn, where a day is too short to read. Only a few are shown at once, and an event near something seen in a field is not proof that it caused it.

        Each layer has its own fixed color scale, so equal brightness does not mean equal amounts. Water vapor uses a linear scale that is clear below \(String(format: "%g", Species.vapor.bottom)) kg/m². Rain and snow use a logarithmic scale that is clear below \(String(format: "%g", Species.rain.bottom)) mm/h. The others use square-root scales. Shown together, salt and dust share one cube-root scale, where equal position on the two color bars means equal amounts and overlapping color is an average of the two. Above \(String(format: "%g", Species.salt.top)) for salt, \(String(format: "%g", Species.dust.top)) for dust, \(String(format: "%g", Species.carbon.top)) for carbon, \(String(format: "%g", Species.sulfateNitrate.top)) for sulfate and nitrate, \(String(format: "%g", Species.allAerosols.top)) for all aerosols, \(String(format: "%g", Species.vapor.top)) kg/m² for vapor and \(String(format: "%g", Species.rain.top)) mm/h for rain and snow, the color only gets slightly lighter, or darker in the Day theme, where darker means more. Coastlines are darkened in the water vapor view and in salt and dust together, where color can hide the land. Theme, Colors and Globe in the menu change only how the data is drawn, never the data or its scale. On the shared scale the color stops changing at \(String(format: "%g", Species.sharedTop)).

        The GEOS data used in this project have been provided by the Global Modeling and Assimilation Office (GMAO) at NASA Goddard Space Flight Center through the online data portal in the NASA Center for Climate Simulation. Lights: NASA Earth Observatory images by Joshua Stevens, using Suomi NPP VIIRS data from Miguel Román, NASA GSFC. This app is not made or endorsed by NASA.

        The land is cooled and Antarctica is darkened, so that the data and city lights stand out. The lights are a fixed picture, so every place is shown at night all the time. The Day theme leaves them out.
        """
        NSApp.activate()
        alert.runModal()
    }

    @objc private func quit() { NSApp.terminate(nil) }
}
