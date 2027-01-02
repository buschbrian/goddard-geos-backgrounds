import Foundation
import Testing
@testable import SeaSaltBackground

/// Settings under a new name and a former one, both a test's own.
private func withNames(_ body: (_ settings: UserDefaults, _ now: String, _ former: String) throws -> Void) throws {
    let now = settingsName(), former = settingsName(), settings = try #require(UserDefaults(suiteName: now))
    defer { [now, former].forEach { settings.removePersistentDomain(forName: $0) } }
    try body(settings, now, former)
}

@Test func settingsOfTheFormerNameAreCopiedOnce() throws {
    try withNames { settings, now, former in
        let old = try #require(UserDefaults(suiteName: former))
        Place.save([Place("Null Island", 0, 0, isHome: true)], in: old)
        Arrangement(hidden: [.chart], text: .large).save(in: old)
        old.set("dust", forKey: "show")
        old.set(false, forKey: "showPlaces")
        old.set(2.0, forKey: "secondsPerDay")
        old.set(350.0, forKey: "NSStatusItem Preferred Position Item-0")
        let before = try #require(old.persistentDomain(forName: former)) as NSDictionary
        // What macOS wrote itself does not count as a choice, and is not written over.
        settings.set(12.0, forKey: "NSStatusItem Preferred Position Item-0")

        FormerName.takeOverSettings(in: settings, named: now, from: former)
        #expect(Place.own(in: settings).map(\.name) == ["Null Island"] && Place.own(in: settings)[0].isHome)
        #expect(Arrangement(in: settings) == Arrangement(hidden: [.chart], text: .large))
        #expect(settings.string(forKey: "show") == "dust" && settings.object(forKey: "showPlaces") as? Bool == false && settings.double(forKey: "secondsPerDay") == 2)
        #expect(settings.double(forKey: "NSStatusItem Preferred Position Item-0") == 12)
        #expect(old.persistentDomain(forName: former) as NSDictionary? == before, "the former settings stay as they were")
        let saved = try #require(UserDefaults(suiteName: now)?.persistentDomain(forName: now))
        #expect(before.allKeys.allSatisfy { saved[$0 as! String] != nil })

        // All put back since, and the former ones changed: neither brings them here again.
        for key in before.allKeys { settings.removeObject(forKey: key as! String) }
        old.set("vapor", forKey: "show")
        FormerName.takeOverSettings(in: settings, named: now, from: former)
        #expect(settings.string(forKey: "show") == nil && Place.own(in: settings).isEmpty)
    }
}

@Test func settingsUnderTheNewNameAreLeftAlone() throws {
    try withNames { settings, now, former in
        FormerName.takeOverSettings(in: settings, named: now, from: former)
        #expect((settings.persistentDomain(forName: now) ?? [:]).isEmpty, "with nothing to copy nothing is written")
        let old = try #require(UserDefaults(suiteName: former))
        old.set("dust", forKey: "show")
        old.set("day", forKey: "theme")
        settings.set("vapor", forKey: "show")
        FormerName.takeOverSettings(in: settings, named: now, from: former)
        #expect(settings.persistentDomain(forName: now) as? [String: String] == ["show": "vapor"])
        #expect(old.persistentDomain(forName: former) as? [String: String] == ["show": "dust", "theme": "day"])
    }
}

@Test func aFormerCopyThatStaysOpenIsTold() throws {
    let told = try #require(FormerName.stillOpen(in: FormerName.now, arguments: []))
    #expect(told.title == "Goddard GEOS Backgrounds is still open")
    #expect(told.text.contains("Quit Goddard GEOS Backgrounds from its menu, then open GEOS Visualization Background again"))
    for job in ["--snapshot", "--icon", "--quit"] { #expect(FormerName.stillOpen(in: FormerName.now, arguments: [job, "x"]) == nil) }
    #expect(FormerName.stillOpen(in: nil, arguments: []) == nil && FormerName.stillOpen(in: FormerName.identifier, arguments: []) == nil)
    #expect(FormerName.stillOpen() == nil, "a test shows no alert")
}

@Test func theBundleHasTheNameItLooksFor() throws {
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let info = try #require(NSDictionary(contentsOf: root.appending(path: "Resources/Info.plist")))
    #expect(info["CFBundleIdentifier"] as? String == FormerName.now && info["CFBundleName"] as? String == "GEOS Visualization Background")
    #expect(FormerName.copies().isEmpty, "a test never finds a running copy")
}
