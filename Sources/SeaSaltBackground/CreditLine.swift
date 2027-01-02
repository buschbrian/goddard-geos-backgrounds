import QuartzCore

/// The short credit, wherever the full one is not: on a screen without room for it, and when Sources or every panel is off.
@MainActor
final class CreditLine: CALayer {
    private var isNeeded = false
    private var lines: [TextLine] = [], species: Species?
    private let look: Style

    init(pixelsPerPoint: CGFloat, look: Style, layout: Layout) {
        self.look = look
        super.init()
        let block = layout.sources ?? layout.timeline, isLeft = layout.isOnLeft(block)
        lines = (0..<layout.creditLines).map { i in
            let line = TextLine(size: Layout.text, scale: pixelsPerPoint, theme: look.theme)
            line.put(x: isLeft ? block.minX : block.maxX, baseline: layout.creditLine + CGFloat(layout.creditLines - 1 - i) * Layout.line, edge: isLeft ? .left : .right)
            addSublayer(line)
            return line
        }
        isNeeded = !layout.hasFullCredit
        isHidden = !isNeeded
    }
    override init(layer: Any) {
        look = Style()
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { nil }

    /// Names the source of the layer on screen.
    static func words(_ look: Style, _ species: Species) -> String { parts(look, species).joined(separator: separator) }
    /// Under the glass, from the most words to the fewest, for the room a window has. Each says what kind of data it is, and a forecast is called experimental in all of them.
    static func underGlass(_ look: Style, _ species: Species, isForecast: Bool) -> [String] {
        let data = species.isModel ? "Model: NASA GEOS-FP" : "Satellite estimate: NASA IMERG", lights = look.showsLights ? ["Black Marble"] : []
        let head = isForecast ? ["Forecast, experimental"] : []
        let all = [head + parts(look, species), head + [data + (species.isModel ? "" : ", GIBS")] + lights + ["Natural Earth"], head + [data] + lights, head + [data],
                   [isForecast ? "Experimental forecast: " + (species.isModel ? "GEOS-FP" : "IMERG") : data]].map { $0.joined(separator: separator) }
        return all.enumerated().filter { $0.offset == 0 || $0.element != all[$0.offset - 1] }.map(\.element)
    }
    /// The data, then the map.
    private static func parts(_ look: Style, _ species: Species) -> [String] { [species.credit.short, LabelsLayer.earthCredit(look).replacing(". ", with: separator)] }
    private static let separator = " · "

    func update(_ moment: Engine.Moment, showsPanels: Bool) {
        if species != moment.species {
            species = moment.species
            for (line, words) in zip(lines, lines.count > 1 ? Self.parts(look, moment.species) : [Self.words(look, moment.species)]) { line.say(words) }
        }
        let hidden = showsPanels && !isNeeded
        if isHidden != hidden { isHidden = hidden }
    }
}
