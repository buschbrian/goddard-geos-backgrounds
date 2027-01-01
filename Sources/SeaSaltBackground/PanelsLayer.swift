import AppKit
import SaltCore

/// Left of the globe, what is shown: the data, the legend and how it is made. Right, when and how much: the time, the numbers computed from the fields on screen, and their chart.
final class PanelsLayer: CALayer {
    private let data = CALayer(), statistics = CALayer(), how = CALayer(), left = CALayer(), right = CALayer(), trend = CALayer()
    private let pixelsPerPoint: CGFloat
    private var subject, range, collection, measure, measured, cadence, day, time, average, computed: TextLine!
    /// The system and who runs it, under the name of the data.
    private var makers: [TextLine] = []
    /// The names and values under the rule on the left. A long variable takes a second line.
    private var facts: [(name: TextLine, value: TextLine)] = []
    private var more: TextLine!
    private var method: [TextLine] = []
    /// One layer's numbers and its line. The second is for a layer shown at the same time.
    private struct Column { let name, mean, peak, place, share: TextLine; let line = CAShapeLayer(), marker = CALayer() }
    private var columns: [Column] = []
    /// The rows of numbers from the top down. The mean and share are left out where they are shown large.
    private var rows: [(label: TextLine, values: [TextLine])] = []
    private var spans: TextLine!
    private let leftRule = CALayer(), headRule = CALayer(), rightRule = CALayer()
    private var large: [(name: TextLine, number: TextLine)] = []
    /// The legend: a strip for one layer, a square for two.
    private let colors = CALayer()
    private var measureName, upName, legendNote, legendMore: TextLine!, marks: [(value: Float, across: TextLine?, up: TextLine)] = []
    private var layout: Layout?
    private var look = Style()
    private var theme: Theme { look.theme }
    private var drawn: (species: [Species], step: ModelStep, window: FieldWindow, revisions: [Int])?
    /// The layers the words are about, kept even while there are no numbers.
    private var arranged: [Species] = []
    private(set) var sparkline = CGRect.zero
    /// The home city, whose own line the chart shows unless the menu chose the global mean.
    private let home: Place?
    private var chartHome: Place? { layout?.arrangement.chart == .home ? home : nil }

    init(pixelsPerPoint: CGFloat, look chosen: Style = Style(), home: Place? = nil) {
        (self.pixelsPerPoint, self.home) = (pixelsPerPoint, home)
        super.init()
        look = chosen
        addSublayer(data)
        addSublayer(statistics)
        [how, left, right, trend].forEach(addSublayer)

        func text(_ string: String = "", in panel: CALayer, size: CGFloat = Layout.text, weight: NSFont.Weight = .regular, alpha: CGFloat = 0.9) -> TextLine {
            let t = TextLine(size: size, weight: weight, alpha: alpha, scale: pixelsPerPoint, theme: theme)
            t.string = string
            panel.addSublayer(t)
            return t
        }
        func heading(_ string: String, in panel: CALayer) -> TextLine { text(string, in: panel, size: 12, weight: .semibold) }
        for (rule, panel) in [(leftRule, data), (headRule, statistics), (rightRule, statistics)] {
            rule.backgroundColor = theme.rule(0.25)
            panel.addSublayer(rule)
        }

        subject = text(in: data, size: 28, alpha: 1)
        makers = [text(in: data, size: 15, weight: .medium, alpha: 1), text(in: data)]
        facts = [("Collection", ""), ("Variable", ""), ("Units", ""), ("Grid", ""), ("Cadence", ""), ("Window", "")]
            .map { (text($0.0, in: data), text($0.1, in: data)) }
        more = text(in: data)
        (collection, measure, measured, cadence) = (facts[0].value, facts[2].name, facts[2].value, facts[4].value)
        method = [heading("HOW IT IS MADE", in: how)] + (0..<4).map { _ in text(in: how) }

        day = text(in: statistics, size: 28, alpha: 1)
        time = text(in: statistics, size: 15, weight: .medium, alpha: 1)
        average = text(in: statistics)
        rows = ["", "", "Where", ""].map { name in
            (text(name, in: statistics), (0..<2).map { _ in text(in: statistics, weight: .medium, alpha: 1) })
        }
        columns = (0..<2).map { i in
            Column(name: text(in: statistics, weight: .medium, alpha: 1), mean: rows[0].values[i], peak: rows[1].values[i], place: rows[2].values[i], share: rows[3].values[i])
        }
        computed = text(in: statistics, alpha: TextLine.quiet)
        spans = heading("", in: trend)
        range = text(in: trend)

        for column in columns {
            let line = column.line
            line.fillColor = nil
            line.lineWidth = 1.6
            line.lineJoin = .round
            line.lineCap = .round
            line.contentsScale = pixelsPerPoint
            column.marker.cornerRadius = 3
            trend.addSublayer(line)
            trend.addSublayer(column.marker)
        }

        large = (0..<2).map { _ in (text(in: right, size: 14, weight: .medium), text(in: right, size: 62, weight: .light, alpha: 1)) }
        (measureName, upName) = (text(in: left, size: 14, weight: .medium), text(in: left))
        (legendNote, legendMore) = (text(in: left), text(in: left))
        colors.cornerRadius = 2
        colors.masksToBounds = true
        colors.borderWidth = 1
        colors.borderColor = theme.rule(0.35)
        left.addSublayer(colors)
    }

    override init(layer: Any) {
        (pixelsPerPoint, home) = (1, nil)
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// The layer's colors from the foot up, over the globe's ocean. With two layers the first goes across, mixed by the rule in the shader.
    static func legendPicture(_ look: Style, _ species: [Species]) -> CGImage? {
        let n = 150, isShared = species.count > 1, columns = isShared ? n : 1
        func ramp(_ layer: SaltLayer) -> [[Float]] {
            (0..<n).map { i in
                var c = [Float](repeating: 0, count: 4)
                salt_color(look.core(layers: species.count), layer, salt_scale_value(layer, Float(i) / Float(n - 1)), &c)
                return c[0..<3].map(toLinear) + [c[3]]
            }
        }
        let first = ramp(species[0].core), up = ramp(species.last!.core), under = look.theme.ocean.map(toLinear)
        var bytes: [UInt8] = []
        for y in (0..<n).reversed() {
            for x in 0..<columns {
                let a = isShared ? first[x] : [0, 0, 0, 0], b = up[y], cover = 1 - (1 - a[3]) * (1 - b[3]), last = Float(n - 1)
                let mine = a[3] * pow(Float(x) / last, 2), theirs = b[3] * pow(Float(y) / last, 2), total = mine + theirs
                for k in 0..<3 {
                    let body = total > 0 ? (a[k] * mine + b[k] * theirs) / total : b[k]
                    bytes.append(UInt8((toSRGB(under[k] * (1 - cover) + body * cover) * 255).rounded()))
                }
                bytes.append(255)
            }
        }
        return CGDataProvider(data: Data(bytes) as CFData).flatMap {
            CGImage(width: columns, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    /// Closes up the rows that are shown large beside the globe and gives their room to the line.
    private func arrange(_ species: Int) {
        guard let layout else { return }
        let isLarge = layout.flanks != nil, width = Layout.labelWidth
        func isOnLeft(_ r: CGRect?) -> Bool { r.map(layout.isOnLeft) ?? false }
        func upper(_ i: Int, _ rule: Int = 2) -> CGFloat { Layout.upperLine(i, ruleAfter: rule) }
        func place(_ rule: CALayer, after line: Int) { rule.frame = CGRect(x: 0, y: upper(line) - 10, width: width, height: 1 / pixelsPerPoint) }

        let isLong = !(more.string as? String ?? "").isEmpty
        // At the right edge of the screen the values end there, like the numbers.
        let isLeft = isOnLeft(layout.data), edge = isLeft ? CATextLayerAlignmentMode.left : .right, column = isLeft ? Self.factColumn : width
        for (i, line) in ([subject!] + makers).enumerated() { line.put(at: isLeft, of: width, baseline: upper(i)) }
        for (i, fact) in facts.enumerated() {
            let y = upper(3 + i + (isLong && i > 1 ? 1 : 0))
            fact.name.put(x: 0, baseline: y)
            fact.value.put(x: column, baseline: y, edge: edge)
        }
        more.put(x: column, baseline: upper(5), edge: edge)
        place(leftRule, after: 2)
        place(headRule, after: 2)

        let middle = width - 128
        // The names of two layers head their columns. Without room for a row of their own they replace the words about the average, which the cadence also says.
        let names = isLarge ? 3 : 2
        for (i, column) in columns.enumerated() { column.name.put(x: species > 1 && i == 0 ? middle : width, baseline: upper(names), edge: .right) }
        for (i, line) in [day!, time!, average!].enumerated() { line.put(at: isOnLeft(layout.statistics), of: width, baseline: upper(i)) }
        let showsDate = layout.shows(.date), showsNumbers = layout.shows(.numbers)
        for t in [day!, time!] { t.isHidden = !showsDate }
        average.isHidden = species > 1 && !isLarge || !showsDate
        headRule.isHidden = !showsDate
        var line = species > 1 ? names : 2
        // The lines this panel has with nothing turned off, so that the chart stays where it is.
        let end = line + (isLarge ? species > 1 ? 3 : 2 : rows.count)
        for (i, row) in rows.enumerated() {
            let isMean = i == 0 || i == 3
            // Without room beside the globe the mean and the share are here, and still belong to the numbers.
            let hidden = isLarge ? i == 0 || i == 3 && species == 1 : !(isMean ? showsNumbers : showsDate)
            row.label.isHidden = hidden
            for (k, value) in row.values.enumerated() { value.isHidden = hidden || k >= species }
            guard !hidden else { continue }
            line += 1
            row.label.put(x: 0, baseline: upper(line))
            for (k, value) in row.values.enumerated() { value.put(x: species > 1 && k == 0 ? middle : width, baseline: upper(line), edge: .right) }
        }
        rightRule.isHidden = isLarge || !showsDate && !showsNumbers
        rightRule.frame = CGRect(x: 0, y: upper(end) - 10, width: width, height: 1 / pixelsPerPoint)
        computed.isHidden = !isLarge
        computed.put(at: isOnLeft(layout.statistics), of: width, baseline: upper(end + 1) - 8)
        for (i, t) in method.enumerated() { t.put(at: isOnLeft(layout.method), of: width, baseline: Layout.lowerLine(i)) }

        // The chart stands on the timeline, or ends in the room the layout leaves under the panel.
        let top = isLarge ? Layout.lowerLine(0) : upper(end + 1) - 8, bottom = isLarge ? -48 : -Layout.chartRoom
        spans.put(x: 0, baseline: top)
        range.put(x: width, baseline: top, edge: .right)
        sparkline = CGRect(x: 0, y: bottom, width: width, height: top - bottom - (isLarge ? 18 : 11))
        for column in columns { column.line.frame = sparkline }

        for (line, part) in zip(Layout.sideLines, large) {
            part.name.put(at: isOnLeft(layout.flanks?.right), of: Layout.side.width, baseline: line.label)
            part.number.put(at: isOnLeft(layout.flanks?.right), of: Layout.side.width, baseline: line.number)
        }
        placeLegend(species, isLeft: layout.flanks.map { layout.isOnLeft($0.left) } ?? true)
    }

    /// The numbers stand on the side of the colors that faces the globe.
    private func placeLegend(_ species: Int, isLeft: Bool) {
        let foot = Layout.legend.lowerBound, height = Layout.legend.upperBound - foot, width = species > 1 ? height : 22
        let start = isLeft ? 0 : Layout.side.width - width, beside = isLeft ? width + 8 : start - 8, edge = isLeft ? CATextLayerAlignmentMode.left : .right
        colors.frame = CGRect(x: start, y: foot, width: width, height: height)
        measureName.put(at: isLeft, of: Layout.side.width, baseline: Layout.sideLines[0].label)
        upName.put(x: beside, baseline: Layout.sideLines[0].number, edge: edge)
        // Two layers have their ticks across under the square too.
        legendNote.put(at: isLeft, of: Layout.side.width, baseline: foot - (species > 1 ? 35 : 23))
        legendMore.put(at: isLeft, of: Layout.side.width, baseline: foot - 23 - 16)
        for mark in marks {
            let t = height * CGFloat(species > 1 ? cbrt(mark.value / Species.sharedTop) : salt_scale_position(arranged[0].core, mark.value))
            mark.across?.put(x: start + t, baseline: foot - 17, edge: t < 1 ? .left : t > height - 1 ? .right : .center)
            mark.up.put(x: beside, baseline: foot + min(max(t - 4.5, 0), height - 9), edge: edge)
        }
    }

    /// The colors, ticks and words of the legend.
    private func showLegend(_ species: [Species]) {
        let first = species[0], isShared = species.count > 1, top = isShared ? Species.sharedTop : first.top
        colors.contents = Self.legendPicture(look, species)
        measureName.say(first.legend.measure)
        upName.say(isShared ? "\(species[1].name) ↑" : "")
        legendNote.say(isShared ? "\(first.name) →" : first.legend.note)
        legendMore.say(isShared ? "" : first.legend.more)
        for mark in marks { mark.across?.removeFromSuperlayer(); mark.up.removeFromSuperlayer() }
        func text(_ value: Float) -> TextLine {
            let t = TextLine(size: 12, scale: pixelsPerPoint, theme: theme)
            t.say(String(format: "%g", value) + (value == top ? "+" : ""))
            left.addSublayer(t)
            return t
        }
        marks = (isShared ? [0, 0.1, top] : first.ticks).map { ($0, isShared ? text($0) : nil, text($0)) }
    }
    private static let factColumn: CGFloat = 82

    func place(_ layout: Layout) {
        self.layout = layout
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        data.isHidden = layout.data == nil || !layout.shows(.dataset)
        statistics.isHidden = layout.statistics == nil || !layout.shows(.date) && (layout.flanks != nil || !layout.shows(.numbers))
        if let r = layout.data { data.frame = r.snapped(to: pixelsPerPoint) }
        if let r = layout.statistics { statistics.frame = r.snapped(to: pixelsPerPoint) }
        how.isHidden = layout.method == nil || !layout.shows(.method)
        left.isHidden = layout.flanks == nil || !layout.shows(.legend)
        right.isHidden = layout.flanks == nil || !layout.shows(.numbers)
        if let r = layout.flanks { (left.frame, right.frame) = (r.left.snapped(to: pixelsPerPoint), r.right.snapped(to: pixelsPerPoint)) }
        arrange(max(arranged.count, 1))
        if let r = layout.method { how.frame = r.snapped(to: pixelsPerPoint) }
        if let r = layout.chart ?? layout.statistics { trend.frame = r.snapped(to: pixelsPerPoint) }
        trend.isHidden = layout.statistics == nil || !layout.shows(.chart)
        CATransaction.commit()
    }

    private func show(_ species: [Species]) {
        arranged = species
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Two layers shown together are of one collection and measured alike.
        let first = species[0], isShared = species.count > 1, colors = look.core(layers: species.count)
        subject.say(isShared ? Show.together.name : first.name)
        subject.foregroundColor = isShared ? theme.ink(1) : first.textColor(in: colors, on: theme)
        collection.say(first.collection)
        let parts = isShared ? species.map { "\($0.variable.uppercased()), \($0.name.lowercased())" } : more.broken(first.variableNote, to: Layout.labelWidth - Self.factColumn)
        facts[1].value.say(parts[0])
        more.say(parts.dropFirst().joined(separator: " "))
        measure.say(first.measure.label)
        measured.say(first.measure.value)
        cadence.say(first.cadence)
        for (line, words) in zip(makers, [first.maker.name, first.maker.place]) { line.say(words) }
        facts[3].value.say(first.grid)
        let counted = first.counted, words = first.method + (layout?.flanks == nil ? [counted.computed] : [])
        computed.say(counted.computed)
        for (row, words) in zip(rows, [counted.mean, counted.peak]) { row.label.say(words) }
        for (i, line) in method.dropFirst().enumerated() { line.say(i < words.count ? words[i] : "") }
        let above = "above " + String(format: "%g", first.shareLevel) + first.shareUnit
        rows[3].label.say("\(counted.area) " + above)
        for (i, column) in columns.enumerated() {
            column.name.isHidden = i >= species.count || !isShared
            column.line.isHidden = i >= species.count
            guard i < species.count else { column.marker.isHidden = true; continue }
            let ink = species[i].textColor(in: colors, on: theme)
            column.name.say(species[i].name)
            column.name.foregroundColor = ink
            // The home's line is in its color. Two of them keep their layers' colors, which tell them apart.
            let ofHome = chartHome != nil && !isShared
            column.line.strokeColor = ofHome ? theme.home : species[i].color(at: species[i].accent, alpha: 0.9, in: colors)
            column.marker.backgroundColor = ofHome ? theme.home : species[i].color(at: 1, alpha: 1, in: colors)
        }
        // The mean of each layer, or the mean of one and the area it covers.
        for (i, part) in large.enumerated() {
            part.name.say(isShared ? "\(species[i].name), global mean" : i == 0 ? counted.mean + (first.shareUnit.isEmpty ? "" : "," + first.shareUnit) : "\(counted.largeArea) " + above)
            part.number.foregroundColor = species[isShared ? i : 0].textColor(in: colors, on: theme)
        }
        showLegend(species)
        arrange(species.count)
        CATransaction.commit()
    }

    @MainActor
    func update(_ moment: Engine.Moment, stats: [StatsCache], homes: [HomeCache] = []) {
        guard !isHidden else { return }
        let species = moment.layers
        if arranged != species { show(species) }
        if opacity != Float(moment.captions) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            opacity = Float(moment.captions)
            CATransaction.commit()
        }
        // With no data yet, the numbers still there belong to another layer.
        let opacity: Float = moment.window == nil || moment.isWaiting ? 0 : 1
        if statistics.opacity != opacity {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for panel in [statistics, trend, right] { panel.opacity = opacity }
            CATransaction.commit()
            drawn = nil
        }
        guard layout?.statistics != nil, !moment.isWaiting, let window = moment.window else { return }
        stats.forEach { $0.prepare(window) }
        let home = homes.count == species.count ? chartHome : nil
        if let home { homes.forEach { $0.prepare(window, at: GridCell(home)) } }
        let revisions = stats.map(\.revision) + (home == nil ? [] : homes.map(\.revision))
        let shown = window.shown(at: moment.phase), step = shown.step
        if let drawn, drawn == (species, step, window, revisions) { return }
        drawn = (species, step, window, revisions)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let isForecast = shown.run != nil, isShared = species.count > 1
        let label = step.labelParts
        day.say((isForecast ? "Forecast, " : "") + label.day)
        time.say(label.time)
        average.say(shown.run != nil && layout?.flanks != nil ? "Run started \(shown.run!.label)" : step.offset == 0 ? "Values at this moment" : "Average over these 3 hours")
        facts[5].value.say(window.run == nil ? "\(FieldWindow.count) fields, \(FieldWindow.days) days" : "\(FieldWindow.days) days, then 5 of forecast")
        for (i, (column, stats)) in zip(columns, stats).enumerated() {
            let now = stats.value(shown)
            let mean = now.map { species[i].mean($0.mean) } ?? "—", share = now.map { String(format: "%.1f%%", $0.shareAbove * 100) } ?? "—"
            column.mean.say(mean)
            large[i].number.say(mean)
            column.peak.say(now.map { species[i].peak($0.max) } ?? "—")
            // Two places side by side leave room for one decimal.
            column.place.say(now.map {
                String(format: isShared ? "%.1f° %@, %.1f° %@" : "%.2f° %@, %.2f° %@", abs($0.maxLatitude), $0.maxLatitude < 0 ? "S" : "N",
                       abs($0.maxLongitude), $0.maxLongitude < 0 ? "W" : "E")
            } ?? "—")
            column.share.say(share)
            if !isShared { large[1].number.say(share) }
        }

        // Two lines share one axis, so their heights compare.
        let all: [[Float?]] = home == nil ? stats.map { stats in window.steps.map { stats.values[$0]?.mean } }
            : homes.map { cache in window.steps.map { cache.values[$0] } }
        func number(_ value: Float) -> String { home == nil ? species[0].mean(value) : species[0].here(value) }
        // The heading says whose line it is, and a long name is cut short before it reaches the range.
        func head(_ words: String) {
            range.say(words)
            let ending = moment.loaded != nil ? ", \(all.map { $0.compactMap { $0 }.count }.min() ?? 0) FIELDS" : ", \(FieldWindow.days) DAYS"
            var name = home?.name.uppercased() ?? species[0].counted.chart
            let room = Layout.labelWidth - (words.isEmpty ? 0 : range.frame.width + 12)
            if home != nil, spans.width(of: name + ending) > room {
                while !name.isEmpty, spans.width(of: name + "…" + ending) > room { name.removeLast() }
                name = name.trimmingCharacters(in: CharacterSet(charactersIn: " ,")) + "…"
            }
            spans.say(name + ending)
        }
        let known = all.joined().compactMap { $0 }
        guard let low = known.min(), let high = known.max() else {
            for column in columns { column.line.path = nil; column.marker.isHidden = true }
            head(home.map { species[0].counts(GridCell($0)) } ?? true ? "" : "—")
            return
        }
        // A dry field at home reads "under 0.1" in the satellite layer, which leaves little room for the name.
        let least = home != nil && !species[0].isModel && number(low) == number(0) ? "up to " : "\(number(low)) to "
        head((isShared ? "Both " : "") + (number(low) == number(high) ? "" : least) + number(high) + (home == nil ? "" : species[0].shareUnit))
        // On the timeline each day of the chart is over its own date, so a forecast shortens it.
        let width = sparkline.width * (layout?.chart == nil ? 1 : window.boundary)
        func point(_ i: Int, _ v: Float) -> CGPoint {
            let y = high > low ? CGFloat((v - low) / (high - low)) : 0.5
            return CGPoint(x: width * CGFloat(i) / CGFloat(FieldWindow.count - 1), y: 2 + y * (sparkline.height - 4))
        }
        for (column, means) in zip(columns, all) {
            let path = CGMutablePath()
            var open = false
            for (i, v) in means.enumerated() {
                guard let v else { open = false; continue }
                if open { path.addLine(to: point(i, v)) } else { path.move(to: point(i, v)) }
                // A field alone between gaps still shows, as a dot.
                if !open { path.addLine(to: point(i, v)) }
                open = true
            }
            column.line.path = path
            // The line is analysis only, so a forecast field has no place on it.
            let i = window.oldest.distance(to: step), now = isForecast ? nil : means[i]
            column.marker.isHidden = now == nil
            if let now {
                let p = point(i, now)
                column.marker.frame = CGRect(x: p.x - 3, y: sparkline.minY + p.y - 3, width: 6, height: 6)
            }
        }
    }
}
