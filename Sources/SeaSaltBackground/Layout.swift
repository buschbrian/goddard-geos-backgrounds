import CoreGraphics

/// Places the globe and labels, in points from the bottom left.
struct Layout {
    static let labelWidth: CGFloat = 300
    static let labelHeight: CGFloat = 62
    static let margin: CGFloat = 32

    let center: CGPoint
    let radius: CGFloat
    let timeline: CGRect
    let scale: CGRect
    /// The full credit and the two upper panels. Nil where the corners beside the globe are too small.
    let sources: CGRect?
    let data: CGRect?
    let statistics: CGRect?

    /// The globe and its glow. Only this part of the screen is redrawn.
    func drawn(in size: CGSize) -> CGRect {
        let r = radius * 1.25
        return CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)
            .integral.intersection(CGRect(origin: .zero, size: size))
    }

    /// free is the part of the screen not covered by the menu bar or Dock.
    init(size: CGSize, free: CGRect) {
        let m = Self.margin
        let y = free.minY + 24
        timeline = CGRect(x: free.minX + m, y: y, width: Self.labelWidth, height: Self.labelHeight)
        scale = CGRect(x: free.maxX - m - Self.labelWidth, y: y, width: Self.labelWidth, height: Self.labelHeight)

        var area = free.insetBy(dx: 24, dy: 24)
        // On screens too narrow for labels beside the globe, lift it above them.
        if (free.width - min(area.width, area.height)) / 2 < m + Self.labelWidth + 12 {
            let strip = Self.labelHeight + 24
            area.origin.y += strip
            area.size.height -= strip
        }
        radius = min(area.width, area.height) / 2
        center = CGPoint(x: area.midX, y: area.midY)

        // Measured from the globe as placed, which may have been lifted.
        if area.midX - radius - free.minX < m + Self.labelWidth + 8 || free.height < 640 {
            (sources, data, statistics) = (nil, nil, nil)
        } else {
            sources = CGRect(x: timeline.minX, y: timeline.maxY + 20, width: Self.labelWidth, height: 120)
            data = CGRect(x: timeline.minX, y: free.maxY - 28 - 232, width: Self.labelWidth, height: 232)
            // Desktop icons stack down from the top right, so this one starts below the first two.
            statistics = CGRect(x: scale.minX, y: free.maxY - 200 - 190, width: Self.labelWidth, height: 190)
        }
    }
}
