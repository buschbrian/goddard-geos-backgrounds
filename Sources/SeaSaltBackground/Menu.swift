import AppKit
import SaltCore

/// How much of a choice's data is on disk, in words for the menu.
enum LayerState: Equatable {
    case absent(toGo: Int)
    case loading(have: Int, of: Int, toGo: Int)
    case partial(have: Int, of: Int, toGo: Int)
    case stopped(String)
    case ready(newest: ModelStep, bytes: Int)

    /// isLoading is true for the choice on screen and for the layer being downloaded now.
    @MainActor
    init(_ tracks: [Track], isLoading: Bool, bytes: (Species) -> Int) {
        let missing = tracks.map { track in track.window.map { track.store.missing(in: $0).count } ?? FieldWindow.count }
        let all = FieldWindow.count * tracks.count, have = all - missing.reduce(0, +)
        let toGo = zip(tracks, missing).map { $0.species.downloadBytes / FieldWindow.count * $1 }.reduce(0, +)
        if missing.allSatisfy({ $0 <= Track.holesAllowed }), let newest = tracks.compactMap(\.window?.newest).min(by: { $0.date < $1.date }) {
            self = .ready(newest: newest, bytes: tracks.map { bytes($0.species) }.reduce(0, +))
        } else if isLoading {
            self = tracks.first(where: \.isFilling)?.problem.map(LayerState.stopped) ?? .loading(have: have, of: all, toGo: toGo)
        } else {
            self = have == 0 ? .absent(toGo: toGo) : .partial(have: have, of: all, toGo: toGo)
        }
    }

    var words: String {
        switch self {
        case .absent(let toGo): "Not downloaded yet, about \(Self.size(toGo))"
        case .loading(let have, let all, let toGo): "Loading, \(have) of \(all) fields, about \(Self.size(toGo)) to go"
        case .partial(let have, let all, let toGo): "Partly downloaded, \(have) of \(all) fields, about \(Self.size(toGo)) to go"
        case .stopped(let problem): problem
        case .ready(let newest, let bytes): "Downloaded up to \(newest.dayLabel), \(Self.size(bytes)) on disk"
        }
    }

    /// A few characters for the end of the line. Nil when all is here.
    var badge: String? {
        switch self {
        case .absent(let toGo): Self.size(toGo)
        case .loading(let have, let all, _), .partial(let have, let all, _): "\(have * 100 / all)%"
        case .stopped: "Waiting"
        case .ready: nil
        }
    }

    /// Rounded, because the size of a reply varies a little.
    static func size(_ bytes: Int) -> String {
        let megabytes = Double(bytes) / 1e6
        if megabytes >= 1000 { return String(format: "%.1f GB", megabytes / 1000) }
        let step = megabytes >= 300 ? 50.0 : 5.0
        return "\(max(Int((megabytes / step).rounded() * step), 1)) MB"
    }
}

extension Species {
    /// NASA sends 4 bytes a cell for each variable, and each one's own list of rows and columns as 8 bytes each.
    var downloadBytes: Int {
        guard isModel else { return FieldWindow.count * PictureFeed.perField * PictureFeed.bytes }
        return FieldWindow.count * variable.split(separator: ",").count * (FieldStore.fileSize * 2 + (Int(SALT_COLUMNS) + Int(SALT_ROWS)) * 8)
    }
}

extension FieldStore {
    /// Everything in the layer's folder, forecasts included.
    var bytesOnDisk: Int {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        return (files?.compactMap { try? ($0 as? URL)?.resourceValues(forKeys: [.fileSizeKey]).fileSize } ?? []).reduce(0, +)
    }
}

/// Everything the menu says, from what is given here. Building it shows nothing and changes nothing.
@MainActor
struct MenuContents {
    static let speeds: [(name: String, seconds: Double)] = [
        ("Fast, 2 seconds a day", 2), ("Normal, 8 seconds a day", 8), ("Slow, 40 seconds a day", 40),
    ]

    let engine: Engine
    /// Being downloaded now.
    var loading: Species?
    /// How current the chosen layers are.
    var freshness: [Freshness] = []
    var style = Style(), theme = ThemeChoice.night
    var showsPlaces = true, showsBorders = true, showsPanels = true, arrangement = Arrangement(), hasSides = true, textSizes = Set(TextSize.allCases), globeSizes = Set(GlobeSize.allCases), own: [Place] = [], cities = CityDensity.standard, fullRateOnBattery = false, opensAtLogin = false
    var showsHomeValue = true
    /// The person's own switches, and the overlays with nothing to show now.
    var overlays: Set<Overlay> = [], empty: Set<Overlay> = []
    /// Nil on a Mac without Visual Studio Code.
    var glass: GlassStrength?, glassFades = true
    var lighter = Lighter.automatic, memory = ProcessInfo.processInfo.physicalMemory
    /// Whether stored fields are packed, what that saves now, and how far it is with those from before.
    var compresses = false, saved = 0, compressing: (done: Int, all: Int)?

    func state(of show: Show) -> LayerState { state(of: engine.choice.species(of: show)) }
    private func state(of species: [Species]) -> LayerState {
        LayerState(species.map { engine[$0] }, isLoading: species == engine.choice.species || loading.map { species == [$0] } ?? false, bytes: bytes)
    }

    /// Each layer's folder is added up once, for as long as these contents are used.
    private final class Sizes { var known: [Species: Int] = [:] }
    private let sizes = Sizes()
    private func bytes(_ species: Species) -> Int {
        if let known = sizes.known[species] { return known }
        let size = engine[species].store.bytesOnDisk
        sizes.known[species] = size
        return size
    }

    /// The next choice in the subject whose data is already here, so that a key press never starts a large download.
    var next: Show? {
        let all = engine.choice.shows, i = all.firstIndex(of: engine.show)!
        return (1..<all.count).map { all[(i + $0) % all.count] }.first { show in
            show != .turns && show.species.allSatisfy { engine[$0].isReady }
        }
    }

    /// The next subject that would show what is already here.
    var nextSubject: Subject? {
        let all = Subject.allCases.filter(engine.choice.offer.includes), i = all.firstIndex(of: engine.choice.subject)!
        return (1..<all.count).map { all[(i + $0) % all.count] }.first { engine.choice(in: $0).species.allSatisfy { engine[$0].isReady } }
    }

    /// Layers with data on disk that nothing on screen uses.
    var removable: [(species: Species, bytes: Int)] {
        Species.allCases.filter { engine.choice.offer.includes($0) && !engine.choice.species.contains($0) && !engine.layers.contains($0) }
            .map { ($0, bytes($0)) }.filter { $0.1 > 0 }
    }

    /// A status as a short line with the rest under it, in lines of up to 24 characters.
    static func short(_ status: String) -> (title: String, words: String?) {
        if status.hasPrefix("Loading "), let comma = status.lastIndex(of: ",") {
            let name = status[..<comma].dropFirst(8)
            return ("Loading", name.prefix(1).uppercased() + name.dropFirst() + "\n" + status[comma...].dropFirst(2))
        }
        let parts = status.split(separator: ". ", maxSplits: 1).map(String.init), isShort = parts[0].count <= 20
        var lines: [String] = []
        for word in (isShort ? parts.dropFirst().joined() : status).split(separator: " ") {
            if let last = lines.last, last.count + word.count < 24 { lines[lines.count - 1] += " \(word)" } else { lines.append(String(word)) }
        }
        return (isShort ? parts[0] : "Download waiting", lines.isEmpty ? nil : lines.joined(separator: "\n"))
    }

    private var compressionWords: String? {
        if let compressing { return "Working, \(compressing.done * 100 / max(compressing.all, 1))% done" }
        return saved > 0 ? "Saves \(LayerState.size(saved))" : nil
    }

    /// After the dates of the analysis.
    private var forecastWords: String {
        guard engine.includesForecast, let window = engine.window else { return "" }
        if !engine.layers.allSatisfy(\.hasForecast) { return "\nNo forecast for this layer" }
        if window.run != nil { return "\nForecast, experimental\nto \(window.last.dayLabel)" }
        return engine.nextRun != nil ? "\nForecast next loop" : "\nNo forecast yet"
    }

    /// Why the sun of the time shown is not drawn now, to stand under its line.
    private var sunNote: String? {
        let isDrawn = Daylight.shown.time(shown: .now, now: .now, secondsPerDay: engine.secondsPerDay, reducesMotion: engine.cutsFlights) != nil
        return isDrawn ? nil : engine.cutsFlights ? "Not drawn with Reduce Motion" : "Not drawn at the Fast speed"
    }

    static func removalQuestion(_ species: Species, bytes: Int) -> (title: String, text: String) {
        ("Remove the downloaded data for \(species.name.lowercased())?",
         "This frees \(LayerState.size(bytes)) on this Mac. To see this layer again, the app downloads about \(LayerState.size(species.downloadBytes)) from NASA.")
    }

    func items(for target: AnyObject? = nil) -> [NSMenuItem] {
        func item(_ title: String, _ action: Selector? = nil, key: String = "", on: Bool = false, tag: Int = 0, under words: String? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = target
            item.state = on ? .on : .off
            item.tag = tag
            guard let words else { return item }
            if #available(macOS 14.4, *) { item.subtitle = words } else { item.title += ". " + words }
            item.setAccessibilityLabel("\(title). \(words.replacing("\n", with: " "))")
            return item
        }
        func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let parent = item(title)
            parent.submenu = NSMenu(title: title)
            parent.submenu!.items = items
            return parent
        }
        let heading = NSMenuItem.sectionHeader(title:), line = NSMenuItem.separator

        // What is on screen, and how its download is going. Kept to short lines, because the longest one sets the width of the menu.
        let names = engine.layers.map(\.name).enumerated().map { $0 == 0 ? $1 : $1.lowercased() }.joined(separator: " and ")
        let dates = engine.window.map { "\($0.oldest.dayLabel) to \($0.newest.dayLabel)" + forecastWords } ?? "No data yet"
        var all = [engine.paused ? item("Paused", under: names + "\n" + dates) : item(names, under: dates)]
        all += engine.statuses.map { let (title, words) = Self.short($0); return item(title, under: words) }
        all.append(item(engine.paused ? "Resume" : "Pause", #selector(App.togglePause), key: "p"))

        // The state stands at the end of the line, and only where there is something to say.
        func say(_ state: LayerState, before: String = "", on row: NSMenuItem) -> NSMenuItem {
            row.badge = state.badge.map { NSMenuItemBadge(string: $0) }
            row.toolTip = before + state.words
            row.setAccessibilityLabel("\(row.title). \(before)\(state.words)")
            return row
        }
        let subject = engine.choice.subject, offer = engine.choice.offer, nextSubject = nextSubject
        // It names the subject in place of a heading, so that the menu is no longer than without subjects.
        all.append(submenu("Subject: \(subject.name)", Subject.allCases.enumerated().filter { offer.includes($0.element) }.map { i, one in
            let choice = engine.choice(in: one)
            return say(state(of: choice.species), before: choice.show.name + ". ", on: item(one.name, #selector(App.setSubject), on: one == subject, tag: i))
        } + [line(), item(nextSubject.map { "Next Subject: \($0.name)" } ?? "Next Subject", nextSubject == nil ? nil : #selector(App.nextSubject), key: "s")]))
        all += engine.choice.shows.map { show in
            say(state(of: show), before: show.species.allSatisfy(\.isChecked) ? "" : "\(Species.uncheckedName), and its color scale is an estimate. ", on: item(show.name, #selector(App.setShow), key: show.key, on: engine.show == show, tag: Show.allCases.firstIndex(of: show)!))
        }

        func group<T: CaseIterable & Equatable>(_ title: String, _ now: T, _ action: Selector, name: (T) -> String) -> [NSMenuItem] {
            [heading(title)] + T.allCases.enumerated().map { item(name($1), action, on: $1 == now, tag: $0) }
        }
        let globe = [item("City Names", #selector(App.togglePlaces), key: "l", on: showsPlaces),
                     item("Country Borders", #selector(App.toggleBorders), on: showsBorders)]
            // One that is always on in the subject cannot be switched off there.
            + Overlay.allCases.enumerated().filter { offer.includes($0.element) }.map { i, one in
                let isOn = engine.choice.draws(one, chosen: overlays)
                return item(one.name + (isOn && empty.contains(one) ? " (none now)" : ""), subject.overlays.contains(one) ? nil : #selector(App.toggleOverlay), key: one.key, on: isOn, tag: i)
            }
            + [heading("Day and Night")] + Daylight.allCases.enumerated().map { i, one in
                let row = item(one.name, style.theme == .day ? nil : #selector(App.setDaylight), on: engine.daylight == one, tag: i, under: one == .shown ? sunNote : nil)
                if style.theme == .day { row.toolTip = "The Day theme is sunlit all round" }
                return row
            }
            + [heading("How Many Cities")]
            + CityDensity.allCases.enumerated().map { item($1.name, $1 == .own && own.isEmpty ? nil : #selector(App.setCities), on: cities == $1, tag: $0) } + [heading("Your Cities")]
            + own.enumerated().map { i, place in
                let name = place.name.count > 24 ? place.name.prefix(23) + "…" : place.name
                return submenu(place.isHome ? "\(name) (Home)" : name, [item("Fly Here", #selector(App.flyToCity), on: place.isSame(engine.destination), tag: i), item("Home City", #selector(App.changeHome), on: place.isHome, tag: i)]
                    + (place.isHome ? [item("Value at Home", #selector(App.toggleHomeValue), on: showsHomeValue)] : [])
                    + [item("Remove \(name)", #selector(App.removeCity), tag: i)])
            }
            + [item(own.contains(where: \.isHome) ? "Change Home City…" : "Set Home City…", #selector(App.setHome), key: "h"), item("Add a City…", #selector(App.addCity), key: "a")]
            + (own.firstIndex(where: \.isHome).map { [item("Fly Home", #selector(App.flyToCity), key: "g", on: own[$0].isSame(engine.destination), tag: $0)] } ?? [])
            + (engine.destination == nil ? [] : [item("Back to the Globe", #selector(App.flyBack))])
        // A panel cannot be chosen while all of them are off.
        let panels = [item("Show Data Panels", #selector(App.togglePanels), key: "d", on: showsPanels), line()]
            + Panel.allCases.enumerated().map { item($1.name, showsPanels ? #selector(App.togglePanel) : nil, on: arrangement.shows($1), tag: $0) }
            // Only a home gives the chart a second thing to show.
            + (own.contains(where: \.isHome) ? [heading("Chart Shows")] + ChartSubject.allCases.enumerated().map {
                item($1.name, showsPanels && !arrangement.hidden.contains(.chart) ? #selector(App.setChart) : nil, on: arrangement.chart == $1, tag: $0)
            } : [])
            + [heading("Swap Left and Right")]
            // Without room beside the globe the legend and the numbers are parts of the other rows.
            + Row.allCases.enumerated().map { item($1.name, showsPanels && (hasSides || $1 != .middle) ? #selector(App.swapRow) : nil, on: arrangement.swapped.contains($1), tag: $0) }
            + [heading("Text Size")] + TextSize.allCases.enumerated().map { item($1.name, textSizes.contains($1) ? #selector(App.setTextSize) : nil, on: arrangement.text == $1, tag: $0) }
            + [heading("Globe Size")]
            + GlobeSize.allCases.enumerated().map { item($1.name, globeSizes.contains($1) ? #selector(App.setGlobeSize) : nil, on: arrangement.globe == $1, tag: $0) }
            + [line(), item("Put Everything Back", arrangement == Arrangement() ? nil : #selector(App.resetPanels))]

        let colors = group("Colors", style.palette, #selector(App.setColors), name: \.name)
        for (item, palette) in zip(colors.dropFirst(), Palette.allCases) { item.image = Self.swatch(Style(theme: style.theme, palette: palette), engine.species) }
        let next = next
        let compress = item("Compress Stored Data", #selector(App.toggleCompression), on: compresses, under: compressionWords)
        compress.toolTip = "Stores each field in about half the space, with every value kept exactly. An older version of this app cannot read those files."
        // The state of the data, and under it why the forecast is not a newer one.
        let forecast = engine.includesForecast ? engine.forecastStatus : nil
        let news = Freshness.summary(freshness).map { [item($0.title, under: $0.times + (forecast.map { "\n" + $0 } ?? ""))] } ?? forecast.map { [item($0)] } ?? []
        let removals = removable.map { item("\($0.species.name), \(LayerState.size($0.bytes))…", #selector(App.removeData), tag: Species.allCases.firstIndex(of: $0.species)!) }
        all += [line(),
                item("5-Day Forecast", #selector(App.toggleForecast), key: "f", on: engine.includesForecast),
                submenu("On the Globe", globe),
                submenu("Panels and Sizes", panels),
                submenu("Appearance", group("Theme", theme, #selector(App.setTheme), name: \.name) + colors
                    + group("Globe", style.globe, #selector(App.setGlobe)) { $0.name(in: style.theme) } + group("View", style.tilt, #selector(App.setTilt), name: \.name))]
            + (glass.map { now in [submenu("Glass over VS Code", GlassStrength.allCases.enumerated().map { item($1.name, #selector(App.setGlass), on: $1 == now, tag: $0) }
                + [line(), item("Fade While You Work", #selector(App.toggleGlassFades), on: glassFades)])] } ?? [])
            + [
                submenu("Playback", [
                    item("Back to the First Day", #selector(App.jumpToStart), key: "b"),
                    item("Go to the Newest Day", #selector(App.jumpToNewestDay), key: "e"),
                    item(next.map { "Next Layer: \($0.name)" } ?? "Next Layer", next == nil ? nil : #selector(App.setShow), key: "n", tag: next.flatMap(Show.allCases.firstIndex) ?? 0),
                    item("Turn the Globe", #selector(App.toggleTurning), key: "t", on: engine.turnsGlobe),
                    // Lighter draws less on battery, whatever this says.
                    item("Smoothest Motion on Battery", lighter.isOn(memory: memory) ? nil : #selector(App.toggleFullRate), on: fullRateOnBattery),
                    heading("Speed")] + Self.speeds.enumerated().map { item($1.name, #selector(App.setSpeed), on: engine.secondsPerDay == $1.seconds, tag: $0) }
                    + group("Lighter", lighter, #selector(App.setLighter)) { $0 == .automatic ? "Automatic (\($0.isOn(memory: memory) ? "on" : "off") for this Mac)" : $0.name }),
                submenu("Data", news + [item("Check for New Data Now", #selector(App.checkForData), key: "u"),
                                 item("About the Data", #selector(App.about), key: "i"),
                                 compress,
                                 heading("Remove from This Mac")] + (removals.isEmpty ? [item("Nothing to remove")] : removals)),
                line(),
                item("Open at Login", #selector(App.toggleLogin), on: opensAtLogin),
                item("Quit", #selector(App.quit), key: "q")]
        return all
    }

    /// Brings an open menu up to date. The items stay, so the one under the pointer keeps its highlight.
    static func refresh(_ menu: NSMenu, with items: [NSMenuItem]) {
        guard menu.items.map(\.action) == items.map(\.action), menu.items.map(\.hasSubmenu) == items.map(\.hasSubmenu) else {
            // An item belongs to one menu at a time.
            items.forEach { $0.menu?.removeItem($0) }
            return menu.items = items
        }
        for (old, new) in zip(menu.items, items) {
            old.title = new.title
            // The menu of a submenu is an action of its own, set by AppKit.
            if let inner = old.submenu, let next = new.submenu { refresh(inner, with: next.items); continue }
            old.state = new.state
            old.tag = new.tag
            old.badge = new.badge
            old.toolTip = new.toolTip
            old.image = new.image
            if #available(macOS 14.4, *) { old.subtitle = new.subtitle }
            old.setAccessibilityLabel(new.accessibilityLabel())
        }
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
}
