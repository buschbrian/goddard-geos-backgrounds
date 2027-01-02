import QuartzCore

/// A forecast is never shown without the word, on the desktop or in a saved picture, whatever else is hidden.
@MainActor
final class ForecastWord: CALayer {
    private var saysDate = false, saysMore = false
    private let word: TextLine

    init(pixelsPerPoint: CGFloat, look: Style, layout: Layout) {
        word = TextLine(size: 17, weight: .medium, alpha: 1, scale: pixelsPerPoint, theme: look.theme)
        super.init()
        // Where the date would be.
        let r = layout.statistics ?? layout.scale, isLeft = layout.isOnLeft(r)
        word.put(x: isLeft ? r.minX : r.maxX, baseline: r.minY + (layout.statistics == nil ? Layout.noteLine : Layout.upperLine(0, ruleAfter: 2)), edge: isLeft ? .left : .right)
        addSublayer(word)
        isHidden = true
        (saysDate, saysMore) = (layout.statistics == nil || layout.shows(.date), layout.showsAny)
    }
    override init(layer: Any) {
        word = TextLine(layer: (layer as! ForecastWord).word)
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { nil }

    /// With the panels on, the date says it, if it is there.
    func update(_ moment: Engine.Moment, showsPanels: Bool) {
        let hidden = moment.run == nil || showsPanels && saysDate
        // While there is any panel, or a first load with its timeline, a line says that it is experimental.
        word.say(showsPanels && (saysMore || moment.loaded != nil) ? "Forecast" : "Forecast, experimental")
        if isHidden != hidden { isHidden = hidden }
    }
}
