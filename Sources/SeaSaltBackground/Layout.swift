import CoreGraphics
import QuartzCore

/// Places the globe, in points from the bottom left, and the text around it.
struct Layout {
    static let labelWidth: CGFloat = 300
    static let labelHeight: CGFloat = 66
    static let margin: CGFloat = 24

    let center: CGPoint
    let radius: CGFloat
    /// How much larger than its design size the text is drawn: as large as the corners beside the globe allow.
    let zoom: CGFloat

    // Everything below is in text points, which are zoom screen points each.
    let timeline: CGRect
    let scale: CGRect
    /// The full credit and the three panels. Nil where the corners beside the globe are too small.
    let sources: CGRect?
    let data: CGRect?
    let statistics: CGRect?
    let method: CGRect?
    /// Beside the middle of the globe, at the edges of the screen, where there is room.
    let flanks: (left: CGRect, right: CGRect)?

    /// A second color bar makes the scale this much taller and moves what is above it up.
    static let barHeight: CGFloat = 17

    func scale(bars: Int) -> CGRect { Self.taller(scale, bars) }
    func method(bars: Int) -> CGRect? { method?.offsetBy(dx: 0, dy: CGFloat(bars - 1) * Self.barHeight) }
    private static func taller(_ r: CGRect, _ bars: Int) -> CGRect {
        CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height + CGFloat(bars - 1) * barHeight)
    }

    func onScreen(_ r: CGRect) -> CGRect { r.applying(CGAffineTransform(scaleX: zoom, y: zoom)) }

    /// Makes a layer cover the screen while its contents are placed in text points.
    func cover(_ layer: CALayer, size: CGSize) {
        layer.anchorPoint = .zero
        layer.position = .zero
        layer.bounds = CGRect(x: 0, y: 0, width: size.width / zoom, height: size.height / zoom)
        layer.setAffineTransform(CGAffineTransform(scaleX: zoom, y: zoom))
    }

    /// The globe and its glow. Only this part of the screen is redrawn.
    func drawn(in size: CGSize) -> CGRect {
        let r = radius * 1.25
        return CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)
            .integral.intersection(CGRect(origin: .zero, size: size))
    }

    /// free is the part of the screen not covered by the menu bar or Dock.
    init(size: CGSize, free: CGRect) {
        var area = free.insetBy(dx: 14, dy: 14)
        func clears(_ rects: [CGRect], _ zoom: CGFloat) -> Bool {
            let r = min(area.width, area.height) / 2 + 10
            return rects.allSatisfy { label in
                let s = label.applying(CGAffineTransform(scaleX: zoom, y: zoom))
                let x = min(max(area.midX, s.minX), s.maxX), y = min(max(area.midY, s.minY), s.maxY)
                return hypot(x - area.midX, y - area.midY) > r
            }
        }
        /// The four corners at a zoom: timeline and sources, scale and method, data, statistics.
        func corners(_ zoom: CGFloat) -> (timeline: CGRect, scale: CGRect, sources: CGRect, method: CGRect, data: CGRect, statistics: CGRect) {
            let f = free.applying(CGAffineTransform(scaleX: 1 / zoom, y: 1 / zoom)), w = Self.labelWidth
            let left = f.minX + Self.margin, right = f.maxX - Self.margin - w, y = f.minY + 20, top = f.maxY - 20
            let timeline = CGRect(x: left, y: y, width: w, height: Self.labelHeight)
            let scale = CGRect(x: right, y: y, width: w, height: Self.labelHeight)
            return (timeline, scale,
                    CGRect(x: left, y: timeline.maxY + 20, width: w, height: 80),
                    CGRect(x: right, y: scale.maxY + 20, width: w, height: 64),
                    CGRect(x: left, y: top - 204, width: w, height: 204),
                    CGRect(x: right, y: top - 198, width: w, height: 198))
        }
        func fits(_ zoom: CGFloat) -> Bool {
            let c = corners(zoom)
            guard c.data.minY > c.sources.maxY + 20, c.statistics.minY > c.method.maxY + 74, c.scale.minX > c.timeline.maxX + 24 else { return false }
            // Two color bars, and the forecast's name above the method.
            let tall = CGRect(x: c.method.minX, y: c.method.minY, width: c.method.width, height: c.method.height + Self.barHeight + 54)
            return clears([c.timeline, Self.taller(c.scale, 2), c.sources, tall, c.data, c.statistics], zoom)
        }
        let best = stride(from: 1.6, to: 0.99, by: -0.05).map { CGFloat($0) }.first(where: fits)
        zoom = best ?? 1
        let c = corners(zoom)
        (timeline, scale) = (c.timeline, c.scale)
        if best != nil {
            (sources, data, statistics, method) = (c.sources, c.data, c.statistics, c.method)
        } else {
            (sources, data, statistics, method) = (nil, nil, nil, nil)
            // On screens too narrow for labels beside the globe, lift it above them.
            if !clears([c.timeline, Self.taller(c.scale, 2)], 1) {
                let strip = Self.labelHeight + 24
                area.origin.y += strip
                area.size.height -= strip
            }
        }
        radius = min(area.width, area.height) / 2
        center = CGPoint(x: area.midX, y: area.midY)

        let size = CGSize(width: 190, height: 116), y = area.midY / zoom - size.height / 2
        let left = CGRect(origin: CGPoint(x: timeline.minX, y: y), size: size)
        let right = CGRect(origin: CGPoint(x: scale.maxX - size.width, y: y), size: size)
        let others = [sources, data, statistics, method?.insetBy(dx: 0, dy: -Self.barHeight - 54)].compactMap { $0?.insetBy(dx: 0, dy: -16) }
        flanks = best != nil && clears([left, right], zoom) && !others.contains { $0.intersects(left) || $0.intersects(right) } ? (left, right) : nil
    }
}
