import QuartzCore

/// The short credit, wherever the full one is not: on a screen without room for it, and when Sources or every panel is off.
@MainActor
final class CreditLine: CALayer {
    private var isNeeded = false

    init(pixelsPerPoint: CGFloat, look: Style, layout: Layout) {
        super.init()
        let line = TextLine(size: Layout.text, scale: pixelsPerPoint, theme: look.theme), block = layout.sources ?? layout.timeline, isLeft = layout.isOnLeft(block)
        line.say(Self.words(look))
        line.put(x: isLeft ? block.minX : block.maxX, baseline: layout.creditLine, edge: isLeft ? .left : .right)
        addSublayer(line)
        isNeeded = !layout.hasFullCredit
        isHidden = !isNeeded
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }

    static func words(_ look: Style) -> String { "GEOS-FP: NASA Goddard · \(LabelsLayer.earthCredit(look))" }
    /// For a narrow window under the glass.
    static func fewWords(_ look: Style) -> String { look.showsLights ? "NASA GEOS-FP, Black Marble" : "NASA GEOS-FP" }

    func update(showsPanels: Bool) {
        let hidden = showsPanels && !isNeeded
        if isHidden != hidden { isHidden = hidden }
    }
}
