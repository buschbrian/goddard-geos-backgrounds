import QuartzCore

/// A forecast is never shown without the word, on the desktop or in a saved picture, whatever else is hidden.
@MainActor
final class ForecastWord: CALayer {
    private var saysDate = false

    init(pixelsPerPoint: CGFloat, look: Style, layout: Layout) {
        super.init()
        let word = TextLine(size: 17, weight: .medium, alpha: 1, scale: pixelsPerPoint, theme: look.theme)
        word.say("Forecast, experimental")
        // Where the date would be.
        let r = layout.statistics ?? layout.scale, isLeft = layout.isOnLeft(r)
        word.put(x: isLeft ? r.minX : r.maxX, baseline: r.minY + (layout.statistics == nil ? Layout.noteLine : Layout.upperLine(0, ruleAfter: 2)), edge: isLeft ? .left : .right)
        addSublayer(word)
        isHidden = true
        saysDate = layout.statistics == nil || layout.shows(.date)
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }

    /// With the panels on, the date says it, if it is there.
    func update(_ moment: Engine.Moment, showsPanels: Bool) {
        let hidden = moment.run == nil || showsPanels && saysDate
        if isHidden != hidden { isHidden = hidden }
    }
}
