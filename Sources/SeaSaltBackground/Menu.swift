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
    init(_ tracks: [Track], isLoading: Bool) {
        let missing = tracks.map { track in track.window.map { track.store.missing(in: $0).count } ?? FieldWindow.count }
        let all = FieldWindow.count * tracks.count, have = all - missing.reduce(0, +)
        let toGo = zip(tracks, missing).map { $0.species.downloadBytes / FieldWindow.count * $1 }.reduce(0, +)
        if missing.allSatisfy({ $0 <= Track.holesAllowed }), let newest = tracks.compactMap(\.window?.newest).min(by: { $0.date < $1.date }) {
            self = .ready(newest: newest, bytes: tracks.map(\.store.bytesOnDisk).reduce(0, +))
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
        FieldWindow.count * variable.split(separator: ",").count * (FieldStore.fileSize * 2 + (Int(SALT_COLUMNS) + Int(SALT_ROWS)) * 8)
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
        ("Fast, 24 seconds a turn", 24), ("Normal, 4 minutes a turn", 240), ("Slow, 20 minutes a turn", 1200),
    ]

    let engine: Engine
    /// Being downloaded now.
    var loading: Species?
    /// How current the chosen layers are.
    var freshness: [Freshness] = []
    var style = Style(), theme = ThemeChoice.night
    var showsLabels = true, showsPanels = true, showsEvents = false, hasEvents = true, opensAtLogin = false

    func state(of show: Show) -> LayerState {
        LayerState(show.species.map { engine[$0] }, isLoading: show == engine.show || loading.map { show.species == [$0] } ?? false)
    }

    /// The next choice whose data is already here, so that a key press never starts a large download.
    var next: Show? {
        let all = Show.allCases, i = all.firstIndex(of: engine.show)!
        return (1..<all.count).map { all[(i + $0) % all.count] }.first { show in
            show != .turns && show.species.allSatisfy { engine[$0].isReady }
        }
    }

    /// Layers with data on disk that nothing on screen uses.
    var removable: [(species: Species, bytes: Int)] {
        Species.allCases.filter { !engine.show.species.contains($0) && !engine.layers.contains($0) && $0 != loading }
            .map { ($0, engine[$0].store.bytesOnDisk) }.filter { $0.1 > 0 }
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
            item.setAccessibilityLabel("\(title). \(words)")
            return item
        }
        func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let parent = item(title)
            parent.submenu = NSMenu(title: title)
            parent.submenu!.items = items
            return parent
        }
        func choices<T: CaseIterable & Equatable>(_ title: String, _ now: T, _ action: Selector, name: (T) -> String) -> NSMenuItem {
            submenu(title, T.allCases.enumerated().map { item(name($1), action, on: $1 == now, tag: $0) })
        }
        let headings = NSMenuItem.sectionHeader(title:)

        // What is on screen, and how its download is going.
        let names = engine.layers.map(\.name).enumerated().map { $0 == 0 ? $1 : $1.lowercased() }.joined(separator: " and ")
        func plain(_ label: String) -> String { label.replacingOccurrences(of: "  ", with: " ") }
        var all = [item((engine.paused ? "Paused: " : "On screen: ") + names,
                        under: engine.window.map { plain("\($0.oldest.label) to \($0.newest.label)") } ?? "No data yet")]
        all += engine.statuses.map { item($0) }
        if let words = Freshness.summary(freshness) { all.append(item(engine.statuses.isEmpty ? words.title : "Data", under: words.times)) }
        if engine.includesForecast, let window = engine.window {
            let words = if !engine.layers.allSatisfy(\.hasForecast) { "none for \(engine.species.name.lowercased())" }
                else if let run = window.run { plain("to \(window.last.label), run started \(run.label)") }
                else if engine.nextRun != nil { "starts when the loop restarts" }
                else { (engine.forecastStatus ?? "No forecast to show yet") }
            all.append(item("Forecast: " + words))
        }

        all += [headings("Layers")]
        for (i, show) in Show.allCases.enumerated() {
            all.append(item(show.name, #selector(App.setShow), key: i < 9 ? "\(i + 1)" : "", on: engine.show == show, tag: i, under: state(of: show).words))
        }
        let next = next
        all += [item(next.map { "Next Layer: \($0.name)" } ?? "Next Layer", next == nil ? nil : #selector(App.setShow), key: "n",
                     tag: next.flatMap(Show.allCases.firstIndex) ?? 0),
                item("Include Forecast", #selector(App.toggleForecast), key: "f", on: engine.includesForecast),
                item("Check for New Data Now", #selector(App.checkForData), key: "u")]

        let colors = choices("Colors", style.palette, #selector(App.setColors), name: \.name)
        for (item, palette) in zip(colors.submenu!.items, Palette.allCases) { item.image = Self.swatch(Style(theme: style.theme, palette: palette), engine.species) }
        all += [headings("Look"),
                choices("Theme", theme, #selector(App.setTheme), name: \.name),
                colors,
                choices("Globe", style.globe, #selector(App.setGlobe)) { $0.name(in: style.theme) },
                choices("View", style.tilt, #selector(App.setTilt), name: \.name),
                item("Show Labels", #selector(App.toggleLabels), key: "l", on: showsLabels),
                item("Show Data Panels", #selector(App.togglePanels), key: "d", on: showsPanels),
                item("Show Events" + (showsEvents && !hasEvents ? " (none to show for \(names.lowercased()))" : ""), #selector(App.toggleEvents), key: "v", on: showsEvents)]

        all += [headings("Motion"),
                item(engine.paused ? "Resume" : "Pause", #selector(App.togglePause), key: "p"),
                item("Back to the First Day", #selector(App.jumpToStart), key: "b"),
                item("Go to the Newest Day", #selector(App.jumpToNewestDay), key: "e"),
                submenu("Speed", Self.speeds.enumerated().map { item($1.name, #selector(App.setSpeed), on: engine.secondsPerTurn == $1.seconds, tag: $0) }),
                item("Turn the Globe", #selector(App.toggleTurning), key: "t", on: engine.turnsGlobe)]

        let removals = removable.map { item("\($0.species.name), \(LayerState.size($0.bytes))…", #selector(App.removeData), tag: Species.allCases.firstIndex(of: $0.species)!) }
        all += [headings("Settings"),
                removals.isEmpty ? item("Remove Downloaded Data") : submenu("Remove Downloaded Data", removals),
                item("Open at Login", #selector(App.toggleLogin), on: opensAtLogin),
                item("About the Data", #selector(App.about), key: "i"),
                item("Quit Goddard GEOS Backgrounds", #selector(App.quit), key: "q")]
        return all
    }

    /// Brings an open menu up to date. The items stay, so the one under the pointer keeps its highlight.
    static func refresh(_ menu: NSMenu, with items: [NSMenuItem]) {
        guard menu.items.map(\.action) == items.map(\.action) else { return menu.items = items }
        for (old, new) in zip(menu.items, items) {
            old.title = new.title
            old.state = new.state
            old.tag = new.tag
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
