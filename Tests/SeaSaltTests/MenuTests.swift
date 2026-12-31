import AppKit
import SaltCore
import Testing
@testable import SeaSaltBackground

private let newest = ModelStep(date: ISO8601DateFormatter().date(from: "2026-12-31T13:30:00Z")!)!

/// Layers in a folder of their own, with this many of the 136 fields each. The files are empty but have the right size.
@MainActor private func withLayers(_ counts: [Species: Int], _ body: ([FieldStore]) throws -> Void) throws {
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
@MainActor private func words(_ show: Show, in contents: MenuContents) -> String? {
    guard #available(macOS 14.4, *) else { return nil }
    return contents.items().first { $0.action == #selector(App.setShow) && $0.tag == Show.allCases.firstIndex(of: show) }?.subtitle
}

/// The sizes come from what NASA sends: 4 bytes a cell for each variable, 136 times.
@Test func sizesFollowFromTheData() {
    #expect(Species.salt.downloadBytes == 136 * (721 * 1152 * 4 + (721 + 1152) * 8))
    #expect(Species.allCases.map { LayerState.size($0.downloadBytes) } == ["450 MB", "450 MB", "450 MB", "1.4 GB", "900 MB", "450 MB", "450 MB"])
    #expect(LayerState.size(FieldStore.fileSize * FieldWindow.count) == "225 MB" && LayerState.size(3_300_000) == "5 MB" && LayerState.size(10) == "1 MB")
}

@MainActor @Test func theMenuSaysWhatIsDownloaded() throws {
    try withLayers([.salt: 136, .dust: 60, .rain: 45]) { stores in
        let engine = Engine(stores: stores, show: .rain)
        var contents = MenuContents(engine: engine, loading: .rain)
        #expect(contents.state(of: .salt) == .ready(newest: newest, bytes: 136 * FieldStore.fileSize))
        #expect(words(.salt, in: contents) == "Downloaded up to 31 Dec, 225 MB on disk")
        #expect(words(.dust, in: contents) == "Partly downloaded, 60 of 136 fields, about 255 MB to go")
        #expect(words(.rain, in: contents) == "Loading, 45 of 136 fields, about 300 MB to go")
        #expect(words(.carbon, in: contents) == "Not downloaded yet, about 1.4 GB")
        #expect(words(.together, in: contents) == "Partly downloaded, 196 of 272 fields, about 255 MB to go")
        #expect(words(.turns, in: contents)?.hasPrefix("Partly downloaded, 241 of 952 fields, about 3.") == true)
        #expect(contents.items().contains { $0.title == "Loading rain and snow, 45 of 136 fields" })
        // Chosen but stopped, it gives the reason. Another layer being loaded says so.
        engine[.rain].problem = "No internet connection. Trying again soon"
        contents.loading = .dust
        #expect(words(.rain, in: contents) == "No internet connection. Trying again soon")
        #expect(words(.dust, in: contents)?.hasPrefix("Loading, 60") == true)
    }
}

/// VoiceOver reads the state with the name.
@MainActor @Test func eachLayerIsSpokenWithItsState() throws {
    try withLayers([.salt: 136]) { stores in
        let row = MenuContents(engine: Engine(stores: stores)).items().first { $0.title == "Dust" }
        #expect(row?.accessibilityLabel() == "Dust. Not downloaded yet, about 450 MB")
    }
}

@MainActor @Test func theMenuStartsWithWhatIsOnScreen() throws {
    try withLayers([.salt: 136, .dust: 136]) { stores in
        let engine = Engine(stores: stores, show: .together), contents = MenuContents(engine: engine)
        #expect(contents.items().first?.title == "On screen: Sea salt and dust" && contents.items().first?.action == nil)
        engine.paused = true
        #expect(contents.items().first?.title == "Paused: Sea salt and dust")
        #expect(contents.items().filter(\.isSectionHeader).map(\.title) == ["Layers", "Look", "Motion", "Settings"])
    }
}

@MainActor @Test func keysAreNeverUsedTwice() throws {
    try withLayers([.salt: 136, .dust: 136]) { stores in
        for show in Show.allCases {
            let items = every(MenuContents(engine: Engine(stores: stores, show: show)).items())
            let keys = items.filter { !$0.keyEquivalent.isEmpty }
            #expect(Set(keys.map { "\($0.keyEquivalentModifierMask.rawValue) \($0.keyEquivalent)" }).count == keys.count)
            #expect(keys.allSatisfy { $0.keyEquivalentModifierMask == .command && $0.keyEquivalent == $0.keyEquivalent.lowercased() })
            let layers = items.filter { $0.action == #selector(App.setShow) && $0.keyEquivalent != "n" }
            #expect(layers.map(\.keyEquivalent) == (1...9).map(String.init) && layers.map(\.tag) == Array(Show.allCases.indices))
        }
    }
}

/// Next Layer must not start a large download, so it passes layers that are not here.
@MainActor @Test func nextLayerIsOneAlreadyHere() throws {
    try withLayers([.salt: 136, .vapor: 136, .carbon: 10, .rain: 133]) { stores in
        let engine = Engine(stores: stores), contents = MenuContents(engine: engine)
        var seen: [Show] = []
        for _ in 0..<4 {
            let item = try #require(contents.items().first { $0.keyEquivalent == "n" })
            seen.append(Show.allCases[item.tag])
            engine.show = seen.last!
        }
        #expect(seen == [.vapor, .rain, .salt, .vapor])
    }
    try withLayers([.salt: 136]) { stores in
        let item = MenuContents(engine: Engine(stores: stores)).items().first { $0.keyEquivalent == "n" }
        #expect(item?.title == "Next Layer" && item?.action == nil)
    }
}

@MainActor @Test func aLayerNotInUseCanBeRemoved() throws {
    try withLayers([.salt: 136, .dust: 136, .rain: 20]) { stores in
        let run = try #require(ForecastRun(name: "20261231_00")), dust = stores.first { $0.species == .dust }!, salt = stores.first { $0.species == .salt }!
        try #require(dust.forecast(run)).save(Data(count: FieldStore.fileSize), for: run.first)
        let engine = Engine(stores: stores)
        var contents = MenuContents(engine: engine)
        #expect(contents.removable.map(\.species) == [.dust, .rain] && contents.removable[0].bytes == 137 * FieldStore.fileSize)
        let offered = contents.items().first { $0.title == "Remove Downloaded Data" }?.submenu?.items
        #expect(offered?.map(\.title) == ["Dust, 230 MB…", "Rain and snow, 35 MB…"] && offered?.map(\.tag) == [1, 6])
        let question = MenuContents.removalQuestion(.dust, bytes: contents.removable[0].bytes)
        #expect(question.title.contains("dust") && question.text.contains("frees 230 MB") && question.text.contains("about 450 MB"))
        contents.loading = .rain
        #expect(contents.removable.map(\.species) == [.dust], "not while it is loading")

        try engine.remove(.dust)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dust.folder.path).isEmpty)
        #expect(contents.state(of: .dust) == .absent(toGo: Species.dust.downloadBytes / 136 * 136) && !engine[.dust].isReady && engine[.dust].window == nil)
        // It can be loaded again.
        try engine[.dust].store.save(Data(count: FieldStore.fileSize), for: newest)
        #expect(engine[.dust].store.available == [newest])

        // What is in use stays, whoever asks.
        try engine.remove(.salt)
        #expect(salt.bytesOnDisk == 136 * FieldStore.fileSize && engine[.salt].isReady)
        engine.show = .rain
        try engine.remove(.salt)
        #expect(salt.bytesOnDisk == 136 * FieldStore.fileSize, "still on screen until it has faded")
        try engine.remove(.rain)
        #expect(engine[.rain].store.available.count == 20, "chosen, though not on screen yet")
    }
    try withLayers([.salt: 136]) { stores in
        let item = MenuContents(engine: Engine(stores: stores)).items().first { $0.title == "Remove Downloaded Data" }
        #expect(item != nil && item?.submenu == nil && item?.action == nil)
    }
}

/// While it is open the menu keeps its items, so the highlight does not jump, and only the words change.
@MainActor @Test func anOpenMenuFollowsTheDownload() throws {
    try withLayers([.salt: 136, .rain: 45]) { stores in
        let engine = Engine(stores: stores, show: .rain), contents = MenuContents(engine: engine, loading: .rain), menu = NSMenu()
        menu.items = contents.items()
        let before = menu.items
        for step in engine.window!.steps.prefix(5) { try engine.store.save(Data(count: FieldStore.fileSize), for: step) }
        MenuContents.refresh(menu, with: contents.items())
        #expect(menu.items == before && menu.items.contains { $0.title == "Loading rain and snow, 50 of 136 fields" })
        #expect(menu.items.contains { $0.accessibilityLabel()?.contains("Loading, 50 of 136") ?? false })
        for step in engine.window!.steps where !engine.store.available.contains(step) { try blank(at: engine.store.folder.appending(path: step.fileName)) }
        let whole = MenuContents(engine: Engine(stores: [stores[0]] + [try FieldStore(species: .rain, folder: engine.store.folder)] + stores[1...5], show: .rain))
        MenuContents.refresh(menu, with: whole.items())
        #expect(!menu.items.contains { $0.title.hasPrefix("Loading") })
    }
}

@MainActor @Test func theLoopJumpsWithoutTurningTheGlobe() throws {
    try withLayers([.salt: 136]) { stores in
        for paused in [false, true] {
            let engine = Engine(stores: stores)
            engine.seek(0.4)
            engine.paused = paused
            var before = engine.advance(to: 0)
            for (jump, first) in [(engine.jumpToNewestDay, newest.advanced(by: -8)), (engine.jumpToStart, engine.window!.oldest.advanced(by: 1))] {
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
    try withLayers([.salt: 136]) { stores in
        let engine = Engine(stores: stores)
        engine.turnsGlobe = false
        engine.secondsPerTurn = 24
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
        for variable in species.variable.split(separator: ",") { #expect(text.contains(variable.uppercased())) }
    }
    for fact in ["This app is not made or endorsed by NASA.", "not measurements", "experimental and produced for research purposes only", "not NASA's wind", "Joshua Stevens", "Miguel Román",
                 "provided by the Global Modeling and Assimilation Office (GMAO) at NASA Goddard Space Flight Center through the online data portal in the NASA Center for Climate Simulation",
                 "clear below 15 kg/m²", "clear below 0.03 mm/h", "1.4 GB for carbon"] { #expect(text.contains(fact), "\(fact)") }
    #expect(!text.contains("**") && !text.contains("]("))
    var links: [URL] = []
    About.text.enumerateAttribute(.link, in: NSRange(location: 0, length: About.text.length)) { value, _, _ in (value as? URL).map { links.append($0) } }
    #expect(links.count == 4 && links.allSatisfy { $0.scheme == "https" && $0.host()!.hasSuffix("nasa.gov") })
    let words = (About.makeWindow().contentView as? NSScrollView)?.documentView as? NSTextView
    #expect(words?.isSelectable == true && words?.isEditable == false)
}

/// Draws the About window to the folder in ABOUT_PICTURES, light and dark, without showing them.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["ABOUT_PICTURES"] != nil)) func picturesOfTheAboutWindow() throws {
    let folder = URL(filePath: ProcessInfo.processInfo.environment["ABOUT_PICTURES"]!)
    for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        let window = About.makeWindow()
        window.appearance = NSAppearance(named: appearance)
        for (part, height) in [("window", 720.0), ("whole", 2400)] {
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
    let current = Freshness(newest: step, here: 136, checked: noon, next: noon + 3600, state: "Up to date")
    let late = Freshness(newest: old, here: 136, checked: noon + 60, next: noon + 900, state: "NASA's next fields are late")
    let words = try #require(Freshness.summary([current, late], in: utc))
    #expect(words.title == "Data: NASA's next fields are late")
    #expect(words.times.contains("12:00") && words.times.contains("12:15"))
    var loading = current
    loading.here = 40
    #expect(Freshness.summary([loading]) == nil && Freshness.summary([]) == nil)
    try withLayers([.salt: 136]) { stores in
        let items = MenuContents(engine: Engine(stores: stores), freshness: [current]).items()
        #expect(items.contains { $0.title == "Data: Up to date" })
        #expect(items.contains { $0.action == #selector(App.checkForData) })
    }
}
