import QuartzCore

/// What on the globe is of this moment, whatever time the data is from. While there is any, this stays, whichever panels are off.
@MainActor
final class NowLine: CALayer {
    private struct Said: Equatable { let minute: Int, place: CGPoint }
    private let line: TextLine, layout: Layout, theme: Theme
    private var said: Said?
    /// How much the words about the forecast's run take under the hours.
    private var ofRun: (words: String, height: CGFloat) = ("", 0)

    init(pixelsPerPoint: CGFloat, look: Style, layout: Layout) {
        line = TextLine(size: Layout.text, alpha: 1, scale: pixelsPerPoint, theme: look.theme)
        (self.layout, theme) = (layout, look.theme)
        super.init()
        addSublayer(line)
        isHidden = true
    }
    override init(layer: Any) {
        let other = layer as! NowLine
        (line, layout, theme) = (TextLine(layer: other.line), other.layout, other.theme)
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { nil }

    /// Everything that is of this moment shares one line.
    nonisolated static func things(_ moment: Engine.Moment, _ theme: Theme) -> [String] {
        // The Day theme is sunlit all round.
        moment.now != nil && theme != .day ? ["sunlight"] : []
    }
    static func words(_ things: [String], at now: Date) -> String {
        let all = things.joined(separator: ", ")
        return all.prefix(1).uppercased() + all.dropFirst() + ": now, " + format.string(from: now)
    }
    private static let format = ModelStep.format("HH:mm 'UTC'")

    func update(_ moment: Engine.Moment, showsPanels: Bool) {
        let things = Self.things(moment, theme), hidden = things.isEmpty
        if isHidden != hidden { isHidden = hidden }
        guard !hidden, let now = moment.now else { return }
        let (r, y) = place(moment, showsPanels), isLeft = layout.isOnLeft(r)
        let next = Said(minute: Int((now.timeIntervalSince1970 / 60).rounded(.down)), place: CGPoint(x: isLeft ? r.minX : r.maxX, y: y))
        guard next != said else { return }
        said = next
        line.say(Self.words(things, at: now))
        line.put(x: next.place.x, baseline: y, edge: isLeft ? .left : .right)
    }

    /// Under the date, or in its place. On an upright screen that corner is full, so there it is over the dates of the timeline.
    private func place(_ moment: Engine.Moment, _ showsPanels: Bool) -> (block: CGRect, baseline: CGFloat) {
        let hasRun = moment.window?.run != nil, isLoading = moment.loaded != nil || moment.isWaiting, l = layout.timeline
        guard let r = layout.statistics else {
            return showsPanels ? (l, l.minY + Layout.titleLine + Layout.line * (hasRun ? 2 : 1)) : (layout.scale, layout.scale.minY + Layout.dateLine)
        }
        func upper(_ i: Int) -> CGFloat { r.minY + Layout.upperLine(i, ruleAfter: 2) }
        guard showsPanels, layout.shows(.date) else { return (r, upper(1)) }
        // What the values are and the forecast's run have the lines under the hours.
        if layout.flanks != nil {
            let words = moment.run?.words ?? ""
            if words != ofRun.words { ofRun = (words, words.isEmpty ? 0 : Layout.line + TextLine.height([words], scale: line.contentsScale)) }
            return (r, upper(2) - Layout.line - ofRun.height)
        }
        return (l, l.minY + Layout.titleLine + (hasRun || isLoading ? Layout.line : 0) + (hasRun && isLoading ? Layout.line : 0))
    }
}
