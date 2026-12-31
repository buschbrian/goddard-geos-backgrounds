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
    }
}
