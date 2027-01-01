import QuartzCore

/// Where the positions of satellites are from, while they show: the last line of the sources, or over the short credit and that of the events.
@MainActor
final class PositionsCredit: CALayer {
    private let line: TextLine, layout: Layout
    private var stands: (isFull: Bool, hasEvents: Bool)?

    init(pixelsPerPoint: CGFloat, look: Style, layout: Layout) {
        (line, self.layout) = (TextLine(size: Layout.text, scale: pixelsPerPoint, theme: look.theme), layout)
        super.init()
        line.say(SatellitesLayer.credit)
        addSublayer(line)
        isHidden = true
    }
    override init(layer: Any) {
        let other = layer as! PositionsCredit
        (line, layout) = (TextLine(layer: other.line), other.layout)
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { nil }

    /// On a small screen the caption may stand there. It has the same words, so this line gives way.
    func update(shows: Bool, showsPanels: Bool, hasEvents: Bool, caption: [CGRect] = []) {
        defer { isHidden = !shows || caption.contains(where: line.frame.intersects) }
        let isFull = showsPanels && layout.hasFullCredit
        guard shows, stands?.isFull != isFull || stands?.hasEvents != hasEvents else { return }
        stands = (isFull, hasEvents)
        let block = layout.sources ?? layout.timeline, isLeft = layout.isOnLeft(block)
        let free = showsPanels && layout.sources == nil ? block.maxY + 22 : layout.creditLine + 16
        line.put(x: isLeft ? block.minX : block.maxX, baseline: isFull ? layout.creditLine - 2 : free + (hasEvents ? 16 : 0), edge: isLeft ? .left : .right)
    }
}

/// The short credit, wherever the full one is not: on a screen without room for it, and when Sources or every panel is off.
@MainActor
final class CreditLine: CALayer {
    private var isNeeded = false

    init(pixelsPerPoint: CGFloat, look: Style, layout: Layout) {
        super.init()
        let line = TextLine(size: Layout.text, scale: pixelsPerPoint, theme: look.theme), block = layout.sources ?? layout.timeline, isLeft = layout.isOnLeft(block)
        line.say("GEOS-FP: NASA Goddard · \(LabelsLayer.earthCredit(look))")
        line.put(x: isLeft ? block.minX : block.maxX, baseline: layout.creditLine, edge: isLeft ? .left : .right)
        addSublayer(line)
        isNeeded = !layout.hasFullCredit
        isHidden = !isNeeded
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }

    func update(showsPanels: Bool) {
        let hidden = showsPanels && !isNeeded
        if isHidden != hidden { isHidden = hidden }
    }
}
