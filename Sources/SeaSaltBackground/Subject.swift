import Foundation

/// Drawn over any layer. A person can switch it on under On the Globe, and a subject can have it always on.
/// A new one needs its case and line here, and what draws it in App.matchOverlays.
enum Overlay: String, CaseIterable {
    case events

    private var facts: (name: String, key: String, setting: String) {
        switch self {
        case .events: ("Storms and Wildfires", "v", "showEvents")
        }
    }
    var name: String { facts.name }
    /// With Command, in the menu.
    var key: String { facts.key }

    /// The person's own switches. A subject never changes them.
    static func chosen(in settings: UserDefaults) -> Set<Overlay> { Set(allCases.filter { settings.bool(forKey: $0.facts.setting) }) }
    func toggle(in settings: UserDefaults) { settings.set(!settings.bool(forKey: facts.setting), forKey: facts.setting) }
}

/// What the wallpaper is about: some layers, and what is always drawn over them. Theme is the word for Night, Dusk and Day.
/// A new one needs only its case and line here.
enum Subject: String, CaseIterable {
    // In the order of the menu. The last has every layer in turn, as the app did before there were subjects.
    case aerosols, weather, events, everything

    private var facts: (name: String, layers: [Show], overlays: Set<Overlay>) {
        switch self {
        case .aerosols: ("Aerosols", [.salt, .dust, .together, .carbon, .sulfateNitrate, .allAerosols], [])
        case .weather: ("Weather", [.vapor, .rain, .observedRain], [])
        case .events: ("Events", [.rain, .carbon, .allAerosols], [.events])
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
    var show: Show { last[subject]! }
    var species: [Species] { subject.species(of: show) }

    /// Without a subject, or with one that does not have it, the layer brings its own.
    init(_ show: Show, in subject: Subject? = nil, last: [Subject: Show] = [:]) {
        self.subject = subject.flatMap { $0.shows.contains(show) ? $0 : nil } ?? .holding(show)
        self.last = last.filter { $0.shows.contains($1) }
        self.last[self.subject] = show
    }

    /// "show" is older than the subjects, so a choice saved before them is read the same way.
    init(in settings: UserDefaults) {
        let last = (settings.dictionary(forKey: "lastShows") ?? [:]).compactMap { name, show in
            Subject(rawValue: name).flatMap { subject in (show as? String).flatMap(Show.init).map { (subject, $0) } }
        }
        self.init(settings.string(forKey: "show").flatMap(Show.init) ?? .salt, in: settings.string(forKey: "subject").flatMap(Subject.init), last: Dictionary(uniqueKeysWithValues: last))
    }
    func save(in settings: UserDefaults) {
        settings.set(show.rawValue, forKey: "show")
        settings.set(subject.rawValue, forKey: "subject")
        settings.set(Dictionary(uniqueKeysWithValues: last.map { ($0.rawValue, $1.rawValue) }), forKey: "lastShows")
    }
}
