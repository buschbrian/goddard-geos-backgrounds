import AppKit
import SaltCore

/// The colors of everything but the data's hue: the page behind the globe, the ink of the text, and which look the globe has.
enum Theme: String, CaseIterable, Sendable {
    case night, dusk, day

    var look: SaltLook { self == .day ? SALT_LOOK_DAY : SALT_LOOK_NIGHT }
    /// sRGB, behind the globe.
    var page: (Float, Float, Float) {
        switch self {
        case .night: (0, 0, 0)
        case .dusk: (0.030, 0.062, 0.150)
        case .day: (0.985, 0.968, 0.930)
        }
    }
    var pageColor: CGColor { CGColor(srgbRed: CGFloat(page.0), green: CGFloat(page.1), blue: CGFloat(page.2), alpha: 1) }

    /// Text. On a light page faint ink needs to be a little stronger to read as well.
    func ink(_ alpha: CGFloat) -> CGColor {
        self == .day ? CGColor(srgbRed: 0.07, green: 0.13, blue: 0.27, alpha: min(alpha + 0.08, 1)) : CGColor(srgbRed: 0.90, green: 0.95, blue: 1, alpha: alpha)
    }
    /// Thin rules, tracks and borders.
    func rule(_ alpha: CGFloat) -> CGColor {
        self == .day ? CGColor(srgbRed: 0.10, green: 0.20, blue: 0.38, alpha: alpha) : CGColor(srgbRed: 0.7, green: 0.85, blue: 1, alpha: alpha)
    }
    /// The globe's open ocean as the shader lights it, which the color bars are drawn over.
    var ocean: [Float] { self == .day ? [0.80, 0.89, 0.93] : [0.04, 0.05, 0.11] }
}

/// The choice in the menu.
enum ThemeChoice: String, CaseIterable {
    case night, dusk, day, mac

    var name: String {
        switch self {
        case .night: "Night"
        case .dusk: "Dusk"
        case .day: "Day"
        case .mac: "Match the Mac"
        }
    }
    @MainActor var theme: Theme {
        Theme(rawValue: rawValue) ?? (NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua ? .day : .night)
    }
}
