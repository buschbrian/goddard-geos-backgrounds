import Foundation

/// Whether two sources with open questions are offered: the rain of NASA's GIBS and the positions of its Satellite Situation Center.
/// Off, they are in no list and nothing is asked of either. The README says what is open, under "Switched off for now".
/// To offer them to everyone, make init(in:) give .on.
enum Unconfirmed {
    case off, on

    /// Read once, at launch. Everything else takes it from the engine's choice.
    init(in settings: UserDefaults) { self = settings.bool(forKey: "unconfirmedSources") ? .on : .off }

    func offers(_ species: Species) -> Bool { self == .on || species != .observedRain }
    func offers(_ overlay: Overlay) -> Bool { self == .on || overlay != .satellites }
    func offers(_ show: Show) -> Bool { show.species.allSatisfy(offers) }
    func offers(_ subject: Subject) -> Bool { subject.overlays.allSatisfy(offers) }
}
