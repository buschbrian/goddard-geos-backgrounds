import AppKit
import SaltCore
import simd

/// A picture at a place on the globe, its center on the place.
enum Mark: Hashable {
    /// Whether the last report gave a wind, and of what strength.
    enum Strength { case unknown, below, hurricane }
    /// A fire has one of the three sizes, or none where no area is reported.
    case dot(CGFloat), storm(Strength, isSouth: Bool), fire(Int?), satellite

    /// From the place to the furthest ink.
    var reach: CGFloat {
        switch self {
        case .dot(let radius): radius
        case .storm: 10.5
        case .fire(let size): [6, 9, 13][size ?? 0]
        case .satellite: 4.5
        }
    }
}

/// What a name on the globe stands for. Everything that tells the classes apart is in this table: at least two of hue, letterform
/// and mark differ between any two. The data under a name chooses only between the inks of its own class.
enum MapClass: CaseIterable {
    case place, home, storm, fire, satellite

    /// Slanted for what happens, upright for what is always there, as an atlas slants the names of natural features.
    private var form: (size: CGFloat, weight: NSFont.Weight, isItalic: Bool) {
        switch self {
        case .place: (13, .medium, false)
        case .home: (15, .semibold, false)
        case .storm, .fire: (14, .semibold, true)
        case .satellite: (11, .medium, false)
        }
    }
    var isItalic: Bool { form.isItalic }
    var font: NSFont {
        let font = NSFont.systemFont(ofSize: form.size, weight: form.weight)
        guard form.isItalic else { return font }
        // With its other traits, or the weight is lost.
        let slanted = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.italic))
        return NSFont(descriptor: slanted, size: form.size) ?? font
    }
    /// One of its marks. Storms and fires have several forms of the same one.
    var mark: Mark {
        switch self {
        case .place: .dot(2.5)
        case .home: .dot(4)
        case .storm: .storm(.below, isSouth: false)
        case .fire: .fire(1)
        case .satellite: .satellite
        }
    }

    /// The first is the usual one.
    func inks(in theme: Theme) -> [CGColor] {
        func rgb(_ all: Int...) -> [CGColor] { all.map { CGColor(srgbRed: CGFloat($0 >> 16) / 255, green: CGFloat($0 >> 8 & 255) / 255, blue: CGFloat($0 & 255) / 255, alpha: 1) } }
        return switch (self, theme == .day) {
        case (.place, _): [theme.ink(1)]
        case (.home, _): [theme.home]
        case (.storm, false): rgb(0xf957d0)
        case (.storm, true): rgb(0xa3009e)
        case (.fire, false): rgb(0xd4840a, 0xbf7000)
        case (.fire, true): rgb(0x6c0000)
        case (.satellite, false): rgb(0x59ccff, 0x00cf87)
        case (.satellite, true): rgb(0x005ce0, 0x0a7d52)
        }
    }

    /// As far as an ink has to be in OKLab from every color of the data under it. Fires stand over the warm colors of smoke, where
    /// further means darker, and too dark to read well on its rim.
    static let clearance = 0.07

    /// The first ink that is clear of the data's colors, or the one that is furthest from them.
    func ink(over layers: [Species], in look: Style) -> CGColor {
        let inks = inks(in: look.theme)
        guard inks.count > 1 else { return inks[0] }
        let apart = inks.map { Self.distance($0, from: layers, in: look) }
        return inks[apart.firstIndex { $0 >= Self.clearance } ?? apart.indices.max { apart[$0] < apart[$1] }!]
    }

    /// The ink of a thin line: the same, but lighter on a dark page and darker on a light one, until it is so far from its casing that one of
    /// the two has a contrast of 3 to 1 with any color under them.
    static func line(_ ink: CGColor, on theme: Theme) -> CGColor {
        let end: CGFloat = theme == .day ? 0 : 1
        let all = (0...40).map { i in CGColor(srgbRed: ink.components![0] + (end - ink.components![0]) * CGFloat(i) / 40, green: ink.components![1] + (end - ink.components![1]) * CGFloat(i) / 40, blue: ink.components![2] + (end - ink.components![2]) * CGFloat(i) / 40, alpha: 1) }
        return all.first { theme.contrast($0.components!) >= 9.1 } ?? all[40]
    }

    static func distance(_ ink: CGColor, from layers: [Species], in look: Style) -> Double {
        let own = okLab(ink), style = look.core(layers: layers.count)
        return layers.flatMap { layer in (0...48).map { simd_distance(own, okLab(layer.overOcean(at: Float($0) / 48, in: style, on: look.theme))) } }.min() ?? .infinity
    }
}

/// Björn Ottosson's OKLab, in which equal distances look about equally different.
func okLab(_ color: CGColor) -> SIMD3<Double> { okLab(linear: SIMD3(color.components!.prefix(3).map { Double(toLinear(Float($0))) })) }
func okLab(linear c: SIMD3<Double>) -> SIMD3<Double> {
    let l = cbrt(0.4122214708 * c.x + 0.5363325363 * c.y + 0.0514459929 * c.z)
    let m = cbrt(0.2119034982 * c.x + 0.6806995451 * c.y + 0.1073969566 * c.z)
    let s = cbrt(0.0883024619 * c.x + 0.2817188376 * c.y + 0.6299787005 * c.z)
    return SIMD3(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s, 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
}

extension Species {
    /// A color of the scale as it looks on the globe: in linear light over the open ocean.
    func overOcean(at position: Float, in style: SaltStyle, on theme: Theme) -> CGColor {
        var c = [Float](repeating: 0, count: 4)
        salt_color(style, core, salt_scale_value(core, position), &c)
        let mixed = (0..<3).map { k in CGFloat(toSRGB(toLinear(theme.ocean[k]) * (1 - c[3]) + toLinear(c[k]) * c[3])) }
        return CGColor(srgbRed: mixed[0], green: mixed[1], blue: mixed[2], alpha: 1)
    }
}

extension NameArt {
    /// In the ink of this art, over the same rim as its words.
    func picture(of mark: Mark) -> CGImage? {
        let side = 2 * (mark.reach + Self.halo)
        return picture(CGSize(width: side, height: side)) { c in
            c.translateBy(x: side / 2, y: side / 2)
            c.setLineJoin(.round)
            // The rim first, under all of it. Each part is filled alone, because overlapping parts that run opposite ways would leave a hole.
            let parts = Self.parts(of: mark)
            for rim in rims {
                c.setStrokeColor(theme.pageColor.copy(alpha: rim.alpha)!)
                c.setLineWidth(2 * rim.width)
                parts.forEach(c.addPath)
                c.strokePath()
            }
            c.setFillColor(ink)
            for part in parts {
                c.addPath(part)
                c.fillPath()
            }
        }
    }
    private static let line: CGFloat = 1.8

    private static func parts(of mark: Mark) -> [CGPath] {
        func outline(_ path: CGPath) -> CGPath { path.copy(strokingWithWidth: line, lineCap: .round, lineJoin: .round, miterLimit: 10) }
        func circle(_ radius: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius), transform: nil) }
        switch mark {
        case .dot(let radius): return [circle(radius)]
        case .storm(let strength, let isSouth):
            // Two arms that wind inward the way the air turns: counterclockwise north of the equator, clockwise south of it. In the
            // proportions of the usual map symbol: the body is half as wide as the whole, and its hole two thirds of the body.
            let k = mark.reach, body = 0.515 * k, hole = body * 2 / 3, arms = CGMutablePath()
            for turn in [1, -1] as [CGFloat] {
                func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k * turn * (isSouth ? -1 : 1), y: y * k * turn) }
                arms.move(to: p(-0.515, 0))
                arms.addCurve(to: p(0.18, 0.98), control1: p(-0.48, 0.45), control2: p(-0.20, 0.87))
                arms.addCurve(to: p(-0.25, 0.40), control1: p(-0.01, 0.89), control2: p(-0.16, 0.67))
                arms.closeSubpath()
            }
            // The body says the strength: full, a ring, or where no wind is reported a thin ring with a dash in it, as a table has for no value.
            func ring(_ width: CGFloat) -> CGPath { circle(body - width / 2).copy(strokingWithWidth: width, lineCap: .butt, lineJoin: .round, miterLimit: 10) }
            switch strength {
            case .hurricane: return [arms, circle(body)]
            case .below: return [arms, ring(body - hole)]
            case .unknown: return [arms, ring(1.2), CGPath(roundedRect: CGRect(x: -2.2, y: -0.65, width: 4.4, height: 1.3), cornerWidth: 0.65, cornerHeight: 0.65, transform: nil)]
            }
        case .fire(let size):
            // A flame that leans, drawn in a box from -1 to 1. Only its outline where no area is reported.
            let thin: CGFloat = 1.2, k = mark.reach - (size == nil ? thin / 2 : 0), flame = CGMutablePath()
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
            flame.move(to: p(0.08, 1))
            flame.addCurve(to: p(0.70, -0.28), control1: p(0.18, 0.52), control2: p(0.70, 0.30))
            flame.addCurve(to: p(0, -1), control1: p(0.70, -0.72), control2: p(0.40, -1))
            flame.addCurve(to: p(-0.70, -0.30), control1: p(-0.42, -1), control2: p(-0.70, -0.72))
            flame.addCurve(to: p(-0.36, 0.40), control1: p(-0.70, -0.02), control2: p(-0.56, 0.20))
            flame.addCurve(to: p(-0.14, 0.02), control1: p(-0.36, 0.20), control2: p(-0.30, 0.06))
            flame.addCurve(to: p(0.08, 1), control1: p(0.06, 0.28), control2: p(0.12, 0.62))
            flame.closeSubpath()
            return [size == nil ? flame.copy(strokingWithWidth: thin, lineCap: .round, lineJoin: .round, miterLimit: 10) : flame]
        case .satellite:
            let k = mark.reach - line / 2, diamond = CGMutablePath()
            diamond.addLines(between: [CGPoint(x: 0, y: k), CGPoint(x: k, y: 0), CGPoint(x: 0, y: -k), CGPoint(x: -k, y: 0)])
            diamond.closeSubpath()
            return [outline(diamond)]
        }
    }
}
