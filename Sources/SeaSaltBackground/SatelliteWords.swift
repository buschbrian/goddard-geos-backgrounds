import AppKit

/// What is said about the satellites: that they are where they are now while the globe has a date of its own, and a card about the one in the
/// spotlight. Under the title, or without panels over the short credit, which names where the positions are from.
/// Covers the screen in text points, like the other text.
@MainActor
final class SatelliteWords: CALayer {
    /// For the short credit. The card has the same source.
    static let credit = "Satellites: NASA SSCWeb", missing = "Satellite positions not available: NASA sent none"
    /// When the request failed, so nothing is known of what NASA has.
    static let unanswered = "Satellite positions not available"
    var isUnanswered = false { didSet { if isUnanswered != oldValue { written = nil } } }

    private let layout: Layout, now: TextLine, lines: [TextLine], positions: TextLine, rule = CALayer()
    private struct Key: Equatable { let second: Int, day: String?, id: String?, knows: Bool, isMissing: Bool, showsPanels: Bool, hasEvents: Bool, hasKey: Bool }
    private var written: Key?
    /// On a small screen with a forecast, the line about the sunlight of now is where these words would be.
    private var isRaised = false
    private let theme: Theme
    /// Whether the words are under the title, in the place of Dataset Details.
    private(set) var isCard = false
    /// Where there are words. Satellites and their names keep clear of them.
    private(set) var taken: [CGRect] = []

    init(pixelsPerPoint: CGFloat, look: Style, layout: Layout) {
        func text(_ weight: NSFont.Weight = .regular, _ alpha: CGFloat = 0.9) -> TextLine { TextLine(size: Layout.text, weight: weight, alpha: alpha, scale: pixelsPerPoint, theme: look.theme) }
        (self.layout, theme) = (layout, look.theme)
        (now, positions) = (text(), text())
        lines = (1..<Layout.cardLines).map { $0 == 1 ? text(.semibold, 1) : text() }
        super.init()
        for line in [now, lines[0]] { line.foregroundColor = SatelliteStyle(look.theme).ink }
        positions.say(Self.credit)
        rule.backgroundColor = look.theme.rule(0.25)
        if let card = layout.card { rule.frame = CGRect(x: card.minX, y: card.maxY + 4, width: card.width, height: 1 / pixelsPerPoint) }
        for layer in [now, positions, rule] + lines { addSublayer(layer) }
        isHidden = true
    }
    override init(layer: Any) {
        let other = layer as! SatelliteWords
        (layout, theme, now, lines, positions) = (other.layout, other.theme, TextLine(layer: other.now), other.lines.map(TextLine.init(layer:)), TextLine(layer: other.positions))
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { nil }

    /// "Satellites now, 1 Jan 18:30 UTC. Colors: 15 Dec"
    static func now(_ now: Date, day: String?) -> String {
        "Satellites now, \(format.string(from: now))" + (day.map { ". Colors: \($0)" } ?? "")
    }
    private static let format = ModelStep.format("d MMM HH:mm 'UTC'")

    /// Knows is whether any satellite has a position for now. Without one nothing says now, and only what is missing is said.
    func update(_ moment: Engine.Moment, at time: Date, knows: Bool, isMissing: Bool, showsPanels: Bool, hasEvents: Bool, describing id: String?, card: () -> SatelliteCard?) {
        let key = Key(second: Int(time.timeIntervalSince1970.rounded(.down)), day: moment.day, id: id, knows: knows, isMissing: isMissing, showsPanels: showsPanels, hasEvents: hasEvents, hasKey: hasEvents && moment.layers.contains { !$0.events.isEmpty })
        let raised = moment.window?.run != nil && !NowLine.things(moment, theme).isEmpty
        if key != written || raised != isRaised {
            (written, isRaised) = (key, raised)
            write(moment, at: time, key, card)
        }
        // The card goes with the other words beside the globe, which are away during a visit.
        let strength = isCard ? Float(moment.captions) : 1
        if now.opacity != strength { for layer in [now, rule] + lines { layer.opacity = strength } }
    }

    private func write(_ moment: Engine.Moment, at time: Date, _ key: Key, _ card: () -> SatelliteCard?) {
        let (knows, showsPanels) = (key.knows, key.showsPanels)
        isHidden = !knows && !key.isMissing
        isCard = !isHidden && showsPanels && layout.showsAny && layout.card != nil
        guard !isHidden else { return taken = [] }

        now.say(knows ? Self.now(time, day: moment.day) : isUnanswered ? Self.unanswered : Self.missing)
        let about = isCard && knows ? card()?.lines(name: lines[0], text: lines[1], width: Layout.labelWidth, most: layout.cardRoom - 1) ?? [] : []
        for (i, line) in lines.enumerated() {
            line.isHidden = i >= about.count
            if i < about.count { line.say(about[i]) }
        }
        rule.isHidden = !isCard || layout.data == nil
        if isCard, let card = layout.card {
            let isLeft = layout.isOnLeft(card)
            for (i, line) in ([now] + lines).enumerated() where i < layout.cardRoom { line.put(x: isLeft ? card.minX : card.maxX, baseline: layout.cardLine(i), edge: isLeft ? .left : .right) }
        }

        // Over the short credit, and over that of the events and the key to their marks. There it is level with the heading across the globe.
        positions.isHidden = !knows || showsPanels && layout.hasFullCredit
        let block = layout.sources ?? layout.timeline, isLeft = layout.isOnLeft(block)
        var foot = (showsPanels && layout.sources == nil ? block.maxY + (isRaised ? 40 : 22) : layout.creditLine + CGFloat(layout.creditLines) * Layout.line) + (key.hasEvents ? Layout.line : 0) + (key.hasKey ? layout.sources == nil ? Layout.line : Layout.lowerLine(0) - Layout.lowerLine(1) : 0)
        // So high over the key only the shorter one is clear of the globe on every screen.
        let over = [positions.isHidden ? nil : positions, isCard ? nil : now].compactMap { $0 }
        for line in key.hasKey ? over.reversed() : over {
            line.put(x: isLeft ? block.minX : block.maxX, baseline: foot, edge: isLeft ? .left : .right)
            foot += Layout.line
        }
        taken = (isCard ? [layout.card!] : [now.frame]) + (positions.isHidden ? [] : [positions.frame])
    }
}

extension Engine.Moment {
    /// The day of the field that the globe shows, without its year: "15 Dec".
    var day: String? { label.map { $0.split(separator: " ").prefix(2).joined(separator: " ") } }
}
