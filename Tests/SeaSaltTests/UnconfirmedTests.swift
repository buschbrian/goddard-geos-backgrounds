import AppKit
import Testing
@testable import SeaSaltBackground

@MainActor private func every(_ items: [NSMenuItem]) -> [NSMenuItem] { items.flatMap { [$0] + every($0.submenu?.items ?? []) } }
private func withSettings(_ saved: [String: Any] = [:], _ body: (UserDefaults) throws -> Void) throws {
    let name = settingsName(), settings = try #require(UserDefaults(suiteName: name))
    defer { settings.removePersistentDomain(forName: name) }
    for (key, value) in saved { settings.set(value, forKey: key) }
    try body(settings)
}
private let whole = Dictionary(uniqueKeysWithValues: Species.allCases.map { ($0, 240) })

@Test func theSwitchIsOffUnlessSet() throws {
    try withSettings { settings in
        #expect(Unconfirmed(in: settings) == .off && Choice(in: settings).offer.unconfirmed == .off)
        settings.offerEverything()
        #expect(Unconfirmed(in: settings) == .on && Choice(in: settings).offer.unconfirmed == .on)
    }
    #expect(Species.allCases.filter { !Unconfirmed.off.offers($0) } == [.observedRain])
    #expect(Show.allCases.filter { !Unconfirmed.off.offers($0) } == [.observedRain])
    #expect(Overlay.allCases.filter { !Unconfirmed.off.offers($0) } == [.satellites])
    #expect(Subject.allCases.filter { !Unconfirmed.off.offers($0) } == [.satellites])
    // On, nothing is left out.
    #expect(Species.allCases.allSatisfy(Unconfirmed.on.offers) && Show.allCases.allSatisfy(Unconfirmed.on.offers))
    #expect(Overlay.allCases.allSatisfy(Unconfirmed.on.offers) && Subject.allCases.allSatisfy(Unconfirmed.on.offers))
}

/// Every layer is on disk and every switch of a person is on, as an earlier build may have left them.
@MainActor @Test(arguments: [Unconfirmed.off, .on]) func theMenuHasOnlyWhatIsOffered(unconfirmed: Unconfirmed) throws {
    let isOn = unconfirmed == .on, subjects = isOn ? Subject.allCases : [.aerosols, .weather, .gases, .events, .everything]
    try withLayers(whole) { stores in
        let engine = Engine(stores: stores, choice: Choice(.salt, unconfirmed: unconfirmed))
        var removals: Set<String> = []
        for subject in subjects {
            engine.choice = engine.choice(in: subject)
            #expect(engine.choice.subject == subject)
            let contents = MenuContents(engine: engine, overlays: Set(Overlay.allCases)), all = every(contents.items())
            func tags(_ action: Selector) -> [Int] { all.filter { $0.action == action && !$0.title.hasPrefix("Next") }.map(\.tag) }
            #expect(tags(#selector(App.setSubject)).map { Subject.allCases[$0] } == subjects)
            let shows = tags(#selector(App.setShow)).map { Show.allCases[$0] }
            #expect(shows == (isOn ? subject.shows : subject.shows.filter { $0 != .observedRain }) && shows == engine.choice.shows)
            #expect(shows.contains(.observedRain) == (isOn && [.weather, .everything].contains(subject)))
            #expect(all.contains { $0.title.hasPrefix("Satellite") } == isOn && all.contains { $0.keyEquivalent == "o" } == isOn, "\(subject)")
            #expect(all.contains { $0.title == "Storms and Wildfires" && $0.keyEquivalent == "v" })
            removals.formUnion(all.filter { $0.action == #selector(App.removeData) }.map(\.title))
            if !isOn {
                let said = all.flatMap { [$0.title, $0.toolTip ?? "", $0.accessibilityLabel() ?? ""] }.joined(separator: "\n").lowercased()
                #expect(!said.contains("satellite"), "\(subject)")
            }
        }
        #expect(removals.contains { $0.hasPrefix("Satellite rain and snow") } == isOn && removals.contains { $0.hasPrefix("Rain and snow") })
    }
}

@MainActor @Test(arguments: [Unconfirmed.off, .on]) func theKeysAndTurnsReachOnlyWhatIsOffered(unconfirmed: Unconfirmed) throws {
    let isOn = unconfirmed == .on
    try withLayers(whole) { stores in
        let engine = Engine(stores: stores, choice: Choice(.salt, unconfirmed: unconfirmed)), contents = MenuContents(engine: engine)
        var subjects: Set<Subject> = [], layers: Set<Show> = []
        for _ in Subject.allCases {
            engine.choice = engine.choice(in: try #require(contents.nextSubject))
            subjects.insert(engine.choice.subject)
            for _ in Show.allCases {
                engine.show = try #require(contents.next)
                layers.insert(engine.show)
            }
        }
        #expect(subjects == Set(Subject.allCases.filter { isOn || $0 != .satellites }))
        #expect(layers == Set(Show.allCases.filter { $0 != .turns && (isOn || $0 != .observedRain) }))

        for (subject, all) in [(Subject.weather, [Species.vapor, .rain, .observedRain, .clouds]), (.everything, Species.allCases)] {
            let offered = all.filter { isOn || $0 != .observedRain }, engine = Engine(stores: stores, choice: Choice(.turns, in: subject, unconfirmed: unconfirmed))
            #expect(engine.choice.species == offered)
            _ = engine.advance(to: 0)
            var seen = [engine.species]
            for i in 1...offered.count {
                engine.seek(0.9999)
                _ = engine.advance(to: Double(i) * 10)
                seen.append(engine.advance(to: Double(i) * 10 + 0.2).species)
            }
            #expect(Set(seen) == Set(offered) && seen.first == seen.last, "\(subject): \(seen)")
        }
    }
}

/// Saved by a build that had them.
@MainActor @Test func aSavedChoiceThatIsNotOfferedFallsBack() throws {
    let cases: [(saved: [String: Any], subject: Subject, show: Show)] = [
        (["show": "observed-rain"], .weather, .vapor),
        (["show": "observed-rain", "subject": "weather", "lastShows": ["weather": "observed-rain", "events": "carbon"]], .weather, .vapor),
        (["show": "observed-rain", "subject": "everything", "lastShows": ["everything": "observed-rain"]], .everything, .salt),
        (["show": "vapor", "subject": "satellites", "lastShows": ["satellites": "vapor", "weather": "observed-rain"]], .aerosols, .salt),
        (["show": "turns", "subject": "satellites", "lastShows": ["satellites": "turns"]], .aerosols, .salt),
        // What is offered stays.
        (["show": "rain", "subject": "weather", "lastShows": ["weather": "rain", "satellites": "vapor"]], .weather, .rain),
    ]
    for (saved, subject, show) in cases { try withSettings(saved.merging(["showSatellites": true]) { a, _ in a }) { settings in
        let choice = Choice(in: settings), chosen = Overlay.chosen(in: settings)
        #expect(choice.subject == subject && choice.show == show, "\(saved)")
        #expect(choice.last[.satellites] == nil && !choice.last.values.contains(.observedRain) && !choice.species.contains(.observedRain), "\(saved)")
        #expect(chosen == [.satellites] && !choice.draws(.satellites, chosen: chosen), "the switch of an earlier build is not followed")
        try withLayers([.salt: 240]) { stores in
            let engine = Engine(stores: stores.filter { choice.offer.includes($0.species) }, choice: choice)
            #expect(!every(MenuContents(engine: engine, overlays: chosen).items()).isEmpty)
            for subject in Subject.allCases { #expect(engine.choice(in: subject).subject != .satellites && engine.choice(in: subject).show != .observedRain) }
        }
        settings.offerEverything()
        #expect(Choice(in: settings).show.rawValue == saved["show"] as? String && Choice(in: settings).draws(.satellites, chosen: chosen), "nothing saved is lost")
    } }
}

private actor Asked {
    var all: [String] = []
    func add(_ address: String) { all.append(address) }
}

/// At launch, in every subject and after the person's own switch.
@MainActor @Test(arguments: [Unconfirmed.off, .on]) func theCenterIsAskedOnlyWhenOffered(unconfirmed: Unconfirmed) async throws {
    final class Nothing: OverlayStore {
        var onChange: () -> Void = {}
        func run(_ on: Bool) {}
    }
    let asked = Asked(), events = Nothing(), file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let satellites = SatelliteStore(file: file) { address, _ in
        await asked.add(address)
        throw URLError(.notConnectedToInternet)
    }
    var choice = Choice(.salt, unconfirmed: unconfirmed), isDrawn = false
    let overlays = OverlayRunner(isOn: { choice.draws($0, chosen: Set(Overlay.allCases)) }, source: { one in
        one == .events ? .init(store: events, draw: { _ in }, isEmpty: { false }) : .init(store: satellites, draw: { isDrawn = isDrawn || $0 }, isEmpty: { false })
    })
    overlays.match()
    for subject in Subject.allCases {
        choice = Choice(subject.shows[0], in: subject, last: choice.last, unconfirmed: unconfirmed)
        overlays.match()
    }
    // With it on, the first request comes at once.
    for _ in 0..<200 where await asked.all.isEmpty { try await Task.sleep(for: .milliseconds(unconfirmed == .on ? 20 : 1)) }
    choice = Choice(.salt, unconfirmed: .off)
    overlays.match()
    #expect(await asked.all.isEmpty == (unconfirmed == .off) && isDrawn == (unconfirmed == .on))
}

@MainActor @Test func theAboutWindowLeavesOutWhatIsNotOffered() {
    let text = About.text(.off), words = text.string
    for name in [Species.observedRain.name, "Satellite Situation Center", "satellite rain", "Satellites", "IMERG", "GIBS", "GPM", "spacecraft", "both layers of rain", "Space Physics"] {
        #expect(!words.localizedCaseInsensitiveContains(name), "\(name)")
    }
    for species in Species.allCases where species != .observedRain { #expect(words.contains(species.collection)) }
    for fact in ["Aerosols, Weather, Gases, Events or All Layers", "not measurements", "mm/h for rain and snow", "any layer but water vapor, clouds, ozone and carbon monoxide after", "EONET", "Joshua Stevens", "1.6 GB for sulfate and nitrate and 2.4 GB for carbon."] { #expect(words.contains(fact), "\(fact)") }
    #expect(!words.contains("  ") && !words.contains("**") && !words.contains("]("))
    text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, _, _ in
        guard let host = (value as? URL)?.host() else { return }
        #expect(!host.contains("gibs") && !host.contains("sscweb") && !host.contains("gpm."), "\(host)")
    }
}
