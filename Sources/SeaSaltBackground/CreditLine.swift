import QuartzCore

/// The short credit, wherever the full one is not: on a screen without room for it, and when Sources or every panel is off.
@MainActor
final class CreditLine: CALayer {
    private var isNeeded = false
    private var line: TextLine!, species: Species?
    private let look: Style

    init(pixelsPerPoint: CGFloat, look: Style, layout: Layout) {
        self.look = look
        super.init()
        line = TextLine(size: Layout.text, scale: pixelsPerPoint, theme: look.theme)
        let block = layout.sources ?? layout.timeline, isLeft = layout.isOnLeft(block)
        line.put(x: isLeft ? block.minX : block.maxX, baseline: layout.creditLine, edge: isLeft ? .left : .right)
        addSublayer(line)
        isNeeded = !layout.hasFullCredit
        isHidden = !isNeeded
    }
    override init(layer: Any) {
        look = Style()
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { nil }

    /// Names the source of the layer on screen.
    static func words(_ look: Style, _ species: Species) -> String { "\(species.credit.short) · \(LabelsLayer.earthCredit(look))" }
    /// For a narrow window under the glass.
    static func fewWords(_ look: Style, _ species: Species) -> String { (species.isModel ? "NASA GEOS-FP" : "NASA IMERG, GIBS") + (look.showsLights ? ", Black Marble" : "") }

    func update(_ moment: Engine.Moment, showsPanels: Bool) {
        if species != moment.species {
            species = moment.species
            line.say(Self.words(look, moment.species))
        }
        let hidden = showsPanels && !isNeeded
        if isHidden != hidden { isHidden = hidden }
    }
}
