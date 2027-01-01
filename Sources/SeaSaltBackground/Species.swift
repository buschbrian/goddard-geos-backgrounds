import CoreGraphics
import Foundation
import SaltCore

/// One kind of field and the words that go with it. Its variable, scale and colors are in Layers.cpp.
enum Species: String, CaseIterable, Sendable {
    case salt, dust, vapor, carbon, sulfateNitrate = "sulfate-nitrate", allAerosols = "all-aerosols", rain, observedRain = "observed-rain"

    var core: SaltLayer {
        switch self {
        case .salt: SALT_LAYER_SEA_SALT
        case .dust: SALT_LAYER_DUST
        case .vapor: SALT_LAYER_WATER_VAPOR
        case .carbon: SALT_LAYER_CARBON
        case .sulfateNitrate: SALT_LAYER_SULFATE_NITRATE
        case .allAerosols: SALT_LAYER_ALL_AEROSOLS
        case .rain: SALT_LAYER_RAIN
        case .observedRain: SALT_LAYER_OBSERVED_RAIN
        }
    }
    var variable: String { String(cString: salt_layer_variable(core)) }
    var top: Float { salt_layer_top(core) }
    var bottom: Float { salt_layer_bottom(core) }

    /// Output of GEOS-FP. The other is an estimate from satellites.
    var isModel: Bool { self != .observedRain }
    private var isRain: Bool { self == .rain || self == .observedRain }

    var collection: String { self == .vapor ? "inst3_2d_asm_Nx" : self == .rain ? "tavg3_2d_smp_Nx" : self == .observedRain ? "GPM_3IMERGHHE" : "tavg3_2d_aer_Nx" }
    /// Seconds after 00:00 UTC of the first field each day: the middle of a 3-hour average, or an instant.
    var timeOffset: Int { self == .vapor ? 0 : 5_400 }

    /// The forecast code follows the clock of the 3-hour averages.
    var hasForecast: Bool { self != .vapor && isModel }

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
        case .observedRain: "Satellite rain and snow"
        }
    }
    var title: String {
        switch self {
        case .vapor: "Total water vapor in the air column (kg/m²)"
        case .sulfateNitrate: "Sulfate + nitrate optical depth (dimensionless)"
        case .allAerosols: "Total aerosol optical depth (dimensionless)"
        case .rain, .observedRain: "\(name) (mm per hour)"
        case .carbon: "Carbon aerosol optical depth (dimensionless)"
        default: "\(name) aerosol optical depth (dimensionless)"
        }
    }
    var scaleNote: String {
        switch self {
        case .vapor: "Fixed linear scale, clear below \(String(format: "%g", bottom)) kg/m²"
        case .rain: "Fixed logarithmic scale, clear below \(String(format: "%g", bottom)) mm/h"
        case .observedRain: "Clear below \(String(format: "%g", bottom)) mm/h. Under 0.1 is a minimum"
        default: "Fixed square-root scale, optical depth at 550 nm"
        }
    }
    /// What the legend beside the globe measures, its kind of scale, and a line more where one is needed.
    var legend: (measure: String, note: String, more: String) {
        switch self {
        case .vapor: ("kg per m²", "Linear scale, clear below \(String(format: "%g", bottom))", "")
        // One picture is clear below 0.1, so a smaller mean had rain for part of the time or of the cell, and the rest counts as none.
        case .rain, .observedRain: ("mm per hour", "Log scale, clear below \(String(format: "%g", bottom))", isModel ? "" : "Under 0.1 is a minimum")
        default: ("Optical depth at 550 nm", "Square-root scale", "")
        }
    }
    /// The variable, wavelength or units, and cadence lines of the data panel.
    var variableNote: String {
        let parts = variable.uppercased().split(separator: ",")
        if parts.count > 1 { return parts.joined(separator: " + ") }
        if self == .observedRain { return "Precipitation rate, rain and snow" }
        if self == .rain { return "\(parts[0]), total precipitation" }
        return "\(parts[0]), " + (self == .vapor ? "total water vapor" : self == .allAerosols ? "total optical depth" : "\(name.lowercased()) optical depth")
    }
    var measure: (label: String, value: String) {
        switch self {
        case .vapor: ("Units", "kg/m² of air column")
        case .rain, .observedRain: ("Units", "mm of water per hour")
        default: ("Wavelength", "550 nm")
        }
    }
    var cadence: String { self == .vapor ? "3-hourly instants" : isModel ? "3-hourly time averages" : "3-hour means of half-hours" }
    /// What makes the data, and who runs it.
    var maker: (name: String, place: String) {
        (isModel ? "GEOS Forward Processing (GEOS-FP)" : "IMERG, an estimate from satellites", "NASA Goddard Space Flight Center")
    }
    var grid: String { isModel ? "0.3125° × 0.25°  (1152 × 721)" : "0.1°, averaged to 0.3125° × 0.25°" }
    /// The short credit, beside the globe and where there is no room for that.
    var credit: (lines: [String], short: String) {
        isModel ? (["GEOS-FP: NASA Goddard Space Flight Center,", "Global Modeling and Assimilation Office"], "GEOS-FP: NASA Goddard")
            : (["IMERG: NASA Goddard Space Flight Center", "Imagery: NASA GIBS, part of ESDIS"], "Satellite estimate: NASA IMERG, NASA GIBS")
    }
    /// Under the timeline.
    var estimate: String { isModel ? "Model output. Between fields it is an estimate." : "Satellite estimate. Motion between is estimated too." }
    var method: [String] {
        if self == .observedRain { return ["Microwave and infrared data, complete 60° N–S", "An estimate, not a measurement or model output", "From NASA GIBS pictures, clear below 0.1 mm/h"] }
        if self == .rain { return ["Weather: hybrid 4D-EnVar data assimilation", "Rain and snow are made by the model", "Model grid ~12.5 km"] }
        let assimilated = switch self {
        case .allAerosols: "Assimilates observations of this total"
        default: "Only total aerosol optical depth is assimilated"
        }
        return ["Weather: hybrid 4D-EnVar data assimilation"] + (self == .vapor
            ? ["Inputs include radiosondes and satellite radiances", "Model grid ~12.5 km"]
            : ["Aerosols: GOCART-2G, ~12.5 km model grid", assimilated])
    }
    /// The numbers are about the globe from this latitude south to this latitude north. Beyond 60° IMERG has only microwave data,
    /// and near the poles sometimes no estimate, which NASA's picture leaves clear like no rain.
    var countedLatitude: Float { isModel ? 90 : 60 }
    /// What the numbers are called, and where they come from.
    var counted: (mean: String, area: String, largeArea: String, peak: String, chart: String, computed: String) {
        isModel ? ("Global mean", "Area", "Global area", "Maximum", "GLOBAL MEAN", "Numbers computed by this app, area-weighted")
            : ("Mean 60° N–S", "Area 60° N–S", "Area 60° N–S", "Maximum 60° N–S", "MEAN 60° N–S", "Numbers computed by this app from NASA imagery")
    }
    /// Statistics count the share of the globe above this.
    var shareLevel: Float { self == .vapor ? 40 : isRain ? 1 : 0.1 }
    var shareUnit: String { self == .vapor ? " kg/m²" : isRain ? " mm/h" : "" }
    func mean(_ value: Float) -> String { String(format: self == .vapor ? "%.2f" : isRain ? "%.3f" : "%.4f", value) }
    /// Not finer than half precision, in which the fields are kept: steps of 0.001 from 1, and of an eighth from 128.
    func peak(_ value: Float) -> String { String(format: self == .vapor || isRain ? (value < 100 ? "%.1f" : "%.0f") : value < 1 ? "%.3f" : "%.2f", value) }
    /// One place's value, often far below the strongest. What would round to nothing says so.
    func here(_ value: Float) -> String {
        // Clear in all of NASA's pictures, which is any rate below 0.1, and clear in all but a little of them.
        if self == .observedRain, value < 0.01 { return value > 0 ? "above 0" : "under 0.1" }
        let least: Float = isRain ? 0.01 : 0.001
        if self != .vapor, value > 0, value < least { return "<\(least)" }
        return isRain && value < 10 ? String(format: "%.2f", value) : peak(value)
    }
    /// Where on its scale a layer takes the color of its name and numbers. Rain is seldom near its top, so those match the blue on the globe.
    var accent: Float { isRain ? 0.55 : 0.85 }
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
        case .rain, .observedRain: [0.03, 0.1, 0.3, 1, 3, 10, 30]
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
    case salt, dust, together, carbon, sulfateNitrate = "sulfate-nitrate", allAerosols = "all-aerosols", vapor, rain, observedRain = "observed-rain", turns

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
        case .observedRain: ""
        case .turns: "9"
        }
    }
}
