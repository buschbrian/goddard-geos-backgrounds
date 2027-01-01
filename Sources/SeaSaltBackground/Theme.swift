import AppKit
import SaltCore

/// One sRGB channel to linear light, and back.
func toLinear(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
func toSRGB(_ c: Float) -> Float { c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055 }

/// The colors of everything but the data's hue: the page behind the globe, the ink of the text, and which look the globe has.
enum Theme: String, CaseIterable, Sendable {
    case night, dusk, day

    fileprivate var look: SaltLook { self == .day ? SALT_LOOK_DAY : SALT_LOOK_NIGHT }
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
    /// The name of a person's home city: warm and light at night, warm and deep by day, so it reads over any layer's color.
    var home: CGColor { self == .day ? CGColor(srgbRed: 0.72, green: 0.16, blue: 0.04, alpha: 1) : CGColor(srgbRed: 1, green: 0.80, blue: 0.28, alpha: 1) }
    /// How every scale reads.
    var more: String { self == .day ? "Darker means more" : "Brighter means more" }
    /// Thin rules, tracks and borders.
    func rule(_ alpha: CGFloat) -> CGColor {
        self == .day ? CGColor(srgbRed: 0.10, green: 0.20, blue: 0.38, alpha: alpha) : CGColor(srgbRed: 0.7, green: 0.85, blue: 1, alpha: alpha)
    }
    /// The globe's open ocean as the shader lights it, which the color bars are drawn over.
    var ocean: [Float] { self == .day ? [0.80, 0.89, 0.93] : [0.04, 0.05, 0.11] }
}

enum Palette: String, CaseIterable, Sendable {
    case byLayer, neon, aurora, ember, soft

    var name: String {
        switch self {
        case .byLayer: "By Layer"
        case .neon: "Neon"
        case .aurora: "Aurora"
        case .ember: "Ember"
        case .soft: "Soft"
        }
    }
    var core: SaltPalette {
        switch self {
        case .byLayer: SALT_PALETTE_BY_LAYER
        case .neon: SALT_PALETTE_NEON
        case .aurora: SALT_PALETTE_AURORA
        case .ember: SALT_PALETTE_EMBER
        case .soft: SALT_PALETTE_SOFT
        }
    }
    /// Two layers at once need a hue each.
    var tellsLayersApart: Bool { self != .aurora && self != .ember }
}

enum Globe: String, CaseIterable, Sendable {
    case lights, dark, outlines

    var name: String {
        switch self {
        case .lights: "City Lights"
        case .dark: "Dark Land"
        case .outlines: "Outlines"
        }
    }
    /// The Day globe is a sunlit one, so it has no lights to show.
    func name(in theme: Theme) -> String {
        guard theme == .day else { return name }
        return switch self {
        case .lights: "City Lights (Night and Dusk only)"
        case .dark: "Plain Land"
        case .outlines: name
        }
    }
    var core: SaltGlobe {
        switch self {
        case .lights: SALT_GLOBE_LIGHTS
        case .dark: SALT_GLOBE_DARK
        case .outlines: SALT_GLOBE_OUTLINES
        }
    }
}

/// Where the globe is seen from.
enum Tilt: String, CaseIterable, Sendable {
    case arctic, north, equator, south, antarctic

    var name: String {
        switch self {
        case .arctic: "From the Arctic"
        case .north: "From the North"
        case .equator: "From the Equator"
        case .south: "From the South"
        case .antarctic: "From the Antarctic"
        }
    }
    var latitude: Float {
        switch self {
        case .arctic: 65
        case .north: 30
        case .equator: 0
        case .south: -14
        case .antarctic: -65
        }
    }

    /// This view if a city that far north shows well in it, or the one that faces it most. Names fade near the edge of the globe.
    func showing(latitude: Double) -> Tilt {
        func away(_ tilt: Tilt) -> Double { abs(Double(tilt.latitude) - latitude) }
        return away(self) <= 35 ? self : Self.allCases.min { away($0) < away($1) }!
    }
}

/// Everything about the look that a person can choose.
struct Style: Equatable, Sendable {
    var theme = Theme.night, palette = Palette.byLayer, globe = Globe.lights, tilt = Tilt.south

    var showsLights: Bool { theme != .day && globe == .lights }

    func core(layers: Int) -> SaltStyle {
        SaltStyle(look: theme.look, palette: (layers > 1 && !palette.tellsLayersApart ? .byLayer : palette).core)
    }
}

/// How satellites look on the globe, all of it here: another shape and another ink than the white of cities and the amber of the home.
struct SatelliteStyle {
    let ink: CGColor
    /// The font of a name, and of the one in the spotlight.
    let font = NSFont.systemFont(ofSize: 12, weight: .medium), strongFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    /// Half the width of a mark, of the one in the spotlight, and the width of its line.
    static let half: CGFloat = 5.5, strongHalf: CGFloat = 7, line: CGFloat = 1.5

    init(_ theme: Theme) {
        ink = theme == .day ? CGColor(srgbRed: 0, green: 0.33, blue: 0.40, alpha: 1) : CGColor(srgbRed: 0.42, green: 0.89, blue: 1, alpha: 1)
    }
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
