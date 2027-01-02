import AppKit
import SaltCore
import Testing
@testable import SeaSaltBackground

private let newest = ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-31T13:30:00Z")!)!

/// Layers in a folder of their own, with this many of the 240 fields each. The files are empty but have the right size.
@MainActor func withLayers(_ counts: [Species: Int], _ body: ([FieldStore]) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(try Species.allCases.map { species in
        let place = folder.appending(path: species.folderName), end = ModelStep(index: newest.index, offset: species.timeOffset)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        for step in FieldWindow(newest: end).steps.suffix(counts[species] ?? 0) { try blank(at: place.appending(path: step.fileName)) }
        return try FieldStore(species: species, folder: place)
    })
}

private func blank(at file: URL) throws {
    FileManager.default.createFile(atPath: file.path, contents: nil)
    let handle = try FileHandle(forWritingTo: file)
    try handle.truncate(atOffset: UInt64(FieldStore.fileSize))
    try handle.close()
}

@MainActor private func every(_ items: [NSMenuItem]) -> [NSMenuItem] { items.flatMap { [$0] + every($0.submenu?.items ?? []) } }
@MainActor private func row(_ show: Show, in contents: MenuContents) -> NSMenuItem? {
    contents.items().first { $0.action == #selector(App.setShow) && $0.tag == Show.allCases.firstIndex(of: show) }
}
@MainActor private func words(_ show: Show, in contents: MenuContents) -> String? {
    row(show, in: contents)?.toolTip
}

/// The sizes come from what NASA sends: 4 bytes a cell for each variable, 240 times.
@Test func sizesFollowFromTheData() {
    #expect(Species.salt.downloadBytes == 240 * (721 * 1152 * 4 + (721 + 1152) * 8))
    #expect(Species.allCases.map { LayerState.size($0.downloadBytes) } == ["800 MB", "800 MB", "800 MB", "2.4 GB", "1.6 GB", "800 MB", "800 MB", "1.1 GB", "800 MB", "800 MB", "800 MB"])
    #expect(LayerState.size(FieldStore.fileSize * FieldWindow.count) == "400 MB" && LayerState.size(3_300_000) == "5 MB" && LayerState.size(10) == "1 MB")
}

@MainActor @Test func theMenuSaysWhatIsDownloaded() throws {
    try withLayers([.salt: 240, .dust: 60, .rain: 45]) { stores in
        let engine = Engine(stores: stores, choice: Choice(.rain, in: .everything))
        var contents = MenuContents(engine: engine, loading: .rain)
        #expect(contents.state(of: .salt) == .ready(newest: newest, bytes: 240 * FieldStore.fileSize))
        #expect(words(.salt, in: contents) == "Downloaded up to 31 Dec, 400 MB on disk")
        #expect(words(.dust, in: contents) == "Partly downloaded, 60 of 240 fields, about 600 MB to go")
        #expect(words(.rain, in: contents) == "Loading, 45 of 240 fields, about 650 MB to go")
        #expect(words(.carbon, in: contents) == "Not downloaded yet, about 2.4 GB")
        #expect(words(.together, in: contents) == "Partly downloaded, 300 of 480 fields, about 600 MB to go")
        #expect(words(.turns, in: contents)?.hasPrefix("Partly downloaded, 345 of 2640 fields, about 10.") == true)
        #expect(contents.items().contains { $0.title == "Loading" && $0.accessibilityLabel() == "Loading. Rain and snow 45 of 240 fields" })
        // At the end of each line, in a few characters.
        #expect([Show.salt, .dust, .rain, .carbon, .together].map { row($0, in: contents)?.badge?.stringValue } == [nil, "25%", "18%", "2.4 GB", "62%"])
        // Chosen but stopped, it gives the reason. Another layer being loaded says so.
        engine[.rain].problem = "No internet connection. Trying again soon"
        contents.loading = .dust
        #expect(words(.rain, in: contents) == "No internet connection. Trying again soon")
        #expect(words(.dust, in: contents)?.hasPrefix("Loading, 60") == true)
    }
}

/// VoiceOver reads the state with the name.
@MainActor @Test func eachLayerIsSpokenWithItsState() throws {
    try withLayers([.salt: 240]) { stores in
        let row = MenuContents(engine: Engine(stores: stores)).items().first { $0.title == "Dust" }
        #expect(row?.accessibilityLabel() == "Dust. Not downloaded yet, about 800 MB")
    }
}

@MainActor @Test func theMenuStartsWithWhatIsOnScreen() throws {
    try withLayers([.salt: 240, .dust: 240]) { stores in
        let engine = Engine(stores: stores, show: .together), contents = MenuContents(engine: engine)
        #expect(contents.items().first?.title == "Sea salt and dust" && contents.items().first?.action == nil)
        engine.paused = true
        #expect(contents.items().first?.title == "Paused" && contents.items().first?.accessibilityLabel()?.hasPrefix("Paused. Sea salt and dust") == true)
        #expect(contents.items()[2].title == "Subject: Aerosols" && contents.items()[2].hasSubmenu)
    }
}

@MainActor @Test func keysAreNeverUsedTwice() throws {
    try withLayers([.salt: 240, .dust: 240]) { stores in
        for (subject, show) in Subject.allCases.flatMap({ one in one.shows.map { (one, $0) } }) {
            let items = every(MenuContents(engine: Engine(stores: stores, choice: Choice(show, in: subject))).items())
            let keys = items.filter { !$0.keyEquivalent.isEmpty }
            #expect(Set(keys.map { "\($0.keyEquivalentModifierMask.rawValue) \($0.keyEquivalent)" }).count == keys.count)
            #expect(keys.allSatisfy { $0.keyEquivalentModifierMask == .command && $0.keyEquivalent == $0.keyEquivalent.lowercased() })
            let layers = items.filter { $0.action == #selector(App.setShow) && $0.keyEquivalent != "n" }
            #expect(layers.map(\.keyEquivalent) == subject.shows.map(\.key) && layers.map { Show.allCases[$0.tag] } == subject.shows)
        }
    }
}

/// Next Layer must not start a large download, so it passes layers that are not here.
@MainActor @Test func nextLayerIsOneAlreadyHere() throws {
    try withLayers([.salt: 240, .vapor: 240, .carbon: 10, .rain: 237]) { stores in
        let engine = Engine(stores: stores, choice: Choice(.salt, in: .everything)), contents = MenuContents(engine: engine)
        var seen: [Show] = []
        for _ in 0..<4 {
            let item = try #require(every(contents.items()).first { $0.keyEquivalent == "n" })
            seen.append(Show.allCases[item.tag])
            engine.show = seen.last!
        }
        #expect(seen == [.vapor, .rain, .salt, .vapor])
        // It stays in the subject.
        engine.choice = Choice(.vapor, in: .weather)
        #expect(contents.next == .rain)
        engine.choice = Choice(.salt)
        #expect(contents.next == nil)
    }
    try withLayers([.salt: 240]) { stores in
        let item = every(MenuContents(engine: Engine(stores: stores)).items()).first { $0.keyEquivalent == "n" }
        #expect(item?.title == "Next Layer" && item?.action == nil)
    }
}

@MainActor @Test func aLayerNotInUseCanBeRemoved() throws {
    try withLayers([.salt: 240, .dust: 240, .rain: 20]) { stores in
        let run = try #require(ForecastRun(name: "20261231_00")), dust = stores.first { $0.species == .dust }!, salt = stores.first { $0.species == .salt }!
        try #require(dust.forecast(run)).save(Data(count: FieldStore.fileSize), for: run.first)
        let engine = Engine(stores: stores)
        var contents = MenuContents(engine: engine)
        #expect(contents.removable.map(\.species) == [.dust, .rain] && contents.removable[0].bytes == 241 * FieldStore.fileSize)
        let offered = every(contents.items()).filter { $0.action == #selector(App.removeData) }
        #expect(offered.map(\.title) == ["Dust, 400 MB…", "Rain and snow, 35 MB…"] && offered.map(\.tag) == [1, 6])
        let question = MenuContents.removalQuestion(.dust, bytes: contents.removable[0].bytes)
        #expect(question.title.contains("dust") && question.text.contains("frees 400 MB") && question.text.contains("about 800 MB"))
        contents.loading = .rain
        #expect(contents.removable.map(\.species) == [.dust, .rain], "also while it loads behind the one on screen")

        try engine.remove(.dust)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dust.folder.path).isEmpty)
        #expect(contents.state(of: .dust) == .absent(toGo: Species.dust.downloadBytes / 240 * 240) && !engine[.dust].isReady && engine[.dust].window == nil)
        // It can be loaded again.
        try engine[.dust].store.save(Data(count: FieldStore.fileSize), for: newest)
        #expect(engine[.dust].store.available == [newest])

        // What is in use stays, whoever asks.
        try engine.remove(.salt)
        #expect(salt.bytesOnDisk == 240 * FieldStore.fileSize && engine[.salt].isReady)
        engine.show = .rain
        try engine.remove(.salt)
        #expect(salt.bytesOnDisk == 240 * FieldStore.fileSize, "still on screen until it has faded")
        try engine.remove(.rain)
        #expect(engine[.rain].store.available.count == 20, "chosen, though not on screen yet")
    }
    try withLayers([.salt: 240]) { stores in
        let item = every(MenuContents(engine: Engine(stores: stores)).items()).first { $0.title == "Nothing to remove" }
        #expect(item != nil && item?.submenu == nil && item?.action == nil)
    }
}

/// Each folder is added up once for a menu, however many lines give its size.
@MainActor @Test func aFolderIsAddedUpOnceForAMenu() throws {
    try withLayers([.salt: 240, .dust: 240]) { stores in
        let engine = Engine(stores: stores), contents = MenuContents(engine: engine), dust = stores.first { $0.species == .dust }!, size = 240 * FieldStore.fileSize
        #expect(contents.state(of: .dust) == .ready(newest: newest, bytes: size))
        try Data(count: 1_000).write(to: dust.folder.appending(path: "more"))
        #expect(contents.state(of: .dust) == .ready(newest: newest, bytes: size) && contents.removable.first?.bytes == size)
        // The next menu looks again.
        #expect(MenuContents(engine: engine).removable.first?.bytes == size + 1_000)
    }
}

/// While it is open the menu keeps its items, so the highlight does not jump, and only the words change.
@MainActor @Test func anOpenMenuFollowsTheDownload() throws {
    try withLayers([.salt: 240, .rain: 45]) { stores in
        let engine = Engine(stores: stores, show: .rain), contents = MenuContents(engine: engine, loading: .rain), menu = NSMenu()
        menu.items = contents.items()
        let before = menu.items
        for step in engine.window!.steps.prefix(5) { try engine.store.save(Data(count: FieldStore.fileSize), for: step) }
        let inner = every(before)
        MenuContents.refresh(menu, with: contents.items())
        #expect(every(menu.items) == inner, "submenus keep their items too")
        #expect(menu.items == before && menu.items.contains { $0.accessibilityLabel() == "Loading. Rain and snow 50 of 240 fields" })
        #expect(menu.items.contains { $0.accessibilityLabel()?.contains("Loading, 50 of 240") ?? false })
        for step in engine.window!.steps where !engine.store.available.contains(step) { try blank(at: engine.store.folder.appending(path: step.fileName)) }
        let whole = MenuContents(engine: Engine(stores: [stores[0]] + [try FieldStore(species: .rain, folder: engine.store.folder)] + stores[1...5] + stores[7...], show: .rain))
        MenuContents.refresh(menu, with: whole.items())
        #expect(!menu.items.contains { $0.title.hasPrefix("Loading") })
    }
}

@MainActor @Test func theLoopJumpsWithoutTurningTheGlobe() throws {
    try withLayers([.salt: 240]) { stores in
        for paused in [false, true] {
            let engine = Engine(stores: stores)
            engine.seek(0.4)
            engine.paused = paused
            var before = engine.advance(to: 0)
            for (jump, first) in [(engine.jumpToNewestDay, newest.advanced(by: -8)), (engine.jumpToStart, engine.window!.oldest.advanced(by: 2))] {
                jump()
                var now = engine.advance(to: 1.0 / 60)
                #expect(abs((now.longitude - before.longitude).remainder(dividingBy: 360)) < 0.2)
                #expect(now.pair?.a == first && (now.saltOpacity > 0.99) == paused)
                for i in 2...240 { now = engine.advance(to: Double(i) / 60) }
                #expect(now.saltOpacity > 0.9)
                before = now
                engine.seek(engine.phase)
                _ = engine.advance(to: 0)
            }
        }
    }
}

/// Reduce Motion holds the globe still, through the end of the loop too, while the dates go on.
@MainActor @Test func aStillGlobeKeepsItsData() throws {
    #expect(App.turnsGlobe(chosen: nil, reduceMotion: false) && !App.turnsGlobe(chosen: nil, reduceMotion: true))
    #expect(App.turnsGlobe(chosen: true, reduceMotion: true) && !App.turnsGlobe(chosen: false, reduceMotion: false))
    try withLayers([.salt: 240]) { stores in
        let engine = Engine(stores: stores)
        engine.turnsGlobe = false
        engine.secondsPerDay = 2
        engine.seek(0.9)
        let start = engine.advance(to: 0).longitude
        var dates = Set<String>()
        for i in 1...600 {
            let moment = engine.advance(to: Double(i) / 60)
            #expect(abs((moment.longitude - start).remainder(dividingBy: 360)) < 0.001)
            if let label = moment.label { dates.insert(label) }
        }
        #expect(dates.count > 40 && engine.phase < 0.5)
        // Turning again goes on from where it was.
        engine.turnsGlobe = true
        #expect(abs((engine.advance(to: 10 + 1.0 / 60).longitude - start).remainder(dividingBy: 360)) < 1)
    }
}

@MainActor @Test func theAboutWindowHasEveryFactAndLink() {
    let text = About.text.string
    for species in Species.allCases {
        #expect(text.contains(species.collection) && text.contains(String(format: "%g", species.top)))
        for variable in species.variable.split(separator: ",") where species.isModel { #expect(text.contains(variable.uppercased())) }
    }
    for fact in ["It is not made, sponsored or endorsed by NASA or its Goddard Space Flight Center.", "not measurements", "experimental and produced for research purposes only", "not NASA's wind", "Joshua Stevens", "Miguel Román",
                 "provided by the Global Modeling and Assimilation Office (GMAO) at NASA Goddard Space Flight Center through the online data portal in the NASA Center for Climate Simulation",
                 "clear below 15 kg/m²", "4D-EnVar", "GOCART-2G", "radiosondes", "satellite radiances", "12.5 km", "0.3125° by 0.25°", "1152 by 721", "240 fields", "550 nm", "no unit", "Dataset Details", "clear below 0.03 mm/h", "clear below 0.1 mm/h", "not model output", "60° north", "2.4 GB for carbon",
                 "Black Marble", "Natural Earth", "EONET", "at least 53 mm/h", "no NASA page says", "Mesoscale Atmospheric Processes Laboratory", "Global Imagery Browse Services (GIBS)", "10.5067/GPM/IMERG/3B-HH-E/07", "GDACS", "JTWC", "IRWIN", "Apple's map service", "metal-cpp"] { #expect(text.contains(fact), "\(fact)") }
    #expect(!text.contains("**") && !text.contains("]("))
    var links: [URL] = []
    About.text.enumerateAttribute(.link, in: NSRange(location: 0, length: About.text.length)) { value, _, _ in (value as? URL).map { links.append($0) } }
    // The tables of satellites link to a source for every row, and the center to its own pages.
    let facts = Set(Satellite.table.flatMap { [$0.source, $0.launchSource].compactMap { $0 } })
    #expect(facts.isSubset(of: links))
    links.removeAll { facts.contains($0) }
    #expect(links.count == 15 && links.allSatisfy { link in link.scheme == "https" && ["nasa.gov", "www.naturalearthdata.com", "nasa-gibs.github.io", "www.gdacs.org", "www.metoc.navy.mil", "www.wildfire.gov", "developer.apple.com"].contains { link.host()!.hasSuffix($0) } })
    let words = (About.makeWindow().contentView as? NSScrollView)?.documentView as? NSTextView
    #expect(words?.isSelectable == true && words?.isEditable == false)
}

@MainActor @Test func theAboutWindowStatesTheVersionOfTheBundle() throws {
    let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../..").standardized
    func read(_ path: String) throws -> String { try String(contentsOf: root.appending(path: path), encoding: .utf8) }
    let info = try #require(NSDictionary(contentsOf: root.appending(path: "Resources/Info.plist")) as? [String: Any])
    #expect(About.release(info) == "GEOS Visualization Background, version 0.1.0.")
    #expect(About.release(nil).isEmpty && About.release(["CFBundleName": "A"]).isEmpty)
    // The Linux program, its package and its Omarchy plugin state the same one.
    #expect(try read("linux/CMakeLists.txt").contains("VERSION 0.1.0 "))
    #expect(try read("linux/packaging/PKGBUILD").contains("\npkgver=0.1.0\n"))
    #expect(try read("linux/omarchy/manifest.json").contains("\"version\": \"0.1.0\""))
}

/// Draws the About window to the folder in ABOUT_PICTURES, light and dark, without showing them.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["ABOUT_PICTURES"] != nil)) func picturesOfTheAboutWindow() throws {
    let folder = URL(filePath: ProcessInfo.processInfo.environment["ABOUT_PICTURES"]!)
    for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        let window = About.makeWindow()
        window.appearance = NSAppearance(named: appearance)
        for (part, height) in [("window", 720.0), ("whole", 9000)] {
            window.setContentSize(NSSize(width: 680, height: height))
            let view = window.contentView!.superview!
            view.layoutSubtreeIfNeeded()
            let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: picture)
            try picture.representation(using: .png, properties: [:])!.write(to: folder.appending(path: "about-\(name)-\(part).png"))
        }
    }
}

/// The menu says when NASA was last asked and will be asked again, for the least current layer shown.
@MainActor @Test func theMenuSaysHowCurrentTheDataIs() throws {
    let noon = Date(timeIntervalSince1970: 1_798_718_400), utc = TimeZone(identifier: "UTC")!
    let step = ModelStep(index: Int(noon.timeIntervalSince1970) / ModelStep.seconds), old = step.advanced(by: -2)
    let current = Freshness(newest: step, here: 240, checked: noon, next: noon + 3600, state: "Up to date")
    let late = Freshness(newest: old, here: 240, checked: noon + 60, next: noon + 900, state: "NASA's next fields are late")
    let words = try #require(Freshness.summary([current, late], in: utc))
    #expect(words.title == "Data: NASA's next fields are late")
    #expect(words.times.contains("12:00") && words.times.contains("12:15"))
    var unasked = current
    unasked.checked = nil
    #expect(Freshness.summary([unasked], in: utc)?.times.hasPrefix("Next check at ") == true)
    var loading = current
    loading.here = 40
    #expect(Freshness.summary([loading]) == nil && Freshness.summary([]) == nil)
    try withLayers([.salt: 240]) { stores in
        let items = MenuContents(engine: Engine(stores: stores), freshness: [current]).items()
        #expect(every(items).contains { $0.title == "Data: Up to date" })
        #expect(every(items).contains { $0.action == #selector(App.checkForData) })
        // An old forecast that could not be replaced is explained there too, also while the layer has a gap. With the forecast off there is nothing to explain.
        let failed = "The forecast did not load. Trying again soon"
        for isOn in [true, false] {
            let engine = Engine(stores: stores, includesForecast: isOn)
            engine.forecastStatus = failed
            let told = every(MenuContents(engine: engine, freshness: [current]).items()).first { $0.title == "Data: Up to date" }?.accessibilityLabel()
            #expect(told?.hasPrefix("Data: Up to date. Checked at ") == true && told?.hasSuffix(failed) == isOn)
            #expect(every(MenuContents(engine: engine, freshness: [loading]).items()).contains { $0.title == failed } == isOn)
        }
    }
}

/// The lines of the menu before there were subjects, counted at commit 2f7ea16. All Layers never has more, and the others have fewer.
@MainActor @Test func subjectsAddNoLines() throws {
    let all = Dictionary(uniqueKeysWithValues: Species.allCases.map { ($0, 240) })
    let states: [(here: [Species: Int], show: Show, before: Int)] = [(all, .salt, 22), (all, .rain, 22), (all, .turns, 22), ([.salt: 240, .rain: 45], .rain, 23), ([:], .dust, 23), ([:], .together, 24), ([:], .turns, 29)]
    for (here, show, before) in states { try withLayers(here) { stores in
        // A layer added since has its own line, and another while it loads in its turn.
        let most = before + Show.allCases.count - 9 + (show == .turns && here.isEmpty ? Species.allCases.count - 7 : 0)
        for subject in Subject.allCases where subject.shows.contains(show) {
            let count = MenuContents(engine: Engine(stores: stores, choice: Choice(show, in: subject))).items().count
            #expect(subject == .everything ? count <= most : count < most, "\(subject), \(show): \(count), before \(before)")
        }
    } }
}

/// Short enough to take in at once: one switch for everything beside the globe, one for the names on it, and no line twice.
@MainActor @Test func theMenuIsShort() throws {
    for subject in Subject.allCases { try withLayers([.salt: 240]) { stores in
        let items = MenuContents(engine: Engine(stores: stores, choice: Choice(subject.shows[0], in: subject))).items(), all = every(items)
        // The list of every layer grows with the layers: 23 lines with the first ten.
        #expect(items.count <= (subject == .everything ? 13 + Show.allCases.count : 23), "\(subject): \(items.count)")
        #expect(all.filter { $0.title == "Show Data Panels" }.count == 1 && all.contains { $0.title == "City Names" && $0.state == .on })
        #expect(!all.contains { $0.title.contains("Labels") })
        let actions = all.filter { $0.action != nil && !$0.hasSubmenu }
        #expect(Set(actions.map { "\($0.action!) \($0.tag)" }).count == actions.count)
    } }
}

/// Day and Night is chosen under On the Globe. The Day theme has no night, and the line says when the sun of the time shown is not drawn.
@MainActor @Test func dayAndNightIsChosenOnTheGlobe() throws {
    try withLayers([.salt: 240]) { stores in
        let engine = Engine(stores: stores)
        @MainActor func rows(_ contents: MenuContents) -> [NSMenuItem] { every(contents.items()).filter { $0.action == #selector(App.setDaylight) } }
        let globe = try #require(MenuContents(engine: engine).items().first { $0.title == "On the Globe" }?.submenu)
        #expect(globe.items.contains { $0.title == "Day and Night" && $0.action == nil })
        #expect(rows(MenuContents(engine: engine)).map(\.title) == ["Off", "At the Time Shown", "Now"])
        for (i, choice) in Daylight.allCases.enumerated() {
            engine.daylight = choice
            #expect(rows(MenuContents(engine: engine)).map(\.state) == Daylight.allCases.indices.map { $0 == i ? .on : .off })
            #expect(Daylight.allCases[rows(MenuContents(engine: engine))[i].tag] == choice)
        }
        // The reason stands under the line, so that it is read by VoiceOver too.
        #expect(rows(MenuContents(engine: engine))[1].accessibilityLabel()?.contains("Not drawn") != true)
        engine.secondsPerDay = 2
        #expect(rows(MenuContents(engine: engine))[1].accessibilityLabel() == "At the Time Shown. Not drawn at the Fast speed")
        engine.paused = true
        #expect(rows(MenuContents(engine: engine))[1].accessibilityLabel() == "At the Time Shown. Not drawn at the Fast speed")
        (engine.paused, engine.secondsPerDay, engine.cutsFlights) = (false, 8, true)
        #expect(rows(MenuContents(engine: engine))[1].accessibilityLabel() == "At the Time Shown. Not drawn with Reduce Motion")
        #expect(try #require(MenuContents(engine: engine).items().first { $0.title == "On the Globe" }?.submenu).size.width <= 320)
        // The choice stays checked on the Day theme, where it cannot be changed.
        let sunlit = try #require(MenuContents(engine: engine, style: Style(theme: .day)).items().first { $0.title == "On the Globe" }?.submenu)
        let names = Daylight.allCases.map(\.name), day = sunlit.items.filter { names.contains($0.title) }
        #expect(day.count == 3 && day.allSatisfy { $0.action == nil && $0.toolTip == "The Day theme is sunlit all round" } && day[2].state == .on)
    }
}

/// The longest line sets the width, so a forecast, a stopped download or late data must not stretch it.
@MainActor @Test func theMenuStaysNarrow() throws {
    for here in [240, 60] { try withLayers([.salt: here, .dust: here, .carbon: here, .sulfateNitrate: 60]) { stores in
        for store in stores where store.species != .vapor {
            let run = try #require(ForecastRun(name: "20261231_00"))
            for i in 0..<48 { try blank(at: try #require(store.forecast(run)).folder.appending(path: run.first.advanced(by: i).fileName)) }
        }
        let again = try stores.map { try FieldStore(species: $0.species, folder: $0.folder) }
        // Every reason the app gives for a download that waits, and a plain download, for layers with data and without.
        let errors: [Error] = [FeedError.badReply(""), CocoaError(.fileWriteOutOfSpace), CocoaError(.fileWriteUnknown), URLError(.notConnectedToInternet), URLError(.secureConnectionFailed), URLError(.timedOut)]
        let problems = errors.map { Updater.reason(for: $0) as String? } + ["Waiting for Wi-Fi to load NASA data", nil]
        let long = Place("San Fernando del Valle de Catamarca, Arg", -28.47, -65.78, isHome: true)
        for (show, problem) in Show.allCases.flatMap({ show in problems.map { (show, $0) } }) {
            let engine = Engine(stores: again, show: show, includesForecast: true)
            for species in engine.choice.species { engine[species].problem = problem }
            if here == 60 { #expect(!engine.statuses.isEmpty) }
            engine.paused = problem == nil && here == 60
            engine.forecastStatus = "The forecast did not load. Trying again soon"
            let menu = NSMenu()
            menu.items = MenuContents(engine: engine, freshness: [Freshness(newest: newest, here: 240, checked: .now, next: .now, state: "NASA's next fields are late")], own: [long]).items()
            #expect(menu.size.width <= 290, "\(show), \(problem ?? "loading"): \(menu.size.width)")
            for inner in menu.items.compactMap(\.submenu) { #expect(inner.size.width <= 320, "\(inner.title): \(inner.size.width)") }
            if here == 240, show == .salt, problem == nil, #available(macOS 14.4, *) { #expect(menu.items[0].subtitle == "1 Dec to 31 Dec\nForecast, experimental\nto 5 Jan") }
        }
    } }
}

@MainActor @Test func panelsAreChosenOneByOne() throws {
    let name = settingsName(), settings = UserDefaults(suiteName: name)!
    defer { settings.removePersistentDomain(forName: name) }
    #expect(Arrangement(in: settings) == Arrangement())
    let chosen = Arrangement(hidden: [.chart, .method], swapped: [.middle], text: .large, globe: .medium)
    // Settings from before there were Dataset Details do not have them, whatever they hide.
    settings.set(["chart", "method"], forKey: "hiddenPanels")
    #expect(Arrangement(in: settings) == Arrangement(hidden: [.chart, .method]) && !Arrangement(in: settings).shows(.details))
    chosen.save(in: settings)
    #expect(Arrangement(in: settings) == chosen)
    var detailed = chosen
    detailed.toggle(.details)
    detailed.save(in: settings)
    #expect(Arrangement(in: settings) == detailed && detailed.shows(.details) && detailed.hidden == chosen.hidden)
    try withLayers([.salt: 240]) { stores in
        var contents = MenuContents(engine: Engine(stores: stores), arrangement: chosen)
        let panels = every(contents.items()).filter { $0.action == #selector(App.togglePanel) }
        #expect(panels.filter { $0.state == .off }.map { Panel.allCases[$0.tag] } == [.details, .chart, .method] && panels.count == Panel.allCases.count)
        #expect(every(contents.items()).filter { $0.action == #selector(App.swapRow) && $0.state == .on }.map { Row.allCases[$0.tag] } == [.middle])
        #expect(every(contents.items()).filter { [#selector(App.setTextSize), #selector(App.setGlobeSize)].contains($0.action) && $0.state == .on }.map(\.title) == ["Large", "Medium"])
        contents.textSizes = [.small, .standard]
        #expect(every(contents.items()).filter { $0.action == #selector(App.setTextSize) }.map { TextSize.allCases[$0.tag] } == [.small, .standard], "a size that changes nothing cannot be chosen")
        contents.globeSizes = [.full, .small]
        #expect(every(contents.items()).filter { $0.action == #selector(App.setGlobeSize) }.map { GlobeSize.allCases[$0.tag] } == [.small, .full])
        contents.hasSides = false
        #expect(every(contents.items()).filter { $0.action == #selector(App.swapRow) }.map { Row.allCases[$0.tag] } == [.top, .bottom], "nothing stands beside the globe to swap")
        contents.showsPanels = false
        #expect(!every(contents.items()).contains { $0.action == #selector(App.togglePanel) || $0.action == #selector(App.swapRow) })
    }
}

@MainActor @Test func aCityOfYourOwnIsKept() throws {
    let name = settingsName(), settings = UserDefaults(suiteName: name)!
    defer { settings.removePersistentDomain(forName: name) }
    #expect(Place.own(in: settings).isEmpty)
    Place.save([Place("Millcreek", 40.69, -111.88)], in: settings)
    let own = Place.own(in: settings)
    #expect(own.map(\.name) == ["Millcreek"] && own[0].position == "40.69° N, 111.88° W")
    for (text, latitude, longitude) in [
        ("40.69, -111.88", 40.69, -111.88), (" -33.9 18.4 ", -33.9, 18.4), ("40.69°, −111.88°", 40.69, -111.88), (own[0].position, 40.69, -111.88), ("40.69 N, 111.88 W", 40.69, -111.88),
        ("+40.69, -111.88", 40.69, -111.88), ("(40.69, -111.88)", 40.69, -111.88), ("40.69; -111.88", 40.69, -111.88), ("40.69, –111.88", 40.69, -111.88), ("40°41′24″ N 111°52′48″ W", 40.69, -111.88),
        ("N 40.69 W 111.88", 40.69, -111.88), ("111.88 W, 40.69 N", 40.69, -111.88), ("33.9 south 18.4 east", -33.9, 18.4), ("40°41.4'N, 111°52.8'W", 40.69, -111.88),
    ] {
        let at = try #require(Place.coordinates(text), "\(text)")
        #expect(abs(at.latitude - latitude) < 1e-9 && abs(at.longitude - longitude) < 1e-9, "\(text): \(at)")
    }
    for text in ["Millcreek, Utah", "91, 0", "0, 181", "40.69", "", "40.69 N, 111.88", "40.69 N, 111.88 S", "-40.69 S, 111.88 W", "40°75′ N, 111° W"] { #expect(Place.coordinates(text) == nil, "\(text)") }
    // What could be a position never goes to the map service, even where it cannot be read.
    for text in ["91, 0", "40.69", "40.69 N, 111.88", "40 N 111 W", "lat 40 lon -111", "home 40.69 / -111.88", "40°75′ N, 111° W", "40,69 -111,88", "GPS 40 -111", "40 -111 home", "UTM 12T 428000 4505000", "DMS 40 41 N 111 53 W", "85GC+XW", "84109", "", "TQ 300800", "TQ 3080", "TQ300800", "Grid 300800", "Home ½, ¼", "TQ 3080 London", "near TQ3080", "Grid 3080", "London SU 41 15", "TQ-3080 London", "TQ.30/80", "8FVC0000+", "near 85GC+", "12TVK", "12T VK", "near 12 T-VK", "///filled.count.soap", "filled.count.soap"] { #expect(!Place.isName(text), "\(text)") }
    for text in ["Millcreek, UT 84109", "Millcreek, Utah", "Coeur d'Alene", "Å", "東京", "Paris 75001", "Paris-75001", "100 Mile House", "29 Palms", "Washington, D.C.", "St. John's", "St. Louis"] { #expect(Place.isName(text), "\(text)") }
    #expect(Species.dust.peak(0.4567) == "0.457" && Species.dust.peak(4.103) == "4.10" && Species.rain.peak(46.25) == "46.2" && Species.rain.peak(130.125) == "130")
    #expect(every(About.makeKeys().items).contains { $0.action == #selector(NSText.paste(_:)) && $0.keyEquivalent == "v" })
    settings.set([["name": "", "latitude": 1.0, "longitude": 1.0], ["name": "Nowhere", "latitude": 95.0, "longitude": 1.0]], forKey: "ownCities")
    #expect(Place.own(in: settings).isEmpty, "a damaged setting adds nothing")
    try withLayers([.salt: 240]) { stores in
        let items = every(MenuContents(engine: Engine(stores: stores), own: own).items())
        #expect(items.contains { $0.title == "Remove Millcreek" && $0.tag == 0 } && items.contains { $0.action == #selector(App.addCity) })
        #expect(items.contains { $0.title == "Set Home City…" } && items.contains { $0.action == #selector(App.changeHome) && $0.state == .off })
        let home = Place.adding(Place("Murray", 40.67, -111.89, isHome: true), to: own), moved = Place.adding(Place("Sandy", 40.56, -111.86, isHome: true), to: home)
        #expect(moved.map(\.name) == ["Millcreek", "Murray", "Sandy"] && moved.map(\.isHome) == [false, false, true], "one home at most")
        #expect(Place.changingHome(0, in: moved).map(\.isHome) == [true, false, false] && Place.changingHome(2, in: moved).allSatisfy { !$0.isHome })
        #expect(Place.adding(Place("Sandy", 40.57, -111.85), to: moved).map(\.isHome) == [false, false, true], "a home put in again is still home")
        settings.set(["A", "B"].map { ["name": $0, "latitude": 1.0, "longitude": 1.0, "home": true] as [String: Any] }, forKey: "ownCities")
        #expect(Place.own(in: settings).map(\.isHome) == [true, false])
        Place.save(moved, in: settings)
        #expect(Place.own(in: settings).map(\.isHome) == [false, false, true])
        #expect(every(MenuContents(engine: Engine(stores: stores), own: moved).items()).contains { $0.title == "Sandy (Home)" })
        // Nothing of one's own to show yet.
        #expect(!every(MenuContents(engine: Engine(stores: stores)).items()).contains { $0.title == "Only Yours" && $0.action != nil })
    }
}

/// The glass is offered only where there is a VS Code to lay it on.
@MainActor @Test func theMenuOffersGlass() throws {
    try withLayers([.salt: 240]) { stores in
        var contents = MenuContents(engine: Engine(stores: stores))
        #expect(!contents.items().contains { $0.title == "Glass over VS Code" })
        contents.glass = .medium
        let choices = contents.items().first { $0.title == "Glass over VS Code" }?.submenu?.items ?? []
        #expect(choices.prefix(4).map(\.title) == ["Off", "Faint", "Medium", "Strong"] && choices.prefix(4).map(\.state) == [.off, .off, .on, .off])
        #expect(choices.prefix(4).allSatisfy { $0.action == #selector(App.setGlass) } && choices.prefix(4).map(\.tag) == [0, 1, 2, 3])
        #expect(choices.count == 6 && choices.last?.title == "Fade While You Work" && choices.last?.action == #selector(App.toggleGlassFades) && choices.last?.state == .on)
    }
}
