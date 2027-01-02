import AppKit
import Testing
@testable import SeaSaltBackground

@MainActor private func every(_ items: [NSMenuItem]) -> [NSMenuItem] { items.flatMap { [$0] + every($0.submenu?.items ?? []) } }

private func withSettings(_ body: (UserDefaults) throws -> Void) throws {
    let name = settingsName(), settings = try #require(UserDefaults(suiteName: name))
    defer { settings.removePersistentDomain(forName: name) }
    settings.offerEverything()
    try body(settings)
}

@Test func theSubjectsHaveTheirLayers() {
    #expect(Subject.allCases.map(\.name) == ["Aerosols", "Weather", "Gases", "Events", "Satellites", "All Layers"])
    #expect(Subject.aerosols.shows == [.salt, .dust, .together, .carbon, .sulfateNitrate, .allAerosols, .turns])
    #expect(Subject.weather.shows == [.vapor, .rain, .observedRain, .clouds, .turns])
    #expect(Subject.gases.shows == [.ozone, .carbonMonoxide, .turns])
    #expect(Subject.events.shows == [.rain, .carbon, .allAerosols, .turns])
    #expect(Subject.satellites.shows == [.allAerosols, .vapor, .turns] && Subject.satellites.overlays == [.satellites])
    #expect(Subject.everything.shows == Show.allCases)
    #expect(Subject.weather.species(of: .turns) == [.vapor, .rain, .observedRain, .clouds] && Subject.everything.species(of: .turns) == Species.allCases)
    #expect(Subject.allCases.filter { !$0.overlays.isEmpty } == [.events, .satellites])
}

/// Before there were subjects only "show" was saved. Each of its values, and the layers added since, gives the same layers, in the same order for taking turns.
@Test func aSavedLayerSurvivesTheSubjects() throws {
    let before: [String: (species: [Species], subject: Subject)] = [
        "salt": ([.salt], .aerosols), "dust": ([.dust], .aerosols), "together": ([.salt, .dust], .aerosols), "carbon": ([.carbon], .aerosols),
        "sulfate-nitrate": ([.sulfateNitrate], .aerosols), "all-aerosols": ([.allAerosols], .aerosols), "vapor": ([.vapor], .weather), "rain": ([.rain], .weather), "observed-rain": ([.observedRain], .weather),
        "clouds": ([.clouds], .weather), "ozone": ([.ozone], .gases), "carbon-monoxide": ([.carbonMonoxide], .gases),
        "turns": ([.salt, .dust, .vapor, .carbon, .sulfateNitrate, .allAerosols, .rain, .observedRain, .clouds, .ozone, .carbonMonoxide], .everything),
    ]
    #expect(Set(before.keys) == Set(Show.allCases.map(\.rawValue)))
    for (saved, expected) in before {
        try withSettings { settings in
            settings.set(saved, forKey: "show")
            let choice = Choice(in: settings)
            #expect(choice.show.rawValue == saved && choice.species == expected.species && choice.subject == expected.subject)
        }
    }
}

@Test func theSubjectAndEachOnesChoiceAreKept() throws {
    try withSettings { settings in
        #expect(Choice(in: settings) == Choice(.salt))
        var choice = Choice(.carbon)
        choice = Choice(.turns, in: .weather, last: choice.last)
        choice = Choice(.rain, in: .events, last: choice.last)
        choice.save(in: settings)
        let again = Choice(in: settings)
        #expect(again == choice && again.subject == .events && again.show == .rain && again.last == [.aerosols: .carbon, .weather: .turns, .events: .rain])
        // A layer chosen since by a version without subjects wins, and a damaged setting loses only itself.
        settings.set("dust", forKey: "show")
        #expect(Choice(in: settings).subject == .aerosols && Choice(in: settings).show == .dust)
        settings.set(["weather": "salt", "events": 5, "nothing": "rain", "aerosols": "carbon"] as [String: Any], forKey: "lastShows")
        settings.set("weather", forKey: "subject")
        settings.set("vapor", forKey: "show")
        #expect(Choice(in: settings).last == [.weather: .vapor, .aerosols: .carbon])
    }
}

@MainActor @Test func aSubjectTakesTurnsWithItsOwnLayers() throws {
    try withLayers(Dictionary(uniqueKeysWithValues: Species.allCases.map { ($0, 240) })) { stores in
        for subject in Subject.allCases {
            // Coming from a layer that the subject may not have.
            let engine = Engine(stores: stores, show: .dust)
            engine.choice = Choice(.turns, in: subject)
            engine.paused = true
            _ = engine.advance(to: 0)
            engine.paused = false
            var seen = [engine.species]
            for i in 1...subject.species(of: .turns).count {
                engine.seek(0.9999)
                _ = engine.advance(to: Double(i) * 10)
                seen.append(engine.advance(to: Double(i) * 10 + 0.2).species)
            }
            #expect(Set(seen) == Set(subject.species(of: .turns)) && seen.first == seen.last && Set(seen).count == seen.count - 1, "\(subject): \(seen)")
        }
    }
}

/// Each subject comes back as it was left. The first time it shows a layer that is here, if it has one.
@MainActor @Test func aSubjectRemembersItsLayer() throws {
    try withLayers([.salt: 240, .dust: 240, .carbon: 240]) { stores in
        let engine = Engine(stores: stores, show: .dust), contents = MenuContents(engine: engine)
        #expect(engine.choice(in: .events).show == .carbon, "here, so nothing is downloaded")
        #expect(engine.choice(in: .weather).show == .vapor, "none is here, so the first")
        #expect(contents.nextSubject == .events, "the key never starts a large download")
        engine.choice = engine.choice(in: .events)
        engine.show = .turns
        engine.choice = engine.choice(in: .aerosols)
        #expect(engine.show == .dust && engine.choice(in: .events).show == .turns)

        let rows = every(contents.items()).filter { $0.action == #selector(App.setSubject) }
        #expect(rows.map(\.title) == Subject.allCases.map(\.name) && rows.map(\.state) == [.on] + Array(repeating: .off, count: Subject.allCases.count - 1))
        #expect(rows[1].badge?.stringValue == "800 MB" && rows[1].toolTip == "Water vapor. Not downloaded yet, about 800 MB")
        for subject in Subject.allCases {
            engine.choice = engine.choice(in: subject)
            let items = contents.items()
            #expect(items.contains { $0.title == "Subject: \(subject.name)" && $0.hasSubmenu } && !items.contains(where: \.isSectionHeader))
            #expect(items.filter { $0.action == #selector(App.setShow) }.map { Show.allCases[$0.tag] } == subject.shows)
        }
    }
}

/// Each number chooses what it chose before there were subjects, wherever it is listed.
@MainActor @Test func aNumberKeyNeverChangesItsMeaning() throws {
    let before: [Show: String] = [.salt: "1", .dust: "2", .together: "3", .carbon: "4", .sulfateNitrate: "5", .allAerosols: "6", .vapor: "7", .rain: "8", .turns: "9"]
    try withLayers([.salt: 240]) { stores in
        let engine = Engine(stores: stores)
        for subject in Subject.allCases {
            engine.choice = engine.choice(in: subject)
            let rows = MenuContents(engine: engine).items().filter { $0.action == #selector(App.setShow) }
            #expect(rows.count == subject.shows.count)
            for row in rows { #expect(row.keyEquivalent == before[Show.allCases[row.tag]] ?? "", "\(subject), \(row.title)") }
        }
    }
}

/// An older version saves only "show". The subject saved before it does not apply to that.
@Test func aLayerSavedByAnOlderVersionBringsItsSubject() throws {
    for show in Show.allCases { for subject in Subject.allCases { for left in subject.shows where left != show {
        try withSettings { settings in
            Choice(left, in: subject).save(in: settings)
            #expect(Choice(in: settings) == Choice(left, in: subject))
            settings.set(show.rawValue, forKey: "show")
            let choice = Choice(in: settings)
            #expect(choice.show == show && choice.subject == .holding(show) && choice.species == Choice(show).species, "\(show) after \(left) in \(subject)")
        }
    } } }
}

/// Launch, another subject, a switch and new windows all go through here.
@MainActor @Test func overlaysFollowTheSubjectAndTheWindows() {
    final class Store: OverlayStore {
        var onChange: () -> Void = {}, runs: [Bool] = []
        func run(_ on: Bool) { runs.append(on) }
    }
    let store = Store()
    var isOn = false, isEmpty = false, drawn: [Bool] = []
    let overlays = OverlayRunner(isOn: { _ in isOn }, source: { _ in .init(store: store, draw: { drawn.append($0) }, isEmpty: { isEmpty }) })
    let count = Overlay.allCases.count
    overlays.match()
    #expect(store.runs.isEmpty && drawn.suffix(count).allSatisfy { !$0 }, "off, it asks for nothing")
    isOn = true
    overlays.match()
    #expect(store.runs == Array(repeating: true, count: count) && drawn.last == true)
    drawn = []
    overlays.match()
    overlays.draw()
    store.onChange()
    #expect(store.runs.count == count, "one that stays on is not started again")
    #expect(drawn == Array(repeating: true, count: 2 * count + 1), "for a subject, for new windows and for a new list")
    isOn = false
    overlays.match()
    #expect(store.runs.suffix(count).allSatisfy { !$0 } && drawn.last == false && overlays.empty.isEmpty)
    isEmpty = true
    #expect(overlays.empty == Set(Overlay.allCases))
}

/// Events has the names of storms and wildfires always on. The person's own switch is neither used nor changed.
@MainActor @Test func eventsAreAlwaysOnInTheirSubject() throws {
    try withLayers([:]) { stores in
        let engine = Engine(stores: stores)
        try withSettings { settings in
            @MainActor func item() -> NSMenuItem? { every(MenuContents(engine: engine, overlays: Overlay.chosen(in: settings)).items()).first { $0.title == "Storms and Wildfires" } }
            for own in [false, true] {
                if own { Overlay.events.toggle(in: settings) }
                #expect(settings.bool(forKey: "showEvents") == own, "the switch has the name it always had")
                for subject in Subject.allCases {
                    engine.choice = engine.choice(in: subject)
                    engine.choice.save(in: settings)
                    let isAlways = subject == .events
                    #expect(subject.draws(.events, chosen: Overlay.chosen(in: settings)) == (own || isAlways))
                    #expect(item()?.state == (own || isAlways ? .on : .off) && (item()?.action == nil) == isAlways)
                    #expect(settings.bool(forKey: "showEvents") == own)
                }
            }
        }
    }
}

/// One credit line stays on the screen while the layers change. It always names the source of the one shown.
@MainActor @Test func theCreditFollowsTheLayer() throws {
    try withLayers(Dictionary(uniqueKeysWithValues: Species.allCases.map { ($0, 240) })) { stores in
        let size = CGSize(width: 1800, height: 1169), layout = Layout(size: size, free: CGRect(origin: .zero, size: size), arrangement: Arrangement(hidden: [.sources]))
        let engine = Engine(stores: stores, show: .salt), credit = CreditLine(pixelsPerPoint: 2, look: Style(), layout: layout)
        @MainActor func check(_ species: Species) {
            credit.update(engine.advance(to: 0), showsPanels: true)
            let words = (credit.sublayers?.first as? CATextLayer)?.string as? String ?? ""
            #expect(engine.species == species && words.hasPrefix(species == .observedRain ? "Satellite estimate: NASA IMERG, NASA GIBS" : "Model: GEOS-FP, NASA Goddard"), "\(species): \(words)")
        }
        engine.paused = true
        check(.salt)
        for show in [Show.observedRain, .rain, .observedRain, .vapor, .clouds, .ozone] {
            engine.show = show
            check(show.species[0])
        }
        engine.choice = Choice(.observedRain, in: .weather)
        check(.observedRain)
        engine.choice = engine.choice(in: .aerosols)
        check(engine.choice.species[0])

        // Taking turns.
        engine.choice = Choice(.turns, in: .weather)
        _ = engine.advance(to: 0)
        engine.paused = false
        var seen: Set<Species> = []
        for i in 1...8 {
            engine.seek(0.9999)
            for time in [Double(i) * 10, Double(i) * 10 + 0.2] {
                let moment = engine.advance(to: time)
                credit.update(moment, showsPanels: false)
                let words = (credit.sublayers?.first as? CATextLayer)?.string as? String ?? ""
                #expect(words.contains("IMERG") == (moment.species == .observedRain), "\(moment.species): \(words)")
                seen.insert(moment.species)
            }
        }
        #expect(seen == [.vapor, .rain, .observedRain, .clouds])
    }
}
