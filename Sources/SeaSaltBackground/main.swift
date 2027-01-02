import AppKit
import UniformTypeIdentifiers

/// SeaSaltBackground --snapshot out.png 1512x982@2 0.5 [folder of fields] [--layer dust] [--theme day] [--colors neon] [--globe outlines] [--from north] [--forecast] [--events reply.json] [--satellites reply.json] [--spotlight NOAA-20] [--no-places] [--no-borders] [--no-panels] [--hide legend,chart] [--details] [--swap top,middle] [--text large] [--globe-size small] [--cities many] [--city 40.69,-111.88=Millcreek] [--home 40.69,-111.88=Millcreek] [--chart global] [--no-home-value] [--fly 1.0] [--daylight shown] [--now 2027-01-01T15:00:00Z] [--lighter]
/// With --layer together, the folder holds one folder for each layer: fields and dust.
@MainActor
func snapshot(_ all: [String], asIcon: Bool = false) throws {
    var arguments = all, show = Show.salt, unchecked = Unchecked(in: .standard)
    if let i = arguments.firstIndex(of: "-" + Unchecked.key) {
        guard i + 1 < arguments.count else { throw SetupError(description: "-\(Unchecked.key) needs YES or NO") }
        unchecked = (arguments[i + 1] as NSString).boolValue ? .on : .off
        arguments.removeSubrange(i...(i + 1))
    }
    if let i = arguments.firstIndex(of: "--layer") {
        guard i + 1 < arguments.count, let named = Show(rawValue: arguments[i + 1]), named != .turns, unchecked.offers(named) else { throw SetupError(description: "Layers: " + Show.allCases.filter { $0 != .turns && unchecked.offers($0) }.map(\.rawValue).joined(separator: ", ")) }
        show = named
        arguments.removeSubrange(i...(i + 1))
    }
    /// Reads "--name value" and takes it out of the arguments.
    func option<T: CaseIterable & RawRepresentable>(_ name: String, _ standard: T) throws -> T where T.RawValue == String {
        guard let i = arguments.firstIndex(of: name) else { return standard }
        guard i + 1 < arguments.count, let named = T(rawValue: arguments[i + 1]) else {
            throw SetupError(description: "\(name): " + T.allCases.map(\.rawValue).joined(separator: ", "))
        }
        arguments.removeSubrange(i...(i + 1))
        return named
    }
    let style = Style(theme: try option("--theme", .night), palette: try option("--colors", .byLayer), globe: try option("--globe", .lights), tilt: try option("--from", .south))
    if asIcon {
        guard arguments.count == 4, show.species.count == 1, let phase = place(arguments[1]), let longitude = Double(arguments[2]), longitude.isFinite
        else { throw SetupError(description: "Usage: --icon out.png PHASE LONGITUDE FIELDS [--layer NAME] [the look options of --snapshot]") }
        return try drawIcon(to: URL(filePath: arguments[0]), folder: layerFolder(URL(filePath: arguments[3])), species: show.species[0], phase: phase, longitude: longitude, style: style)
    }
    let daylight = try option("--daylight", Daylight.off)
    var clock: Date?
    if let i = arguments.firstIndex(of: "--now") {
        guard i + 1 < arguments.count, let time = try? Date(arguments[i + 1], strategy: .iso8601) else { throw SetupError(description: "--now needs a time such as 2027-01-01T15:00:00Z") }
        clock = time
        arguments.removeSubrange(i...(i + 1))
    }
    let now = clock ?? .now
    var events: [NaturalEvent]?
    if let i = arguments.firstIndex(of: "--events") {
        guard i + 1 < arguments.count else { throw SetupError(description: "--events needs a saved reply") }
        events = try EventFeed.decode(Data(contentsOf: URL(filePath: arguments[i + 1])))
        arguments.removeSubrange(i...(i + 1))
    }
    var satellites: [SatelliteTrack]?
    if let i = arguments.firstIndex(of: "--satellites") {
        guard i + 1 < arguments.count else { throw SetupError(description: "--satellites needs a saved reply") }
        satellites = try SatelliteFeed.decode(Data(contentsOf: URL(filePath: arguments[i + 1])))
        arguments.removeSubrange(i...(i + 1))
    }
    var spotlight: Satellite?
    if let i = arguments.firstIndex(of: "--spotlight") {
        guard i + 1 < arguments.count, let one = Satellite.all.first(where: { [$0.id, $0.name, $0.short].contains(arguments[i + 1]) })
        else { throw SetupError(description: "--spotlight: " + Satellite.all.map(\.short).joined(separator: ", ")) }
        spotlight = one
        arguments.removeSubrange(i...(i + 1))
    }
    let showsPlaces = !arguments.contains("--no-places")
    arguments.removeAll { $0 == "--no-places" }
    let showsBorders = !arguments.contains("--no-borders")
    arguments.removeAll { $0 == "--no-borders" }
    let showsPanels = !arguments.contains("--no-panels")
    arguments.removeAll { $0 == "--no-panels" }
    let isLighter = arguments.contains("--lighter")
    arguments.removeAll { $0 == "--lighter" }
    let showsHomeValue = !arguments.contains("--no-home-value")
    arguments.removeAll { $0 == "--no-home-value" }
    let showsDetails = arguments.contains("--details")
    arguments.removeAll { $0 == "--details" }
    /// Reads "--name a,b" and takes it out of the arguments.
    func list<T: RawRepresentable & Hashable>(_ name: String, _: T.Type) throws -> Set<T> where T.RawValue == String {
        guard let i = arguments.firstIndex(of: name) else { return [] }
        let words = i + 1 < arguments.count ? arguments[i + 1].split(separator: ",").map(String.init) : [], values = words.compactMap(T.init)
        guard !words.isEmpty, values.count == words.count else { throw SetupError(description: "\(name) needs names with commas between them") }
        arguments.removeSubrange(i...(i + 1))
        return Set(values)
    }
    let arrangement = Arrangement(hidden: try list("--hide", Panel.self), swapped: try list("--swap", Row.self),
                                  text: try list("--text", TextSize.self).first ?? .standard, globe: try list("--globe-size", GlobeSize.self).first ?? .full, chart: try list("--chart", ChartSubject.self).first ?? .home, showsDetails: showsDetails)
    let density = try list("--cities", CityDensity.self).first ?? .standard
    var own: [Place] = []
    for name in ["--city", "--home"] {
        guard let i = arguments.firstIndex(of: name) else { continue }
        guard i + 1 < arguments.count, let cut = arguments[i + 1].firstIndex(of: "="), let at = Place.coordinates(String(arguments[i + 1][..<cut]))
        else { throw SetupError(description: "\(name) needs LATITUDE,LONGITUDE=NAME") }
        own.append(Place(String(arguments[i + 1][arguments[i + 1].index(after: cut)...]), at.latitude, at.longitude, isHome: name == "--home"))
        arguments.removeSubrange(i...(i + 1))
    }
    var along: Double?
    if let i = arguments.firstIndex(of: "--fly") {
        guard i + 1 < arguments.count, let value = Double(arguments[i + 1]), (0...1).contains(value), !own.isEmpty else { throw SetupError(description: "--fly needs how far along the flight is, from 0 to 1, and a --home or --city to fly to") }
        along = value
        arguments.removeSubrange(i...(i + 1))
    }
    let forecast = arguments.contains("--forecast")
    arguments.removeAll { $0 == "--forecast" }
    guard (3...4).contains(arguments.count), let m = arguments[1].wholeMatch(of: /(\d+)x(\d+)@(\d)/), let phase = place(arguments[2]),
          let width = Double(m.1), let height = Double(m.2), let pixels = Double(m.3), [width, height].allSatisfy({ $0 >= 200 && pixels > 0 && $0 * pixels <= 16_384 })   // room for a globe, and no more than Metal draws
    else { throw SetupError(description: "Usage: --snapshot out.png WIDTHxHEIGHT@SCALE PHASE [FIELDS] [--layer NAME] [--theme NAME] [--colors NAME] [--globe NAME] [--from NAME] [--forecast] [--events FILE] [--satellites FILE] [--spotlight NAME] [--no-places] [--no-borders] [--no-panels] [--hide legend,chart] [--details] [--swap top,middle] [--text large] [--globe-size small] [--cities many] [--city 40.69,-111.88=Millcreek] [--home 40.69,-111.88=Millcreek] [--chart global] [--no-home-value] [--fly 1.0] [--daylight shown|now] [--now 2027-01-01T15:00:00Z] [--lighter]") }
    let size = CGSize(width: width, height: height), scale = CGFloat(pixels)
    let given = arguments.count == 4 ? try layerFolder(URL(filePath: arguments[3])) : nil
    let stores = try show.species.map { species in
        try FieldStore(species: species, folder: given.map { show == .together ? try layerFolder($0.appending(path: species.folderName)) : $0 } ?? FieldStore.defaultFolder(species), isReadOnly: true)
    }
    let engine = Engine(stores: stores, show: show, includesForecast: forecast)
    if forecast, engine.window?.run == nil { throw SetupError(description: "No forecast run in that folder meets the analysis") }
    engine.seek(phase)
    engine.daylight = daylight
    if let clock { engine.now = { clock } }
    if let along {
        var flight = Flight(to: own.first(where: \.isHome) ?? own[0])
        flight.seek(along)
        engine.flight = flight
    }
    let moment = engine.advance(to: 0)
    // Room for a menu bar and a Dock, as on a real desktop.
    let layout = Layout(size: size, free: CGRect(x: 0, y: 70, width: size.width, height: size.height - 70 - 34), arrangement: arrangement)
    let labels = LabelsLayer(pixelsPerPoint: scale * layout.zoom, look: style)
    layout.cover(labels, size: size)
    labels.place(layout)
    labels.update(moment, status: nil)
    let home = own.first(where: \.isHome)
    let panels = PanelsLayer(pixelsPerPoint: scale * layout.zoom, look: style, home: home)
    layout.cover(panels, size: size)
    panels.place(layout)
    let statistics = moment.layers.map { engine[$0].statistics }
    if let window = engine.window { statistics.forEach { $0.computeNow(window) } }
    let homes = moment.layers.map { engine[$0].home }
    if let home, let window = engine.window { homes.forEach { $0.computeNow(window, at: GridCell(home)) } }
    panels.update(moment, stats: statistics, homes: homes)
    let overlay = CALayer()
    overlay.frame = CGRect(origin: .zero, size: size)
    let cities = PlacesLayer(pixelsPerPoint: scale * layout.zoom, look: style, own: own, cities: density)
    layout.cover(cities, size: size)
    cities.place(layout)
    overlay.addSublayer(cities)
    // Before the events, which make room for it.
    cities.isHidden = !showsPlaces
    cities.note = showsHomeValue ? home.flatMap { engine.homeNote(moment, at: $0) } : nil
    let marks = SatellitesLayer(pixelsPerPoint: scale * layout.zoom, look: style), words = SatelliteWords(pixelsPerPoint: scale * layout.zoom, look: style, layout: layout)
    for layer in [marks, marks.trails, words] { layout.cover(layer, size: size) }
    marks.setTracks(satellites)
    marks.chosen = spotlight?.id
    marks.place(layout)
    let knows = marks.knows(now)
    func describe() { words.update(moment, at: now, knows: knows, isMissing: satellites != nil && !knows, showsPanels: showsPanels, hasEvents: events != nil, describing: marks.described) { marks.card(at: now) } }
    describe()
    let arranged = layout.making(room: words.isCard)
    labels.place(arranged)
    panels.place(arranged)
    marks.place(arranged)
    panels.makesRoom = words.isCard
    overlay.insertSublayer(marks.trails, at: 0)
    let reports = events.map { events in
        let names = EventsLayer(pixelsPerPoint: scale * layout.zoom, look: style)
        names.events = events
        layout.cover(names, size: size)
        names.place(arranged)
        names.showsPanels = showsPanels
        overlay.addSublayer(names)
        return names
    }
    (labels.isHidden, panels.isHidden) = (!showsPanels, !showsPanels)
    let word = ForecastWord(pixelsPerPoint: scale * layout.zoom, look: style, layout: layout)
    layout.cover(word, size: size)
    word.update(moment, showsPanels: showsPanels)
    let credit = CreditLine(pixelsPerPoint: scale * layout.zoom, look: style, layout: layout)
    layout.cover(credit, size: size)
    credit.update(moment, showsPanels: showsPanels)
    let present = NowLine(pixelsPerPoint: scale * layout.zoom, look: style, layout: layout)
    layout.cover(present, size: size)
    present.update(moment, showsPanels: showsPanels)
    // The credit of the events has its words from here on.
    if satellites != nil { reports?.update(moment, at: nil, kept: cities.kept(for: moment.view)) }
    marks.arrange(moment, now: now, at: nil, showsWords: showsPanels, words: words.taken + [labels, panels, word, credit, present, reports].compactMap { $0 as CALayer? }.flatMap(\.lineFrames), events: reports, places: cities)
    if let spotlight, !marks.shown.contains(where: { $0.id == spotlight.id }) { throw SetupError(description: "\(spotlight.short) is not in view") }
    // Without a choice the card is about the first in view, known only now.
    describe()
    overlay.addSublayer(marks)
    overlay.addSublayer(labels)
    overlay.addSublayer(panels)
    overlay.addSublayer(word)
    overlay.addSublayer(credit)
    overlay.addSublayer(present)
    overlay.addSublayer(words)
    let painter = try Painter(earth: App.earth, borders: App.borders, widestGlobe: min(size.width, size.height) * scale, format: .bgra8Unorm, style: style, isLighter: isLighter)
    painter.style = style
    painter.showsBorders = showsBorders
    guard let image = painter.snapshot(moment, store: engine.store, second: moment.second.map { engine[$0].store }, layout: layout, size: size, scale: scale, detail: Lighter.detail(isOn: isLighter, size: size, scale: scale), labels: overlay),
          let out = CGImageDestinationCreateWithURL(URL(filePath: arguments[0]) as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw SetupError(description: "The snapshot was not drawn") }
    CGImageDestinationAddImage(out, image, nil)
    guard CGImageDestinationFinalize(out) else { throw SetupError(description: "The snapshot was not saved") }
}

/// A place in the loop, from 0 to 1.
private func place(_ text: String) -> Double? { Double(text).flatMap { (0...1).contains($0) ? $0 : nil } }

/// The fields of a forecast run look like any others, so its folder is never read as a layer's. --forecast finds the run from the layer's folder.
private func layerFolder(_ folder: URL) throws -> URL {
    guard ForecastRun(name: folder.resolvingSymlinksInPath().lastPathComponent) == nil else { throw SetupError(description: "\(folder.lastPathComponent) holds a forecast run. Give the layer's own folder, and for the forecast --snapshot with --forecast") }
    return folder
}

/// Asks a copy to quit, as its menu does, and waits up to 10 seconds.
@MainActor
func quit(_ copy: NSRunningApplication) throws {
    copy.terminate()
    let end = Date(timeIntervalSinceNow: 10)
    while kill(copy.processIdentifier, 0) == 0 {
        guard Date.now < end else { throw SetupError(description: "The app is still open. Quit it from its menu, then try again") }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
    }
}

/// SeaSaltBackground --quit APP
/// Asks the copy running from that place to quit, as its menu does, and waits up to 10 seconds. Leaves every other copy and app alone.
/// Without a copy running there it says so. Used by install.sh.
@MainActor
func quitCopy(at app: URL) throws {
    guard let copy = (App.others() + FormerName.copies()).first(where: { $0.bundleURL?.resolvingSymlinksInPath().path == app.resolvingSymlinksInPath().path }) else {
        return print("not running")
    }
    try quit(copy)
    print("quit")
}

MainActor.assumeIsolated {
    let arguments = CommandLine.arguments.dropFirst()
    let jobs: [String: ([String]) throws -> Void] = [
        "--snapshot": { try snapshot($0) }, "--icon": { try snapshot($0, asIcon: true) },
        "--quit": { try quitCopy(at: URL(filePath: $0.first ?? "")) },
    ]
    if let job = arguments.first.flatMap({ jobs[$0] }) {
        do { try job(Array(arguments.dropFirst())) } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(1)
        }
        exit(0)
    }
    // A mistyped job must not start the app, which would make its folders and run beside the copy on the desktop.
    if let unknown = arguments.first, unknown.hasPrefix("--") {
        FileHandle.standardError.write(Data("\(unknown) is not one of \(jobs.keys.sorted().joined(separator: ", "))\n".utf8))
        exit(1)
    }
    if !App.others().isEmpty { exit(0) }
    // Its globe would lie over or under this one, and its settings are all saved only once it has ended.
    do { try FormerName.copies().forEach(quit) } catch {
        FileHandle.standardError.write(Data("\(error)\n".utf8))
        if let words = FormerName.stillOpen() {
            NSApplication.shared.setActivationPolicy(.accessory)
            let alert = NSAlert()
            (alert.messageText, alert.informativeText) = (words.title, words.text)
            NSApp.activate()
            alert.runModal()
        }
        exit(1)
    }
    if Bundle.main.bundleIdentifier == FormerName.now { FormerName.takeOverSettings(in: .standard) }
    let app = NSApplication.shared
    let delegate = App()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
