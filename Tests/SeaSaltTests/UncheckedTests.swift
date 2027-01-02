import AppKit
import Testing
@testable import SeaSaltBackground

private let three: Set<Species> = [.clouds, .ozone, .carbonMonoxide]
@MainActor private func every(_ items: [NSMenuItem]) -> [NSMenuItem] { items.flatMap { [$0] + every($0.submenu?.items ?? []) } }
private func withSettings(_ saved: [String: Any] = [:], _ body: (UserDefaults) throws -> Void) throws {
    let name = settingsName(), settings = try #require(UserDefaults(suiteName: name))
    defer { settings.removePersistentDomain(forName: name) }
    for (key, value) in saved { settings.set(value, forKey: key) }
    try body(settings)
}
private let whole = Dictionary(uniqueKeysWithValues: Species.allCases.map { ($0, 240) })

@Test func theUncheckedLayersAreOffUnlessSet() throws {
    try withSettings { #expect(Offer(in: $0) == Offer(unconfirmed: .off, unchecked: .off) && Choice(in: $0).offer == Offer(in: $0)) }
    // Each switch is its own.
    try withSettings(["uncheckedLayers": true]) { #expect(Offer(in: $0) == Offer(unconfirmed: .off, unchecked: .on)) }
    try withSettings(["unconfirmedSources": true]) { #expect(Offer(in: $0) == Offer(unconfirmed: .on, unchecked: .off)) }
    // As a launch argument gives it.
    try withSettings(["uncheckedLayers": "YES"]) { #expect(Offer(in: $0).unchecked == .on) }
    #expect(Set(Species.allCases.filter { !Unchecked.off.offers($0) }) == three)
    #expect(Show.allCases.filter { !Unchecked.off.offers($0) } == [.clouds, .ozone, .carbonMonoxide])
    #expect(Subject.allCases.filter { !Unchecked.off.offers($0) } == [.gases])
    #expect(Species.allCases.allSatisfy(Unchecked.on.offers) && Show.allCases.allSatisfy(Unchecked.on.offers) && Subject.allCases.allSatisfy(Unchecked.on.offers))
}

/// The numbers of the core are in the browser version too, so they never change.
@Test func theNumbersOfTheLayersStay() {
    #expect(Species.allCases.map { $0.core.rawValue } == [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10])
}

/// Line for line what the app had before the three, with their data on disk.
@MainActor @Test func switchedOffTheMenuIsAsBefore() throws {
    let before: [(Subject, [String])] = [
        (.aerosols, ["Sea salt 1", "Dust 2", "Salt and dust 3", "Carbon aerosols 4", "Sulfate and nitrate 5", "All aerosols 6", "Take Turns 9"]),
        (.weather, ["Water vapor 7", "Rain and snow 8", "Take Turns 9"]),
        (.events, ["Rain and snow 8", "Carbon aerosols 4", "All aerosols 6", "Take Turns 9"]),
        (.everything, ["Sea salt 1", "Dust 2", "Salt and dust 3", "Carbon aerosols 4", "Sulfate and nitrate 5", "All aerosols 6", "Water vapor 7", "Rain and snow 8", "Take Turns 9"]),
    ]
    try withLayers(whole) { stores in
        let engine = Engine(stores: stores, choice: Choice(.salt, unconfirmed: .off, unchecked: .off))
        // An app without the three, as it makes its own folders.
        let without = Engine(stores: stores.filter { !three.contains($0.species) }, choice: Choice(.salt, unconfirmed: .off, unchecked: .off))
        for (subject, layers) in before {
            engine.choice = engine.choice(in: subject)
            without.choice = without.choice(in: subject)
            let all = every(MenuContents(engine: engine).items())
            #expect(all.filter { $0.action == #selector(App.setSubject) }.map(\.title) == ["Aerosols", "Weather", "Events", "All Layers"])
            #expect(all.filter { $0.action == #selector(App.setShow) && !$0.title.hasPrefix("Next") }.map { "\($0.title) \($0.keyEquivalent)" } == layers, "\(subject)")
            func said(_ items: [NSMenuItem]) -> [String] { items.map { "\($0.title)|\($0.keyEquivalent)|\($0.tag)|\($0.state.rawValue)|\($0.toolTip ?? "")|\($0.accessibilityLabel() ?? "")|\(String(describing: $0.action))" } }
            #expect(said(all) == said(every(MenuContents(engine: without).items())))
            let words = said(all).joined(separator: "\n").lowercased()
            for word in ["cloud", "ozone", "monoxide", "gases", "checked against"] { #expect(!words.contains(word), "\(subject): \(word)") }
        }
    }
}

@MainActor @Test func switchedOnTheMenuHasTheThreeAndSaysTheyAreUnchecked() throws {
    try withLayers(whole) { stores in
        let engine = Engine(stores: stores, choice: Choice(.clouds, unconfirmed: .off, unchecked: .on))
        #expect(engine.choice.subject == .weather && engine.choice.shows == [.vapor, .rain, .clouds, .turns])
        #expect(every(MenuContents(engine: engine).items()).filter { $0.action == #selector(App.setSubject) }.map(\.title) == ["Aerosols", "Weather", "Gases", "Events", "All Layers"])
        for subject in [Subject.weather, .gases, .everything] {
            engine.choice = engine.choice(in: subject)
            for row in every(MenuContents(engine: engine).items()) where row.action == #selector(App.setShow) && !row.title.hasPrefix("Next") {
                let isNew = Show.allCases[row.tag].species.contains { three.contains($0) }
                #expect(row.toolTip?.contains("Not yet checked against NASA's fields, and its color scale is an estimate") == isNew, "\(row.title)")
            }
        }
    }
}

@MainActor @Test(arguments: [Unconfirmed.off, .on], [Unchecked.off, .on]) func keysAndTurnsKeepToTheOffer(unconfirmed: Unconfirmed, unchecked: Unchecked) throws {
    try withLayers(whole) { stores in
        let offer = Offer(unconfirmed: unconfirmed, unchecked: unchecked), engine = Engine(stores: stores, choice: Choice(.salt, offer: offer)), contents = MenuContents(engine: engine)
        let offered = Species.allCases.filter { (unchecked == .on || !three.contains($0)) && (unconfirmed == .on || $0 != .observedRain) }
        var seen: Set<Species> = []
        for _ in Subject.allCases {
            engine.choice = engine.choice(in: try #require(contents.nextSubject))
            for _ in Show.allCases { engine.show = try #require(contents.next); seen.formUnion(engine.choice.species) }
            seen.formUnion(engine.others)
        }
        #expect(seen == Set(offered))
        engine.choice = Choice(.turns, in: .everything, offer: offer)
        #expect(engine.choice.species == offered)
    }
}

/// Saved while they were on.
@MainActor @Test func aSavedUncheckedLayerFallsBack() throws {
    let cases: [(saved: [String: Any], subject: Subject, show: Show)] = [
        (["show": "clouds"], .weather, .vapor),
        (["show": "clouds", "subject": "everything", "lastShows": ["everything": "clouds"]], .everything, .salt),
        (["show": "ozone", "subject": "gases", "lastShows": ["gases": "ozone", "weather": "clouds"]], .aerosols, .salt),
        (["show": "turns", "subject": "gases", "lastShows": ["gases": "turns"]], .aerosols, .salt),
        (["show": "rain", "subject": "weather", "lastShows": ["weather": "rain", "gases": "ozone"]], .weather, .rain),
    ]
    for (saved, subject, show) in cases { try withSettings(saved) { settings in
        let choice = Choice(in: settings)
        #expect(choice.subject == subject && choice.show == show && choice.last[.gases] == nil && three.isDisjoint(with: choice.species), "\(saved)")
        for one in Subject.allCases {
            let other = Choice(one.shows[0], in: one, last: choice.last, offer: choice.offer)
            #expect(three.isDisjoint(with: other.species) && other.subject != .gases)
        }
        settings.set(true, forKey: "uncheckedLayers")
        #expect(Choice(in: settings).show.rawValue == saved["show"] as? String, "nothing saved is lost")
    } }
}

@MainActor @Test func aboutNamesTheThreeOnlyWhenOn() {
    for unconfirmed in [Unconfirmed.off, .on] {
        let off = About.text(unconfirmed, unchecked: .off).string, on = About.text(unconfirmed, unchecked: .on).string
        for word in ["CLDTOT", "TO3", "COCL", "tavg1_2d_rad_Nx", "tavg3_2d_chm_Nx", "carbon monoxide", "Dobson", "Weather, Gases", "clouds use", "not yet checked"] {
            #expect(!off.localizedCaseInsensitiveContains(word), "\(word)")
            #expect(on.localizedCaseInsensitiveContains(word), "\(word)")
        }
        #expect(on.contains("have not yet been checked against NASA's fields, and their color scales are estimates"))
        for text in [off, on] { #expect(!text.contains("  ") && !text.contains("**") && !text.contains(",,") && !text.contains("..")) }
    }
    let off = About.text(.off, unchecked: .off).string
    for fact in ["Aerosols, Weather, Events or All Layers", "any layer but water vapor after", "70 kg/m² for vapor and 30 mm/h for rain and snow. Above", "40 kg/m² for water vapor or 1 mm/h for rain and snow), and the maximum with its place. They describe",
                 "Water vapor is a value at one moment, so it has one time.", "Optical depth is for the whole column"] { #expect(off.contains(fact), "\(fact)") }
}

/// A picture is refused, with the same list of names as before, unless the switch is on for that run.
@MainActor @Test func aStillOfTheThreeNeedsTheSwitch() {
    let before = "Layers: salt, dust, together, carbon, sulfate-nitrate, all-aerosols, vapor, rain, observed-rain"
    func refusal(_ more: [String]) -> String {
        do { try snapshot(["/nowhere.png"] + more); return "" } catch { return String(describing: error) }
    }
    for layer in ["clouds", "ozone", "carbon-monoxide", "none"] {
        #expect(refusal(["--layer", layer]) == before && refusal(["--layer", layer, "-uncheckedLayers", "NO"]) == before)
    }
    for layer in ["clouds", "ozone", "carbon-monoxide"] { #expect(refusal(["--layer", layer, "-uncheckedLayers", "YES"]).hasPrefix("Usage: --snapshot")) }
    #expect(refusal(["--layer", "none", "-uncheckedLayers", "YES"]) == before + ", clouds, ozone, carbon-monoxide")
}
