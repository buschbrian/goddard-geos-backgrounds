import CoreGraphics
import Foundation
import SaltCore

/// One kind of field and the words that go with it. Its variable, scale and colors are in Layers.cpp.
enum Species: String, CaseIterable, Sendable {
    case salt, dust

    var core: SaltLayer { self == .salt ? SALT_LAYER_SEA_SALT : SALT_LAYER_DUST }
    var variable: String { String(cString: salt_layer_variable(core)) }
    var top: Float { salt_layer_top(core) }

    /// Salt keeps the folder it had before there were other layers.
    var folderName: String { self == .salt ? "fields" : rawValue }
    var name: String { self == .salt ? "Sea salt" : "Dust" }
    /// The layer's own scale color, for lines and marks.
    func color(at position: Float, alpha: CGFloat) -> CGColor {
        var c = [Float](repeating: 0, count: 4)
        salt_color(core, top * position * position, &c)
        return CGColor(srgbRed: CGFloat(c[0]), green: CGFloat(c[1]), blue: CGFloat(c[2]), alpha: alpha)
    }

    var ticks: [Float] { self == .salt ? [0, 0.01, 0.025, 0.05, 0.1, 0.15, 0.25] : [0, 0.05, 0.1, 0.2, 0.4, 0.6, 1] }

    /// One scale for salt and dust side by side, so equal position means equal optical depth.
    /// In the 17 days to 31 Dec 2026, 0.004% of the globe's salt and 0.23% of its dust was stronger than this.
    static let sharedTop: Float = 0.5
    static let sharedTicks: [Float] = [0, 0.01, 0.05, 0.1, 0.2, 0.3, 0.5]
}

/// What the desktop shows. Taking turns changes at the end of each loop.
enum Show: String, CaseIterable {
    case salt, dust, together, turns

    var species: [Species] {
        switch self { case .salt: [.salt]; case .dust: [.dust]; case .together: [.salt, .dust]; case .turns: Species.allCases }
    }
    var name: String {
        switch self { case .turns: "Take turns"; case .together: "Salt and dust"; default: species[0].name }
    }
}
