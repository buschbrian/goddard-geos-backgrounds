import Foundation

/// Whether three layers are offered that nobody has seen with NASA's fields yet: NASA's server refused this network before one came.
/// Off, they are in no list and nothing is asked for them. The README says more, under "Not yet checked".
enum Unchecked {
    case off, on

    static let key = "uncheckedLayers"
    static let layers: Set<Species> = [.clouds, .ozone, .carbonMonoxide]

    /// Read once, at launch, like the other switch.
    init(in settings: UserDefaults) { self = settings.bool(forKey: Self.key) ? .on : .off }

    func offers(_ species: Species) -> Bool { self == .on || species.isChecked }
    func offers(_ show: Show) -> Bool { show.species.allSatisfy(offers) }
    /// A subject with no other layers goes with them.
    func offers(_ subject: Subject) -> Bool { subject.shows.contains { $0 != .turns && offers($0) } }
}

extension Species {
    var isChecked: Bool { !Unchecked.layers.contains(self) }
    /// Under the name, and with the color scale.
    static let uncheckedName = "Not yet checked against NASA's fields", uncheckedScale = "Not yet checked: scale is an estimate"
    /// The same in the one line there is for how the colors read, where the title, when it is there, says the first half. Where they start is the lowest number of the scale.
    func shortNote(_ theme: Theme, isWide: Bool) -> String { isChecked ? Species.words([self], theme).note : "\(theme.more), scale estimated" + (isWide ? ", unchecked" : "") }
}

/// What the app offers, after both switches. Every list and every request goes by this.
struct Offer: Equatable {
    let unconfirmed: Unconfirmed, unchecked: Unchecked

    init(unconfirmed: Unconfirmed, unchecked: Unchecked) { (self.unconfirmed, self.unchecked) = (unconfirmed, unchecked) }
    init(in settings: UserDefaults) { self.init(unconfirmed: Unconfirmed(in: settings), unchecked: Unchecked(in: settings)) }

    func includes(_ species: Species) -> Bool { unconfirmed.offers(species) && unchecked.offers(species) }
    func includes(_ show: Show) -> Bool { unconfirmed.offers(show) && unchecked.offers(show) }
    func includes(_ subject: Subject) -> Bool { unconfirmed.offers(subject) && unchecked.offers(subject) }
    func includes(_ overlay: Overlay) -> Bool { unconfirmed.offers(overlay) }
}
