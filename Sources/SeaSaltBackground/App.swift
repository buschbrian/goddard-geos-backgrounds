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
    private let settings: UserDefaults
    // Not private, so that the tests can set up an app that is not running.
    var engine: Engine!
    var painter: Painter!
    private var widestGlobe: CGFloat = 2000
    private var shapes: [ScreenShape] = []
    private var updater: Updater!
    private var compressor: Compressor!
    var wallpapers: [Wallpaper] = []
    var glass: Glass!
    private var statusItem: NSStatusItem!
    private var powerTimer: Timer?
    var pressure: Pressure?
    var isOnBattery = { IOPSGetProvidingPowerSourceType(IOPSCopyPowerSourcesInfo().takeRetainedValue())?.takeUnretainedValue() as String? == kIOPMBatteryPowerKey }
    private let network = NWPathMonitor()
    private var appearance: NSKeyValueObservation?
    private var isMenuOpen = false
    private lazy var aboutWindow = About.makeWindow(engine.choice.unconfirmed)
    private var themeChoice: ThemeChoice { chosen("theme", .night) }
    private var lighter: Lighter { chosen("lighter", .automatic) }
    private var cities: CityDensity { chosen("cities", .standard) }
    private var style: Style { Style(theme: themeChoice.theme, palette: chosen("colors", .byLayer), globe: chosen("globe", .lights), tilt: chosen("from", .south)) }
    init(settings: UserDefaults = .standard) { self.settings = settings }

    /// Before the 30 days, a speed was saved as seconds for each turn of 17: 24, 240 or 1200 for Fast, Normal and Slow.
    static func keepSpeed(in settings: UserDefaults) {
        let old = settings.double(forKey: "secondsPerTurn")
        guard old > 0 else { return }
        if settings.object(forKey: "secondsPerDay") == nil { settings.set(old < 100 ? 2.0 : old > 600 ? 40 : 8, forKey: "secondsPerDay") }
        settings.removeObject(forKey: "secondsPerTurn")
    }

    private func chosen<T: RawRepresentable>(_ key: String, _ standard: T) -> T where T.RawValue == String { settings.string(forKey: key).flatMap(T.init) ?? standard }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.keepSpeed(in: settings)
        settings.register(defaults: ["secondsPerDay": 8.0, "showPlaces": true, "homeValue": true, "showBorders": true, "showPanels": true, "glassFades": true, "show": Show.salt.rawValue, "includeForecast": false])
        do {
            let choice = Choice(in: settings)
            engine = Engine(stores: try Species.allCases.filter(choice.unconfirmed.offers).map { try FieldStore(species: $0, folder: FieldStore.defaultFolder($0)) },
                            choice: choice, includesForecast: settings.bool(forKey: "includeForecast"))
            widestGlobe = NSScreen.screens.map { ScreenShape($0).widestGlobe }.max() ?? widestGlobe
            painter = try makePainter(widestGlobe, style)
            painter.showsBorders = settings.bool(forKey: "showBorders")
            painter.style = style
            matchDaylight()
        } catch {
            let alert = NSAlert()
            alert.messageText = "GEOS Visualization Background could not start"
            alert.informativeText = String(describing: error)
            alert.runModal()
            return NSApp.terminate(nil)
        }
        engine.secondsPerDay = max(settings.double(forKey: "secondsPerDay"), 1)
        matchReduceMotion()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "globe.americas", accessibilityDescription: "GEOS Visualization Background")
        statusItem.button?.setAccessibilityLabel("GEOS Visualization Background")
        statusItem.button?.toolTip = "GEOS Visualization Background"
        let menu = NSMenu()
        menu.delegate = self
        NSApp.mainMenu = About.makeKeys()
        statusItem.menu = menu
        // The menu is the only control, so the icon comes back even if it was removed before.
        statusItem.isVisible = true

        glass = Glass(engine: engine, painter: painter)
        pressure = Pressure { [weak self] in self?.matchPower() }
        rebuild()
        glass.fades = settings.bool(forKey: "glassFades")
        glass.strength = chosen("glass", .off)
        appearance = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor in self?.applyStyle() }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(rebuild),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        powerTimer = .scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.matchPower()
                // The present goes on while the loop is paused.
                if self?.engine.daylight == .now { self?.redrawIfPaused() }
                // One that still opens at login may start after this one.
                FormerName.copies().forEach { $0.terminate() }
            }
        }
        updater = Updater(engine: engine)
        updater.onChange = { [weak self] in
            self?.redrawIfPaused()
            self?.refreshMenu()
        }
        compressor = Compressor(Species.allCases.filter(engine.choice.unconfirmed.offers).map { ($0, engine[$0].store.folder) })
        compressor.onChange = { [weak self] in self?.refreshMenu() }
        updater.compresses = settings.bool(forKey: "compressData")
        if updater.compresses { compressor.start() } else { Task { await compressor.count() } }
        engine.onStatistics = { [weak self] in self?.redrawIfPaused() }
        updater.start()
        overlays.match()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(matchReduceMotion),
                                                          name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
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

    /// Other running copies of this app, wherever they are.
    static func others() -> [NSRunningApplication] {
        guard let id = Bundle.main.bundleIdentifier else { return [] }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0.processIdentifier != getpid() && !$0.isTerminated }
    }

    static var earth: URL {
        Bundle.main.url(forResource: "black-marble-2016", withExtension: "jpg") ?? URL(filePath: "Resources/black-marble-2016.jpg")
    }

    static var land: URL {
        Bundle.main.url(forResource: "land-50m", withExtension: "bin") ?? URL(filePath: "Resources/land-50m.bin")
    }

    static var borders: URL {
        Bundle.main.url(forResource: "borders-50m", withExtension: "bin") ?? URL(filePath: "Resources/borders-50m.bin")
    }

    @objc private func rebuild() {
        let now = NSScreen.screens.map { ScreenShape($0) }
        guard wallpapers.isEmpty || now != shapes else { return }
        shapes = now
        build()
    }

    private func applyStyle() {
        guard painter.style != style else { return }
        if style.showsLights, !painter.hasLights {
            // Reading them takes a third of a second, so the old look stays until they are here.
            Task {
                guard await painter.prepareLights() else { return }
                // Setting the same look again frees the lights, if another was chosen meanwhile.
                if painter.style == style { painter.style = style } else { applyStyle() }
            }
            return
        }
        painter.style = style
        build()
    }

    private func makePainter(_ widest: CGFloat, _ style: Style) throws -> Painter {
        try Painter(earth: Self.earth, borders: Self.borders, widestGlobe: widest, style: style, isLighter: lighter.isOn())
    }

    /// A wider screen than any before needs a larger earth picture, or the lights are soft. Lighter has a smaller one.
    func matchPainter() {
        let widest = max(shapes.map(\.widestGlobe).max() ?? 0, widestGlobe)
        if widest > widestGlobe || lighter.isOn() != painter.isLighter, let other = try? makePainter(widest, painter.style) {
            other.showsBorders = painter.showsBorders
            other.readiesSun = painter.readiesSun
            // Said again, this readies its shaders.
            other.style = painter.style
            (painter, widestGlobe) = (other, widest)
        }
    }

    private func build() {
        matchPainter()
        // A city that was removed or moved is no place to be.
        if let place = engine.destination, !Place.own(in: settings).contains(where: place.isSame) { engine.flyBack() }
        // The old windows go once the new ones are up, so the desktop picture never shows between them.
        let old = wallpapers, first = old.isEmpty
        wallpapers = NSScreen.screens.map { Wallpaper(screen: $0, engine: engine, painter: painter, arrangement: Arrangement(in: settings), own: Place.own(in: settings), cities: cities, fadeIn: first) }
        wallpapers.forEach { $0.setPlaces(visible: settings.bool(forKey: "showPlaces")) }
        wallpapers.forEach { $0.setPanels(visible: settings.bool(forKey: "showPanels")) }
        wallpapers.forEach { $0.setHomeValue(visible: settings.bool(forKey: "homeValue")) }
        overlays.draw()
        // A window made while covered is never told so, and would draw unseen.
        wallpapers.forEach { $0.visibilityChanged() }
        old.forEach { $0.close() }
        glass.painter = painter
        glass.screens = wallpapers.map { ($0.frame, $0.layout) }
        matchPower()
    }

    func matchPower() {
        let saving = isOnBattery() && (painter.isLighter || !settings.bool(forKey: "fullRateOnBattery")), isPressed = pressure?.isOn ?? false   // none yet if it is hot from the start
        wallpapers.forEach { $0.setFrameRate(saving: saving, isPressed: isPressed) }
        // Either way the glass draws 30.
        glass.saving = saving || isPressed
    }

    /// From the setting, at the start and after a change.
    private func matchDaylight() {
        engine.daylight = chosen("daylight", .off)
        painter.readiesSun = engine.daylight != .off
    }

    @objc func setDaylight(_ item: NSMenuItem) {
        settings.set(Daylight.allCases[item.tag].rawValue, forKey: "daylight")
        matchDaylight()
        redrawIfPaused()
    }

    /// Reduce Motion keeps the globe still unless the menu says otherwise. The data still moves, because that is what the app shows.
    nonisolated static func turnsGlobe(chosen: Bool?, reduceMotion: Bool) -> Bool { chosen ?? !reduceMotion }

    @objc private func matchReduceMotion() {
        engine.cutsFlights = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        engine.turnsGlobe = Self.turnsGlobe(chosen: settings.object(forKey: "turnsGlobe") as? Bool, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        redrawIfPaused()
    }

    @objc func toggleTurning() {
        let turns = !engine.turnsGlobe, usual = Self.turnsGlobe(chosen: nil, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        // Back to the usual, it follows Reduce Motion again.
        settings.set(turns == usual ? nil : turns, forKey: "turnsGlobe")
        matchReduceMotion()
    }

    private var contents: MenuContents {
        MenuContents(engine: engine, loading: updater.loading, freshness: engine.choice.species.map(updater.freshness), style: painter.style, theme: themeChoice, showsPlaces: settings.bool(forKey: "showPlaces"), showsBorders: painter.showsBorders,
                     showsPanels: settings.bool(forKey: "showPanels"), arrangement: Arrangement(in: settings), hasSides: wallpapers.contains(where: \.hasSides), textSizes: wallpapers.reduce([]) { $0.union($1.textSizes) }, globeSizes: wallpapers.reduce([]) { $0.union($1.globeSizes) }, own: Place.own(in: settings), cities: cities,
                     fullRateOnBattery: settings.bool(forKey: "fullRateOnBattery"), opensAtLogin: SMAppService.mainApp.status == .enabled, showsHomeValue: settings.bool(forKey: "homeValue"),
                     overlays: Overlay.chosen(in: settings), empty: overlays.empty,
                     glass: NSWorkspace.shared.urlForApplication(withBundleIdentifier: Glass.program) == nil ? nil : glass.strength, glassFades: glass.fades, lighter: lighter,
                     compresses: updater.compresses, saved: compressor.saved, compressing: compressor.progress)
    }

    func menuNeedsUpdate(_ menu: NSMenu) { menu.items = contents.items(for: self) }
    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
        Task { await compressor.count() }
    }
    private func refreshMenu() {
        if isMenuOpen, let menu = statusItem.menu { MenuContents.refresh(menu, with: contents.items(for: self)) }
    }
    func menuDidClose(_ menu: NSMenu) { isMenuOpen = false }

    /// Nothing else draws while paused.
    private func redrawIfPaused() {
        if engine.paused { wake() }
    }
    private func wake() {
        wallpapers.forEach { $0.visibilityChanged() }
        glass.redraw()
    }

    @objc func togglePause() {
        engine.paused.toggle()
        wake()
    }

    @objc func jumpToStart() {
        engine.jumpToStart()
        redrawIfPaused()
    }

    @objc func jumpToNewestDay() {
        engine.jumpToNewestDay()
        redrawIfPaused()
    }

    @objc func setShow(_ item: NSMenuItem) {
        engine.show = Show.allCases[item.tag]
        showChoice()
    }
    @objc func setSubject(_ item: NSMenuItem) { enter(Subject.allCases[item.tag]) }
    @objc func nextSubject() { contents.nextSubject.map(enter) }
    private func enter(_ subject: Subject) {
        engine.choice = engine.choice(in: subject)
        showChoice()
        overlays.match()
    }
    private func showChoice() {
        engine.choice.save(in: settings)
        updater.choiceChanged()
        redrawIfPaused()
    }

    @objc func setTheme(_ item: NSMenuItem) { choose(ThemeChoice.allCases[item.tag].rawValue, "theme") }
    @objc func setColors(_ item: NSMenuItem) { choose(Palette.allCases[item.tag].rawValue, "colors") }
    @objc func setGlobe(_ item: NSMenuItem) { choose(Globe.allCases[item.tag].rawValue, "globe") }
    @objc func setTilt(_ item: NSMenuItem) { choose(Tilt.allCases[item.tag].rawValue, "from") }
    @objc func setGlass(_ item: NSMenuItem) {
        glass.strength = GlassStrength.allCases[item.tag]
        settings.set(glass.strength.rawValue, forKey: "glass")
    }
    @objc func toggleGlassFades() {
        glass.fades.toggle()
        settings.set(glass.fades, forKey: "glassFades")
    }
    private func choose(_ value: String, _ key: String) {
        settings.set(value, forKey: key)
        applyStyle()
    }

    @objc func checkForData() { updater.checkNow() }

    /// Turned off, what is packed stays so and can still be read.
    @objc func toggleCompression() {
        updater.compresses.toggle()
        settings.set(updater.compresses, forKey: "compressData")
        Task {
            await compressor.stop()
            if updater.compresses { compressor.start() }
        }
    }

    @objc func toggleForecast() {
        engine.includesForecast.toggle()
        settings.set(engine.includesForecast, forKey: "includeForecast")
        updater.checkNow()
        redrawIfPaused()
    }

    @objc func setSpeed(_ item: NSMenuItem) {
        engine.secondsPerDay = MenuContents.speeds[item.tag].seconds
        settings.set(engine.secondsPerDay, forKey: "secondsPerDay")
        matchPower()
        redrawIfPaused()
    }

    @objc func toggleFullRate() {
        settings.set(!settings.bool(forKey: "fullRateOnBattery"), forKey: "fullRateOnBattery")
        matchPower()
    }

    @objc func setLighter(_ item: NSMenuItem) {
        settings.set(Lighter.allCases[item.tag].rawValue, forKey: "lighter")
        build()
    }

    @objc func togglePlaces() {
        settings.set(!settings.bool(forKey: "showPlaces"), forKey: "showPlaces")
        wallpapers.forEach { $0.setPlaces(visible: settings.bool(forKey: "showPlaces")) }
    }

    @objc func toggleHomeValue() {
        settings.set(!settings.bool(forKey: "homeValue"), forKey: "homeValue")
        wallpapers.forEach { $0.setHomeValue(visible: settings.bool(forKey: "homeValue")) }
    }

    @objc func setChart(_ item: NSMenuItem) { arrange { $0.chart = ChartSubject.allCases[item.tag] } }

    @objc func setCities(_ item: NSMenuItem) {
        settings.set(CityDensity.allCases[item.tag].rawValue, forKey: "cities")
        settings.set(true, forKey: "showPlaces")
        build()
    }

    @objc func toggleBorders() {
        painter.showsBorders.toggle()
        settings.set(painter.showsBorders, forKey: "showBorders")
        wake()
    }

    @objc func togglePanels() {
        settings.set(!settings.bool(forKey: "showPanels"), forKey: "showPanels")
        wallpapers.forEach { $0.setPanels(visible: settings.bool(forKey: "showPanels")) }
    }

    @objc func togglePanel(_ item: NSMenuItem) { arrange { $0.toggle(Panel.allCases[item.tag]) } }
    @objc func swapRow(_ item: NSMenuItem) { arrange { $0.swapped.formSymmetricDifference([Row.allCases[item.tag]]) } }
    @objc func setTextSize(_ item: NSMenuItem) { arrange { $0.text = TextSize.allCases[item.tag] } }
    @objc func setGlobeSize(_ item: NSMenuItem) { arrange { $0.globe = GlobeSize.allCases[item.tag] } }
    @objc func resetPanels() { arrange { $0 = Arrangement() } }
    private func arrange(_ change: (inout Arrangement) -> Void) {
        var now = Arrangement(in: settings)
        change(&now)
        now.save(in: settings)
        build()
    }

    @objc func changeHome(_ item: NSMenuItem) {
        showCities(Place.changingHome(item.tag, in: Place.own(in: settings)))
    }

    /// A home that the view from here hardly shows brings another view with it.
    private func showCities(_ own: [Place]) {
        Place.save(own, in: settings)
        settings.set(true, forKey: "showPlaces")
        if let home = own.first(where: \.isHome) { settings.set(style.tilt.showing(latitude: home.latitude).rawValue, forKey: "from") }
        // A new look builds everything again.
        if painter.style != style { applyStyle() } else { build() }
    }

    @objc func setHome() { add(isHome: true) }
    @objc func addCity() { add(isHome: false) }
    private func add(isHome: Bool) {
        CityDialog.run(isHome: isHome, view: style.tilt) { [self] city in
            let new = Place.adding(city, to: Place.own(in: settings))
            if new.last!.isHome { return showCities(new) }
            Place.save(new, in: settings)
            settings.set(true, forKey: "showPlaces")
            build()
        }
    }

    @objc func removeCity(_ item: NSMenuItem) {
        var own = Place.own(in: settings)
        guard own.indices.contains(item.tag) else { return }
        own.remove(at: item.tag)
        // Without any, Only Yours would leave the globe with no names and no way to see why.
        if own.isEmpty, cities == .own { settings.set(CityDensity.standard.rawValue, forKey: "cities") }
        Place.save(own, in: settings)
        build()
    }

    /// To the city with that place in the list, or back if the globe is there or on its way.
    @objc func flyToCity(_ item: NSMenuItem) {
        let own = Place.own(in: settings)
        guard own.indices.contains(item.tag) else { return }
        engine.fly(to: own[item.tag])
        redrawIfPaused()
    }
    @objc func flyBack() { engine.flyBack() }

    @objc func toggleOverlay(_ item: NSMenuItem) {
        Overlay.allCases[item.tag].toggle(in: settings)
        overlays.match()
    }
    private func shows(_ overlay: Overlay) -> Bool { engine.choice.draws(overlay, chosen: Overlay.chosen(in: settings)) }
    private lazy var overlays = OverlayRunner(isOn: { [unowned self] in shows($0) }, source: { [unowned self] in source(of: $0) })

    /// All the app knows about each overlay: where it comes from, how it is drawn and when it has nothing to show.
    private let events = EventStore(), satellites = SatelliteStore()
    private func source(of overlay: Overlay) -> OverlayRunner.Source {
        switch overlay {
        case .events: .init(store: events, draw: { [unowned self] on in wallpapers.forEach { $0.setEvents(on ? events.events : nil) } },
                            isEmpty: { [unowned self] in !events.has(engine.layers, in: engine.window, secondsPerDay: engine.paused ? .infinity : engine.secondsPerDay) })
        case .satellites: .init(store: satellites, draw: { [unowned self] on in
            wallpapers.forEach { $0.setSatellites(on ? satellites.tracks : nil, hasAnswer: satellites.hasAnswer, isUnanswered: satellites.isUnanswered) }
        }, isEmpty: { [unowned self] in satellites.hasAnswer && !satellites.has(at: .now) })
        }
    }

    @objc func toggleLogin() {
        // Turned off in System Settings, only that page can turn it on again.
        if SMAppService.mainApp.status == .requiresApproval { return SMAppService.openSystemSettingsLoginItems() }
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { NSAlert(error: error).runModal() }
    }

    @objc func removeData(_ item: NSMenuItem) {
        let species = Species.allCases[item.tag], question = MenuContents.removalQuestion(species, bytes: engine[species].store.bytesOnDisk)
        let alert = NSAlert()
        alert.messageText = question.title
        alert.informativeText = question.text
        let remove = alert.addButton(withTitle: "Remove")
        remove.hasDestructiveAction = true
        remove.keyEquivalent = ""
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task {
            await updater.stop(species)
            await compressor.stop()
            defer { if updater.compresses { compressor.start() } }
            do { try engine.remove(species) } catch { NSAlert(error: error).runModal() }
        }
    }

    @objc func about() {
        if !aboutWindow.isVisible { aboutWindow.center() }
        NSApp.activate()
        aboutWindow.makeKeyAndOrderFront(nil)
    }

    @objc func quit() { NSApp.terminate(nil) }
}
