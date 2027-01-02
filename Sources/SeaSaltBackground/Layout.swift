import CoreGraphics
import QuartzCore

/// Places the globe, in points from the bottom left, and the text around it.
struct Layout {
    static let labelWidth: CGFloat = 304
    static let labelHeight: CGFloat = 72
    static let margin: CGFloat = 24

    /// The text is set on one ladder of baselines, a line apart, so that both sides of the globe line up.
    static let text: CGFloat = 13
    static let line: CGFloat = 18
    /// Baselines of the lower corners, up from the bottom of the timeline and scale: the note, the dates or tick labels, and the date or title.
    static let noteLine: CGFloat = 4, dateLine: CGFloat = 22, titleLine: CGFloat = 58
    /// The middle of the timeline and of the color bar.
    static let track: CGFloat = 44
    /// Baselines of the sources and of how it is made, up from their bottom. The heading is line 0.
    static func lowerLine(_ i: Int) -> CGFloat { i == 0 ? 79 : 58 - CGFloat(i - 1) * line }
    /// Baselines of the upper corners, up from their bottom. The large title is line 0. Below a rule there is a little more room.
    static func upperLine(_ i: Int, ruleAfter rule: Int) -> CGFloat { panelHeight - ([21, 48][min(i, 1)] + CGFloat(max(i - 1, 0)) * line + (i > rule ? 8 : 0)) }
    static let panelHeight: CGFloat = 205
    /// Without room beside the globe, the chart reaches this far below the right panel.
    static let chartRoom: CGFloat = 24
    /// Beside the globe: a label over the legend on the left and over each number on the right, the last of them smaller. The legend is as tall as the numbers.
    static let side = CGSize(width: 224, height: 214)
    static let sideLines: [(label: CGFloat, number: CGFloat)] = [(200, 152), (119, 71), (38, 12)]
    /// Two layers have a block of four lines each: the label, the mean, the area and the maximum.
    static let pairLines: [[CGFloat]] = [[200, 152, 132, 114], [86, 38, 18, 0]]
    static let number: CGFloat = 48
    static let legend: ClosedRange<CGFloat> = 35...185
    /// How thick the colors of one layer are, beside the globe and on a screen without room there.
    static let barWidth: CGFloat = 44, flatBar: CGFloat = 25

    /// Beside the globe the words keep to columns as wide as the legend and the numbers, and a longer line takes a second one close under it.
    /// This is the most that the lower blocks with the events take, from the foot of the sources up, with their lines as close as elsewhere.
    static let stack: CGFloat = 313

    let center: CGPoint
    let radius: CGFloat
    /// How much larger than its design size the text is drawn: as large as the corners beside the globe allow.
    let zoom: CGFloat

    // Everything below is in text points, which are zoom screen points each.
    let timeline: CGRect
    let scale: CGRect
    /// The full credit and the three panels. Nil where the corners beside the globe are too small.
    /// With room beside the globe the left says what is shown and the right says when and how much: the timeline is then on the
    /// right under the chart of the same days, how it is made is above the sources, and the legend beside the globe replaces the scale.
    private(set) var sources: CGRect?
    let data: CGRect?
    let statistics: CGRect?
    private(set) var method: CGRect?
    let chart: CGRect?
    /// Beside the middle of the globe, at the edges of the screen, where there is room. The first is the legend's, and the second the numbers', whichever side each is on.
    private(set) var flanks: (left: CGRect, right: CGRect)?
    /// Whether how it is made and the sources are narrow columns too. What stands beside the globe over them is then a little higher, which needs the
    /// room of Dataset Details on some screens: with the details or a satellite's card there, these lines are long as before.
    private(set) var isStacked = false
    /// Up to four points more between what those lines say, where the screen has them, so that each wrapped line stands with its own.
    private var loose: CGFloat = 0
    /// In the narrow columns: from one text to the next, a heading over its lines, and the room between two blocks.
    var step: CGFloat { Self.line + loose }
    var headed: CGFloat { 20 + loose }
    var between: CGFloat { 25 + loose }
    /// How wide the words under the title may be. Over Dataset Details they are as wide as those.
    let titleWidth: CGFloat
    private let size: CGSize, free: CGRect
    /// The same with a satellite's card under the title.
    func making(room: Bool) -> Layout { Layout(size: size, free: free, arrangement: arrangement, makesRoom: room) }

    /// Under the title, for what is said about satellites. On a screen without panels, in the upper corner down to where the globe comes close.
    let card: CGRect?
    static let cardLines = 7
    /// How many lines there is room for, and the baseline of each. Under the title they are those of Dataset Details.
    var cardRoom: Int { card.map { Int((($0.height - 17) / Self.line).rounded()) + 1 } ?? 0 }
    func cardLine(_ i: Int) -> CGFloat { card!.maxY - 12 - CGFloat(i) * Self.line }

    let arrangement: Arrangement
    func shows(_ panel: Panel) -> Bool { arrangement.shows(panel) }
    var showsAny: Bool { Panel.allCases.contains(where: shows) }
    /// Whether the panels, when on, give the full credit.
    var hasFullCredit: Bool { sources != nil && shows(.sources) }
    /// The baseline of the short credit: where the full one ends, or a line below the timeline's note.
    var creditLine: CGFloat { sources.map { $0.minY + Self.noteLine } ?? timeline.minY + Self.noteLine - 16 }
    /// In a corner the short credit has two lines, so that it stays in its own column, clear of the globe and of the words across from it.
    var creditLines: Int { sources != nil ? 2 : 1 }
    /// Words keep to the edge of the screen they are at.
    func isOnLeft(_ r: CGRect) -> Bool { r.midX * zoom < center.x }

    /// A second color bar makes the scale this much taller. One alone is thicker.
    static let barHeight = line
    static func barRoom(_ bars: Int) -> CGFloat { bars == 1 ? flatBar - 13 : CGFloat(bars - 1) * barHeight }

    func scale(bars: Int) -> CGRect { Self.taller(scale, bars) }
    private static func taller(_ r: CGRect, _ bars: Int) -> CGRect {
        CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height + barRoom(bars))
    }

    /// Makes a layer cover the screen while its contents are placed in text points.
    func cover(_ layer: CALayer, size: CGSize) {
        layer.anchorPoint = .zero
        layer.position = .zero
        layer.bounds = CGRect(x: 0, y: 0, width: size.width / zoom, height: size.height / zoom)
        layer.setAffineTransform(CGAffineTransform(scaleX: zoom, y: zoom))
    }

    /// The globe and its glow. Only this part of the screen is redrawn.
    func drawn(in size: CGSize) -> CGRect {
        let r = radius * 1.25
        return CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)
            .integral.intersection(CGRect(origin: .zero, size: size))
    }

    /// The text sizes that change something here. Large needs room that some screens do not have.
    static func textSizes(size: CGSize, free: CGRect, _ arrangement: Arrangement) -> Set<TextSize> {
        func zoom(_ text: TextSize) -> CGFloat {
            var a = arrangement
            a.text = text
            return Layout(size: size, free: free, arrangement: a).zoom
        }
        let usual = zoom(.standard)
        return Set(TextSize.allCases.filter { $0 == .standard || abs(zoom($0) - usual) > 0.01 })
    }

    /// The globe sizes that look different here. Large words may already have made it smaller.
    static func globeSizes(size: CGSize, free: CGRect, _ arrangement: Arrangement) -> Set<GlobeSize> {
        var last = CGFloat.infinity, out: Set<GlobeSize> = []
        for globe in GlobeSize.allCases.reversed() {
            var a = arrangement
            a.globe = globe
            let radius = Layout(size: size, free: free, arrangement: a).radius
            if radius < last * 0.96 { (last, _) = (radius, out.insert(globe)) }
        }
        return out
    }

    /// free is the part of the screen not covered by the menu bar or Dock.
    init(size: CGSize, free: CGRect, arrangement: Arrangement = Arrangement(), makesRoom: Bool = false) {
        (self.arrangement, self.size, self.free) = (arrangement, size, free)
        var area = free.insetBy(dx: 14, dy: 14)
        func clears(_ rects: [CGRect], _ zoom: CGFloat) -> Bool {
            let r = min(area.width, area.height) / 2 + 10
            return rects.allSatisfy { label in
                let s = label.applying(CGAffineTransform(scaleX: zoom, y: zoom))
                let x = min(max(area.midX, s.minX), s.maxX), y = min(max(area.midY, s.minY), s.maxY)
                return hypot(x - area.midX, y - area.midY) > r
            }
        }
        /// The four corners at a zoom: timeline and sources, scale and method, data, statistics.
        func corners(_ zoom: CGFloat) -> (timeline: CGRect, scale: CGRect, sources: CGRect, method: CGRect, data: CGRect, statistics: CGRect) {
            let f = free.applying(CGAffineTransform(scaleX: 1 / zoom, y: 1 / zoom)), w = Self.labelWidth
            let left = f.minX + Self.margin, right = f.maxX - Self.margin - w, y = f.minY + 20, top = f.maxY - 20
            let timeline = CGRect(x: left, y: y, width: w, height: Self.labelHeight)
            let scale = CGRect(x: right, y: y, width: w, height: Self.labelHeight)
            return (timeline, scale,
                    CGRect(x: left, y: timeline.maxY + 34, width: w, height: 90),
                    CGRect(x: right, y: scale.maxY + 34, width: w, height: 90),
                    CGRect(x: left, y: top - Self.panelHeight, width: w, height: Self.panelHeight),
                    CGRect(x: right, y: top - Self.panelHeight, width: w, height: Self.panelHeight))
        }
        /// Beside the middle of the globe, if that is clear of the globe and of the corners.
        func sides(_ zoom: CGFloat) -> (left: CGRect, right: CGRect)? {
            let c = corners(zoom), size = Self.side, y = area.midY / zoom - size.height / 2
            let left = CGRect(origin: CGPoint(x: c.timeline.minX, y: y), size: size)
            let right = CGRect(origin: CGPoint(x: c.scale.maxX - size.width, y: y), size: size)
            let others = [c.sources, c.data, c.statistics, c.method].map { $0.insetBy(dx: 0, dy: -12) }
            return clears([left, right], zoom) && !others.contains { $0.intersects(left) || $0.intersects(right) } ? (left, right) : nil
        }
        let isWide = free.width > free.height * 1.3
        func fits(_ zoom: CGFloat) -> Bool {
            if isWide && sides(zoom) == nil { return false }
            let c = corners(zoom)
            guard c.data.minY > c.sources.maxY + 20, c.scale.minX > c.timeline.maxX + 24 else { return false }
            var numbers = c.statistics
            if sides(zoom) == nil { numbers = CGRect(x: numbers.minX, y: numbers.minY - Self.chartRoom, width: numbers.width, height: numbers.height + Self.chartRoom) }
            return clears([c.timeline, Self.taller(c.scale, 2), c.sources, c.method, c.data, numbers], zoom)
        }
        // A slightly smaller globe is better than no panels, and slightly small text better than a small globe.
        var best: CGFloat?
        let whole = area
        for (inset, smallest) in [(0, 1), (10, 1), (20, 1), (30, 1), (30, 0.85)] as [(CGFloat, Double)] {
            area = whole.insetBy(dx: inset, dy: inset)
            best = stride(from: 1.6, to: smallest - 0.01, by: -0.05).map { CGFloat($0) }.first(where: fits)
            if best != nil { break }
        }
        if best == nil { area = whole }
        if arrangement.globe != .full || arrangement.text == .small || arrangement.text == .large && best != nil {
            // A chosen size starts from the standard one. Larger words take their room from the globe, and stop where they would meet each other.
            let usual = area, side = min(whole.width, whole.height), smaller = side * (1 - arrangement.globe.factor) / 2, wanted = max((best ?? 1) * arrangement.text.factor, 0.75)
            search: for zoom in stride(from: wanted, to: min(wanted, best ?? 0.85) - 0.001, by: -0.02) {
                for inset in stride(from: max(smaller, usual.minX - whole.minX), through: side * 0.25, by: 5) {
                    area = whole.insetBy(dx: inset, dy: inset)
                    if fits(zoom) { best = zoom; break search }
                }
                area = usual.width < whole.width - 2 * smaller ? usual : whole.insetBy(dx: smaller, dy: smaller)
            }
        }
        zoom = best ?? 1
        let c = corners(zoom)
        let beside = best == nil ? nil : sides(zoom), swapped = arrangement.swapped
        let hasFacts = arrangement.showsDetails || makesRoom
        titleWidth = beside == nil || hasFacts ? Self.labelWidth : Self.side.width
        // The left and right of the lowest row. The timeline is on the left where the scale needs the right.
        let isSwapped = swapped.contains(.bottom), (foot, other) = isSwapped ? (c.scale, c.timeline) : (c.timeline, c.scale)
        // Beside the globe nothing is under the dates, which end level with the sources.
        timeline = beside == nil ? foot : other.offsetBy(dx: 0, dy: Self.noteLine - Self.dateLine)
        scale = beside == nil ? other : c.scale
        if best != nil {
            (data, statistics) = swapped.contains(.top) ? (c.statistics, c.data) : (c.data, c.statistics)
            sources = beside == nil ? (isSwapped ? c.method : c.sources) : CGRect(origin: foot.origin, size: c.sources.size)
            method = beside == nil ? (isSwapped ? c.sources : c.method) : sources!.offsetBy(dx: 0, dy: 106)
            // Its heading is level with the heading across the globe. The lines reach down to the timeline.
            chart = beside == nil ? nil : CGRect(origin: CGPoint(x: other.minX, y: method!.minY), size: method!.size)
        } else {
            (sources, data, statistics, method, chart) = (nil, nil, nil, nil, nil)
            // On screens too narrow for labels beside the globe, lift it above them.
            if !clears([c.timeline, Self.taller(c.scale, 2)], 1) {
                let strip = Self.labelHeight + 24
                area.origin.y += strip
                area.size.height -= strip
            }
        }
        if var beside, let low = sources {
            let isRight = swapped.contains(.bottom), old = isRight ? beside.right : beside.left
            // Over it stand the title with what is under it, or the date.
            let taken: CGFloat = isRight != swapped.contains(.top) ? 124 : hasFacts ? Self.panelHeight : 86
            let room = data!.maxY - taken - 12 - old.height - low.minY - Self.stack
            if room >= 0, old.minY <= low.minY + Self.stack + room {
                // There are at most ten such gaps. What is left sets the legend apart from them.
                (isStacked, loose) = (true, min((room / 10).rounded(.down), 4))
                let y = max(old.minY, low.minY + Self.stack + 10 * loose + min(room - 10 * loose, 12))
                let moved = CGRect(origin: CGPoint(x: old.minX, y: y), size: old.size), x = isRight ? low.maxX - Self.side.width : low.minX
                if isRight { beside.right = moved } else { beside.left = moved }
                sources = CGRect(x: x, y: low.minY, width: Self.side.width, height: 134 + 4 * loose)
                method = CGRect(x: x, y: low.minY + 135 + 4 * loose, width: Self.side.width, height: 110 + 4 * loose)
            }
            flanks = swapped.contains(.middle) ? (beside.right, beside.left) : beside
        }
        radius = min(area.width, area.height) / 2
        center = CGPoint(x: area.midX, y: area.midY)
        let hasTitle = data != nil, scaled = best ?? 1, corner = data ?? (swapped.contains(.top) ? c.statistics : c.data), head = data.map { $0.minY + Self.upperLine(3, ruleAfter: 2) + 12 } ?? corner.maxY
        card = (1...Self.cardLines).reversed().lazy.map { lines -> CGRect in
            let height = CGFloat(lines - 1) * Self.line + 17
            return CGRect(x: corner.minX, y: head - height, width: corner.width, height: height)
        }.first { hasTitle || clears([$0], scaled) }
    }
}
