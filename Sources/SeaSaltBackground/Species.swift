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
    var title: String {
        switch self {
        case .vapor: "Total water vapor in the air column (kg/m²)"
        case .sulfateNitrate: "Sulfate + nitrate optical depth (dimensionless)"
        case .allAerosols: "Total aerosol optical depth (dimensionless)"
        case .rain: "Rain and snow (mm per hour)"
        case .carbon: "Carbon aerosol optical depth (dimensionless)"
        default: "\(name) aerosol optical depth (dimensionless)"
        }
    }
    var scaleNote: String {
        switch self {
        case .vapor: "Fixed linear scale, clear below \(String(format: "%g", bottom)) kg/m²"
        case .rain: "Fixed logarithmic scale, clear below \(String(format: "%g", bottom)) mm/h"
        default: "Fixed square-root scale, optical depth at 550 nm"
        }
    }
    /// What the legend beside the globe measures, and its kind of scale.
    var legend: (measure: String, note: String) {
        switch self {
        case .vapor: ("kg per m²", "Linear scale, clear below \(String(format: "%g", bottom))")
        case .rain: ("mm per hour", "Log scale, clear below \(String(format: "%g", bottom))")
        default: ("Optical depth at 550 nm", "Square-root scale")
        }
    }
    /// The variable, wavelength or units, and cadence lines of the data panel.
    var variableNote: String {
        let parts = variable.uppercased().split(separator: ",")
        if parts.count > 1 { return parts.joined(separator: " + ") }
        if self == .rain { return "\(parts[0]), total precipitation" }
        return "\(parts[0]), " + (self == .vapor ? "total water vapor" : self == .allAerosols ? "total optical depth" : "\(name.lowercased()) optical depth")
    }
    var measure: (label: String, value: String) {
        switch self {
        case .vapor: ("Units", "kg/m² of air column")
        case .rain: ("Units", "mm of water per hour")
        default: ("Wavelength", "550 nm")
        }
    }
    var cadence: String { self == .vapor ? "3-hourly instants" : "3-hourly time averages" }
    var method: [String] {
        if self == .rain { return ["Weather: hybrid 4D-EnVar data assimilation", "Rain and snow are made by the model", "Model grid ~12.5 km"] }
        let assimilated = switch self {
        case .allAerosols: "Assimilates observations of this total"
        default: "Only total aerosol optical depth is assimilated"
        }
        return ["Weather: hybrid 4D-EnVar data assimilation"] + (self == .vapor
            ? ["Inputs include radiosondes and satellite radiances", "Model grid ~12.5 km"]
            : ["Aerosols: GOCART-2G, ~12.5 km model grid", assimilated])
    }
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
