import CoreGraphics
import Foundation
import SaltCore

/// One kind of field and the words that go with it. Its variable, scale and colors are in Layers.cpp.
enum Species: String, CaseIterable, Sendable {
    case salt, dust, vapor, carbon, sulfateNitrate = "sulfate-nitrate", allAerosols = "all-aerosols", rain

    var core: SaltLayer {
        switch self {
        case .salt: SALT_LAYER_SEA_SALT
        case .dust: SALT_LAYER_DUST
        case .vapor: SALT_LAYER_WATER_VAPOR
        case .carbon: SALT_LAYER_CARBON
        case .sulfateNitrate: SALT_LAYER_SULFATE_NITRATE
        case .allAerosols: SALT_LAYER_ALL_AEROSOLS
        case .rain: SALT_LAYER_RAIN
        }
    }
    var variable: String { String(cString: salt_layer_variable(core)) }
    var top: Float { salt_layer_top(core) }
    var bottom: Float { salt_layer_bottom(core) }

    var collection: String { self == .vapor ? "inst3_2d_asm_Nx" : self == .rain ? "tavg3_2d_smp_Nx" : "tavg3_2d_aer_Nx" }
    /// Seconds after 00:00 UTC of the first field each day: the middle of a 3-hour average, or an instant.
    var timeOffset: Int { self == .vapor ? 0 : 5_400 }

    /// The forecast code follows the clock of the 3-hour averages.
    var hasForecast: Bool { self != .vapor }

    /// Salt keeps the folder it had before there were other layers.
    var folderName: String { self == .salt ? "fields" : rawValue }
    /// Not "smoke": organic carbon also comes from plants and pollution. Not "pollution": sulfate also comes from volcanoes and the sea.
    var name: String {
        switch self {
        case .salt: "Sea salt"
        case .dust: "Dust"
        case .vapor: "Water vapor"
        case .carbon: "Carbon aerosols"
        case .sulfateNitrate: "Sulfate and nitrate"
        case .allAerosols: "All aerosols"
        case .rain: "Rain and snow"
        }
    }
    /// What the picture shows, in everyday words.
    var plain: String {
        switch self {
        case .salt: "Sea spray in the air"
        case .dust: "Dust carried in the air"
        case .vapor: "The invisible water in the air"
        case .carbon: "Smoke, soot and other carbon particles"
        case .sulfateNitrate: "Haze from people and from nature"
        case .allAerosols: "All the particles in the air"
        case .rain: "Rain and snow reaching the ground"
        }
    }
    /// What the legend measures, the same wherever it stands, and where its colors start.
    var legend: (measure: String, note: String) {
        switch self {
        case .vapor: ("kg of water above each m²", "Clear below \(String(format: "%g", bottom))")
        case .rain: ("mm of water per hour", "Clear below \(String(format: "%g", bottom))")
        default: ("Optical depth: dimming of light", "")
        }
    }
    /// Dataset Details: the codes and terms that About the Data explains. No more than seven rows of one line each.
    static func details(_ species: [Species], hasForecast: Bool) -> [(name: String, value: String)] {
        let first = species[0], codes = species.flatMap { $0.variable.uppercased().split(separator: ",") }
        let isAerosol = first != .vapor && first != .rain, kind = first == .rain ? "total precipitation" : first == .vapor ? "total water vapor" : ""
        let scale = species.count > 1 ? "Cube root, 0 to \(String(format: "%g", sharedTop))"
            : (first == .vapor ? "Linear" : first == .rain ? "Logarithmic" : "Square root") + String(format: ", %g to %g", first.bottom, first.top)
        return [("Collection", first.collection + ", \(FieldWindow.count)" + (hasForecast ? " + \(FieldWindow.forecastCount)" : "") + " fields"),
                ("Variable", codes.joined(separator: species.count > 1 ? ", " : "+") + (kind.isEmpty ? "" : ", " + kind)),
                isAerosol ? ("Wavelength", "550 nm") : ("Weather", "Hybrid 4D-EnVar assimilation"),
                ("Scale", scale),
                ("Grid", "0.3125° × 0.25°  (1152 × 721)"),
                ("Model", isAerosol ? "GEOS-FP, 4D-EnVar, GOCART-2G" : "GEOS-FP, ~12.5 km"),
                ("Numbers", "Area-weighted")]
    }
    /// What observations do to this layer, and what is this app's own.
    var method: [String] {
        let observed = switch self {
        case .rain: "Rain and snow are simulated, not observed"
        case .vapor: "Observations correct the model's weather"
        case .allAerosols: "Observations correct this total"
        default: "Observations correct only the total of all particles"
        }
        return [observed, Self.motion, Self.computed]
    }
    /// Said once on every screen with any words beside the globe, whichever panels are off.
    static let honesty = "A NASA model, not a measurement", motion = "This app estimates motion between 3-hour steps", computed = "Numbers calculated by this app",
               forecast = "Dashed: experimental forecast, for research"
    /// Statistics count the share of the globe above this.
    var shareLevel: Float { self == .vapor ? 40 : self == .rain ? 1 : 0.1 }
    var shareUnit: String { self == .vapor ? " kg/m²" : self == .rain ? " mm/h" : "" }
    func mean(_ value: Float) -> String { String(format: self == .vapor ? "%.2f" : self == .rain ? "%.3f" : "%.4f", value) }
    /// Not finer than half precision, in which the fields are kept: steps of 0.001 from 1, and of an eighth from 128.
    func peak(_ value: Float) -> String { String(format: self == .vapor || self == .rain ? (value < 100 ? "%.1f" : "%.0f") : value < 1 ? "%.3f" : "%.2f", value) }
    /// One place's value, often far below the strongest. What would round to nothing says so.
    func here(_ value: Float) -> String {
        let least: Float = self == .rain ? 0.01 : 0.001
        if self != .vapor, value > 0, value < least { return "<\(least)" }
        return self == .rain && value < 10 ? String(format: "%.2f", value) : peak(value)
    }
    /// Where on its scale a layer takes the color of its name and numbers. Rain is seldom near its top, so those match the blue on the globe.
    var accent: Float { self == .rain ? 0.55 : 0.85 }
    /// The layer's own scale color, for lines and marks.
    func color(at position: Float, alpha: CGFloat, in style: SaltStyle) -> CGColor {
        var c = [Float](repeating: 0, count: 4)
        salt_color(style, core, salt_scale_value(core, position), &c)
        return CGColor(srgbRed: CGFloat(c[0]), green: CGFloat(c[1]), blue: CGFloat(c[2]), alpha: alpha)
    }

    var ticks: [Float] {
        switch self {
        case .salt: [0, 0.01, 0.025, 0.05, 0.1, 0.15, 0.25]
        case .dust, .carbon: [0, 0.05, 0.1, 0.2, 0.4, 0.6, 1]
        case .vapor: [15, 30, 40, 50, 60, 70]
        case .sulfateNitrate: [0, 0.05, 0.1, 0.2, 0.4, 0.75]
        case .allAerosols: [0, 0.1, 0.25, 0.5, 1, 1.5]
        case .rain: [0.03, 0.1, 0.3, 1, 3, 10, 30]
        }
    }

    /// One scale for salt and dust side by side, so equal position means equal optical depth.
    /// A cube root keeps faint salt visible beside dust. In the 17 days to 31 Dec 2026, 0.02% of the globe's dust and almost no salt was stronger than this.
    static let sharedTop: Float = 1
    /// The plain line and the legend's note. How the colors read is in the first, or in the second where a long line leaves no room.
    static func words(_ species: [Species], _ theme: Theme) -> (plain: String, note: String) {
        let plain = species.count > 1 ? sharedPlain : species[0].plain, note = species[0].legend.note, isShort = plain.count <= 30
        return (isShort ? "\(plain). \(theme.more)" : plain, isShort ? note : theme.more + (note.isEmpty ? "" : ", " + note.lowercased()))
    }
    static let sharedPlain = "Sea spray and dust aloft"
    static let sharedTicks: [Float] = [0, 0.01, 0.1, 0.2, 0.5, 1]
}

/// What the desktop shows. Taking turns goes through the layers of the subject and changes at the end of each loop.
enum Show: String, CaseIterable {
    // In the order of the menu: particles in the air, then water, then all of them.
    case salt, dust, together, carbon, sulfateNitrate = "sulfate-nitrate", allAerosols = "all-aerosols", vapor, rain, turns

    /// None for taking turns, because only the subject knows them: see Subject.species(of:).
    var species: [Species] {
        switch self {
        case .together: [.salt, .dust]
        case .turns: []
        default: [Species(rawValue: rawValue)!]
        }
    }
    var name: String {
        switch self { case .turns: "Take Turns"; case .together: "Salt and dust"; default: species[0].name }
    }
    /// With Command, in every subject that has it. A key never changes its meaning, so a new layer gets one that is free, or none.
    var key: String {
        switch self {
        case .salt: "1"
        case .dust: "2"
        case .together: "3"
        case .carbon: "4"
        case .sulfateNitrate: "5"
        case .allAerosols: "6"
        case .vapor: "7"
        case .rain: "8"
        case .turns: "9"
        }
    }
}
