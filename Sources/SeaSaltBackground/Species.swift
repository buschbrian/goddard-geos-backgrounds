import CoreGraphics
import Foundation
import SaltCore

/// One kind of field and the words that go with it. Its variable, scale and colors are in Layers.cpp.
enum Species: String, CaseIterable, Sendable {
    case salt, dust, carbon

    var core: SaltLayer {
        switch self { case .salt: SALT_LAYER_SEA_SALT; case .dust: SALT_LAYER_DUST; case .carbon: SALT_LAYER_CARBON }
    }
    var variable: String { String(cString: salt_layer_variable(core)) }
    var top: Float { salt_layer_top(core) }

    /// Salt keeps the folder it had before there were other layers.
    var folderName: String { self == .salt ? "fields" : rawValue }
    var name: String {
        switch self { case .salt: "Sea salt"; case .dust: "Dust"; case .carbon: "Carbon" }
    }
    /// Not "smoke": organic carbon also comes from plants and pollution.
    var title: String { "\(name) aerosol optical depth" }
    var variableLabel: String {
        let parts = variable.uppercased().split(separator: ",")
        return parts.count > 1 ? parts.joined(separator: " + ") : "\(parts[0]), \(name.lowercased()) optical depth"
    }

    /// The layer's own scale color, for lines and marks.
    func color(at position: Float, alpha: CGFloat) -> CGColor {
        var c = [Float](repeating: 0, count: 4)
        salt_color(core, top * position * position, &c)
        return CGColor(srgbRed: CGFloat(c[0]), green: CGFloat(c[1]), blue: CGFloat(c[2]), alpha: alpha)
    }

    var ticks: [Float] {
        switch self {
        case .salt: [0, 0.01, 0.025, 0.05, 0.1, 0.15, 0.25]
        case .dust, .carbon: [0, 0.05, 0.1, 0.2, 0.4, 0.6, 1]
        }
    }
}

/// What the desktop shows. Taking turns changes at the end of each loop.
enum Show: String, CaseIterable {
    case salt, dust, carbon, turns

    var species: [Species] {
        switch self { case .salt: [.salt]; case .dust: [.dust]; case .carbon: [.carbon]; case .turns: Species.allCases }
    }
    var name: String { self == .turns ? "Take turns" : species[0].name }
}
