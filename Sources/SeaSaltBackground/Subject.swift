import Foundation

/// Drawn over any layer. A person can switch it on under On the Globe, and a subject can have it always on.
/// A new one needs its case and line here, and its store and case at App.source(of:).
enum Overlay: String, CaseIterable {
    case events, satellites

    private var facts: (name: String, key: String, setting: String) {
        switch self {
        case .events: ("Storms and Wildfires", "v", "showEvents")
        case .satellites: ("Satellites", "o", "showSatellites")
        }
    }
    var name: String { facts.name }
    /// With Command, in the menu.
    var key: String { facts.key }

    /// The person's own switches. A subject never changes them.
    static func chosen(in settings: UserDefaults) -> Set<Overlay> { Set(allCases.filter { settings.bool(forKey: $0.facts.setting) }) }
    func toggle(in settings: UserDefaults) { settings.set(!settings.bool(forKey: facts.setting), forKey: facts.setting) }
}

/// Gets what an overlay shows, and asks for it only while the overlay is on.
@MainActor protocol OverlayStore: AnyObject {
    var onChange: () -> Void { get set }
    func run(_ on: Bool)
}

/// Keeps the overlays as the switches and the subject want them.
@MainActor
final class OverlayRunner {
    struct Source {
        let store: any OverlayStore
        /// On every wallpaper. False hides it.
        let draw: (Bool) -> Void
        /// On, but with nothing to show now.
        let isEmpty: () -> Bool
    }

    private let isOn: (Overlay) -> Bool, source: (Overlay) -> Source
    private var running: Set<Overlay> = []

    init(isOn: @escaping (Overlay) -> Bool, source: @escaping (Overlay) -> Source) {
        (self.isOn, self.source) = (isOn, source)
        for one in Overlay.allCases { source(one).store.onChange = { [weak self] in self?.draw(one) } }
    }

    /// At launch, in another subject and after a switch. One that stays on keeps the request it may have under way.
    func match() {
        for one in Overlay.allCases where isOn(one) != running.contains(one) {
            running.formSymmetricDifference([one])
            source(one).store.run(isOn(one))
        }
        draw()
    }
    /// Also for windows that are new.
    func draw() { Overlay.allCases.forEach(draw) }
    private func draw(_ overlay: Overlay) { source(overlay).draw(isOn(overlay)) }

    var empty: Set<Overlay> { Set(Overlay.allCases.filter { source($0).isEmpty() }) }
}

/// What the wallpaper is about: some layers, and what is always drawn over them. Theme is the word for Night, Dusk and Day.
/// A new one needs only its case and line here.
enum Subject: String, CaseIterable {
    // In the order of the menu. The last has every layer in turn, as the app did before there were subjects.
    case aerosols, weather, events, satellites, everything

    private var facts: (name: String, layers: [Show], overlays: Set<Overlay>) {
        switch self {
        case .aerosols: ("Aerosols", [.salt, .dust, .together, .carbon, .sulfateNitrate, .allAerosols], [])
        case .weather: ("Weather", [.vapor, .rain, .observedRain], [])
        case .events: ("Events", [.rain, .carbon, .allAerosols], [.events])
        case .satellites: ("Satellites", [.allAerosols, .vapor], [.satellites])
        case .everything: ("All Layers", Show.allCases.filter { $0 != .turns }, [])
        }
    }
    var name: String { facts.name }
    /// What can be chosen, in the order of the menu.
    var shows: [Show] { facts.layers + [.turns] }
    /// Always on here, whatever the person's own switches say.
    var overlays: Set<Overlay> { facts.overlays }
    func draws(_ overlay: Overlay, chosen: Set<Overlay>) -> Bool { overlays.union(chosen).contains(overlay) }

    /// Taking turns goes through the subject's layers one at a time, in the order of Species.
    func species(of show: Show) -> [Species] {
        show == .turns ? Species.allCases.filter { one in facts.layers.contains { $0.species.contains(one) } } : show.species
    }

    /// Where a choice belongs that was made without a subject. Taking turns then went through every layer.
    static func holding(_ show: Show) -> Subject { show == .turns ? .everything : allCases.first { $0.shows.contains(show) } ?? .everything }
}

/// The subject, and what each subject showed last.
struct Choice: Equatable {
    private(set) var subject: Subject
    private(set) var last: [Subject: Show]
    let unconfirmed: Unconfirmed
    var show: Show { last[subject]! }
    var species: [Species] { species(of: show) }

    /// What the subject offers, in the order of the menu.
    var shows: [Show] { subject.shows.filter(unconfirmed.offers) }
    func species(of show: Show) -> [Species] { subject.species(of: show).filter(unconfirmed.offers) }
    func draws(_ overlay: Overlay, chosen: Set<Overlay>) -> Bool { unconfirmed.offers(overlay) && subject.draws(overlay, chosen: chosen) }

    /// Without a subject, or with one that does not have it, the layer brings its own. A subject that is not offered gives way to sea salt,
    /// and a layer that is not offered to the first of its subject.
    init(_ show: Show, in subject: Subject? = nil, last: [Subject: Show] = [:], unconfirmed: Unconfirmed) {
        let home = subject.flatMap { $0.shows.contains(show) ? $0 : nil } ?? .holding(show), isOffered = unconfirmed.offers(home)
        self.unconfirmed = unconfirmed
        self.subject = isOffered ? home : .aerosols
        self.last = last.filter { $0.shows.contains($1) && unconfirmed.offers($0) && unconfirmed.offers($1) }
        self.last[self.subject] = !isOffered ? .salt : unconfirmed.offers(show) ? show : home.shows.first(where: unconfirmed.offers)!
    }

    /// "show" is older than the subjects, so a choice saved before them is read the same way. So is one that an older version
    /// saved since: the subject counts only while the layer is still the one saved with it.
    init(in settings: UserDefaults) {
        let last = (settings.dictionary(forKey: "lastShows") ?? [:]).compactMap { name, show in
            Subject(rawValue: name).flatMap { subject in (show as? String).flatMap(Show.init).map { (subject, $0) } }
        }
        let saved = Dictionary(uniqueKeysWithValues: last), show = settings.string(forKey: "show").flatMap(Show.init) ?? .salt
        self.init(show, in: settings.string(forKey: "subject").flatMap(Subject.init).flatMap { saved[$0] == show ? $0 : nil }, last: saved, unconfirmed: Unconfirmed(in: settings))
    }
    func save(in settings: UserDefaults) {
        settings.set(show.rawValue, forKey: "show")
        settings.set(subject.rawValue, forKey: "subject")
        settings.set(Dictionary(uniqueKeysWithValues: last.map { ($0.rawValue, $1.rawValue) }), forKey: "lastShows")
    }
}
