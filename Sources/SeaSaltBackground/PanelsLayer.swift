import AppKit
import SaltCore

/// Left of the globe, from the top: what is shown, how to read it and how it is made. Right: when, how much, and the 30 days.
final class PanelsLayer: CALayer {
    private let data = CALayer(), statistics = CALayer(), how = CALayer(), left = CALayer(), right = CALayer(), trend = CALayer()
    private let pixelsPerPoint: CGFloat
    private var subject, plain, model, day, time, average, run, spans, range: TextLine!
    private var hasForecast = false
    /// Dataset Details, under a rule on the left. A long value takes a second line.
    private var facts: [(name: TextLine, value: TextLine)] = []
    private var method: [TextLine] = []
    /// One layer's numbers and its line. The second is for a layer shown at the same time.
    private struct Column { let name, mean, peak, share: TextLine; let line = CAShapeLayer(), marker = CALayer() }
    private var columns: [Column] = []
    /// Without room beside the globe the numbers are rows under the date, in the same order.
    private var rows: [(label: TextLine, values: [TextLine])] = []
    private let leftRule = CALayer(), footRule = CALayer(), headRule = CALayer(), rightRule = CALayer()
    /// Beside the globe, each label over its number. Two layers have their mean large, and two lines under it.
    private var large: [(name: TextLine, number: TextLine)] = [], under: [(share: TextLine, peak: TextLine)] = []
    /// The legend: a strip for one layer, a square for two.
    private let colors = CALayer()
    private var measureName, upName, acrossName: TextLine!, legendNote, legendDoubt: TextLine!, marks: [(value: Float, across: TextLine?, up: TextLine)] = []
    private var layout: Layout?
    /// The card of a satellite stands in the place of Dataset Details.
    var makesRoom = false {
        didSet { if makesRoom != oldValue { CATransaction.begin(); CATransaction.setDisableActions(true); arrange(max(arranged.count, 1)); CATransaction.commit() } }
    }
    private var look = Style()
    private var theme: Theme { look.theme }
    private var drawn: (species: [Species], step: ModelStep, window: FieldWindow, revisions: [Int])?
    private var meanWords = "", shareWords = ""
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
        for (rule, panel) in [(leftRule, data), (footRule, data), (headRule, statistics), (rightRule, statistics)] {
            rule.backgroundColor = theme.rule(0.25)
            panel.addSublayer(rule)
        }

        subject = text(in: data, size: 28, alpha: 1)
        plain = text(in: data, alpha: 1)
        model = text(Species.honesty, in: data, alpha: 1)
        facts = (0..<7).map { _ in (text(in: data), text(in: data)) }
        method = [heading("HOW IT IS MADE", in: how)] + (0..<3).map { _ in text(in: how) }

        day = text(in: statistics, size: 28, alpha: 1)
        time = text(in: statistics, size: 15, weight: .medium, alpha: 1)
        (average, run) = (text(in: statistics), text(in: statistics))
        rows = (0..<4).map { _ in
            (text(in: statistics), (0..<2).map { _ in text(in: statistics, weight: .medium, alpha: 1) })
        }
        columns = (0..<2).map { i in
            Column(name: text(in: statistics, weight: .medium, alpha: 1), mean: rows[0].values[i], peak: rows[2].values[i], share: rows[1].values[i])
        }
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

        large = (0..<3).map { (text(in: right, size: 14, weight: .medium), $0 < 2 ? text(in: right, size: Layout.number, weight: .light, alpha: 1) : text(in: right, size: 24, alpha: 1)) }
        under = (0..<2).map { _ in (text(in: right, size: 12), text(in: right, size: 12)) }
        (measureName, upName) = (text(in: left, size: 14, weight: .medium), text(in: left, size: 12))
        (acrossName, legendNote, legendDoubt) = (text(in: left, size: 12), text(in: left, size: 12), text(in: left, size: 12))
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

    /// Gives each line its place for one layer or two.
    private func arrange(_ species: Int) {
        guard let layout else { return }
        let isLarge = layout.flanks != nil, isPair = species > 1, width = Layout.labelWidth
        func isOnLeft(_ r: CGRect?) -> Bool { r.map(layout.isOnLeft) ?? false }
        func upper(_ i: Int) -> CGFloat { Layout.upperLine(i, ruleAfter: 2) }
        func place(_ rule: CALayer, after line: Int) { rule.frame = CGRect(x: 0, y: upper(line) - 10, width: width, height: 1 / pixelsPerPoint) }

        let showsName = layout.shows(.dataset), showsDetails = layout.shows(.details) && !makesRoom
        // At the right edge of the screen the values end there, like the numbers.
        let isLeft = isOnLeft(layout.data)
        for (i, line) in [subject!, plain!, model!].enumerated() {
            // The last of them stays for as long as there is any panel.
            line.isHidden = !showsName && i < 2
            line.widest = i == 0 ? nil : layout.titleWidth
            line.put(at: isLeft, of: width, baseline: upper(i) - (i == 2 ? plain.rise : 0) - line.rise)
        }
        for (i, fact) in facts.enumerated() {
            for t in [fact.name, fact.value] { t.isHidden = !showsDetails }
            fact.name.put(x: 0, baseline: upper(3 + i))
            fact.value.put(x: isLeft ? Self.factColumn : width, baseline: upper(3 + i), edge: isLeft ? .left : .right)
        }
        leftRule.isHidden = !showsDetails
        place(leftRule, after: 2)
        // Its rows are longer than the narrow columns, so beside the globe it stands between two rules as a table with a width of its own, that of the chart.
        footRule.isHidden = !showsDetails || !isLarge
        place(footRule, after: 2 + facts.count)
        place(headRule, after: 2)

        let onLeft = isOnLeft(layout.statistics), showsDate = layout.shows(.date), showsRows = !isLarge && layout.shows(.numbers)
        for (i, line) in [day!, time!, average!, run!].enumerated() {
            line.isHidden = !showsDate
            // What the values are is under the hours. On an upright screen with two layers there is no line for it, and it is across from them.
            if i == 2, isPair, !isLarge { line.put(at: !onLeft, of: width, baseline: upper(1)) } else { line.put(at: onLeft, of: width, baseline: upper(min(i, 2)) - (i == 3 && isLarge ? Layout.line : 0)) }
        }
        // The labels of one layer stand close beside the numbers. Two layers are a table under their names, small enough for each maximum's place to stand in its own column.
        let edge = onLeft ? CATextLayerAlignmentMode.left : .right
        func reach(_ i: Int) -> CGFloat { width - CGFloat(1 - i) * Self.placeColumn }
        for (i, column) in columns.enumerated() {
            column.name.isHidden = !showsRows || !isPair
            column.name.put(x: reach(i), baseline: upper(2), edge: .right)
        }
        for (i, line) in rows.enumerated() {
            let hidden = !showsRows || i == 3 && !isPair, y = upper(3 + i)
            line.label.isHidden = hidden
            line.label.put(x: isPair ? 0 : onLeft ? Self.numberColumn : width - Self.numberColumn, baseline: y, edge: isPair ? .left : edge)
            for (k, value) in line.values.enumerated() {
                value.isHidden = hidden || k >= species
                if isPair { value.put(x: reach(k), baseline: y, edge: .right) } else { value.put(at: onLeft, of: width, baseline: y) }
            }
            for t in [line.label] + line.values { t.resize(isPair ? 12 : Layout.text) }
        }
        let end = isPair ? 6 : 5
        headRule.isHidden = !showsRows || !showsDate
        rightRule.isHidden = isLarge || !showsDate && !showsRows
        place(rightRule, after: end)
        for (i, t) in method.enumerated() {
            t.widest = nil
            t.put(at: isOnLeft(layout.method), of: layout.method?.width ?? width, baseline: Layout.lowerLine(i))
        }
        if layout.isStacked, let block = layout.method, let foot = layout.sources?.minY {
            let isLeft = layout.isOnLeft(block), x = isLeft ? 0 : block.width, top = TextLine.stack(Array(method.dropFirst()), at: isLeft, x: x, foot: foot + LabelsLayer.overSources(look, arranged.first ?? .salt, scale: pixelsPerPoint, in: layout) - block.minY, step: layout.step)
            method[0].put(at: isLeft, of: block.width, baseline: top + layout.headed)
        }

        // The chart stands on the timeline, or ends in the room the layout leaves under the panel.
        let top = isLarge ? Layout.lowerLine(0) : upper(end + 1) - 8, bottom = isLarge ? hasForecast ? -50 : -66 : -Layout.chartRoom
        spans.put(x: 0, baseline: top)
        range.put(x: width, baseline: top, edge: .right)
        sparkline = CGRect(x: 0, y: bottom, width: width, height: top - bottom - (isLarge ? 18 : 11))
        for column in columns { column.line.frame = sparkline }

        let numbersOnLeft = isOnLeft(layout.flanks?.right), side = Layout.side.width
        for part in large { part.name.widest = side }
        // A label of two lines keeps its distance from the number over it, which goes up with its own.
        let lift = isPair ? 0 : large[1].name.rise
        for (i, part) in large.enumerated() {
            let isShown = i < 2 || !isPair, line = isPair && i < 2 ? (label: Layout.pairLines[i][0], number: Layout.pairLines[i][1]) : Layout.sideLines[i]
            (part.name.isHidden, part.number.isHidden) = (!isShown, !isShown)
            part.name.put(at: numbersOnLeft, of: side, baseline: line.label + (i == 0 ? lift : 0))
            part.number.put(at: numbersOnLeft, of: side, baseline: line.number + (i == 0 ? lift : 0))
        }
        for (line, part) in zip(Layout.pairLines, under) {
            (part.share.isHidden, part.peak.isHidden) = (!isPair, !isPair)
            part.share.put(at: numbersOnLeft, of: side, baseline: line[2])
            part.peak.put(at: numbersOnLeft, of: side, baseline: line[3])
        }
        placeLegend(species, isLeft: layout.flanks.map { layout.isOnLeft($0.left) } ?? true)
    }

    /// The numbers stand on the side of the colors that faces the globe.
    private func placeLegend(_ species: Int, isLeft: Bool) {
        let foot = Layout.legend.lowerBound, height = Layout.legend.upperBound - foot, width = species > 1 ? height : Layout.barWidth
        let start = isLeft ? 0 : Layout.side.width - width, beside = isLeft ? width + 8 : start - 8, edge = isLeft ? CATextLayerAlignmentMode.left : .right
        colors.frame = CGRect(x: start, y: foot, width: width, height: height)
        measureName.put(at: isLeft, of: Layout.side.width, baseline: Layout.sideLines[0].label)
        upName.put(x: beside, baseline: Layout.sideLines[0].number, edge: edge)
        // Two layers have their ticks across under the square too, with the name beside them.
        acrossName.put(x: beside, baseline: foot - 17, edge: edge)
        legendNote.put(at: isLeft, of: Layout.side.width, baseline: foot - (species > 1 ? 35 : 23))
        legendDoubt.put(at: isLeft, of: Layout.side.width, baseline: foot - 39)
        if let first = arranged.first, let layout {
            // With Dataset Details or a card over the legend there is one line for both.
            let hasRoom = layout.isStacked && layout.titleWidth < Layout.labelWidth
            legendNote.say(hasRoom || species > 1 ? Species.words(arranged, theme).note : first.shortNote(theme, isWide: false))
            legendDoubt.say(hasRoom && !first.isChecked ? Species.uncheckedScale : "")
        }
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
        acrossName.say(isShared ? "\(first.name) →" : "")
        for mark in marks { mark.across?.removeFromSuperlayer(); mark.up.removeFromSuperlayer() }
        func text(_ value: Float) -> TextLine {
            let t = TextLine(size: 12, scale: pixelsPerPoint, theme: theme)
            t.say(String(format: "%g", value) + (value == top && !first.isBounded ? "+" : ""))
            left.addSublayer(t)
            return t
        }
        marks = (isShared ? [0, 0.1, top] : first.ticks).map { ($0, isShared ? text($0) : nil, text($0)) }
    }
    private static let factColumn: CGFloat = 82, numberColumn: CGFloat = 58, placeColumn: CGFloat = 114

    private func sayDetails(_ species: [Species], hasForecast: Bool) {
        let lines = Species.details(species, hasForecast: hasForecast).flatMap { fact in
            fact.value.split(separator: "\n").flatMap { facts[0].value.broken(String($0), to: Layout.labelWidth - Self.factColumn) }.enumerated().map { ($0 == 0 ? fact.name : "", $1) }
        }
        for (i, fact) in facts.enumerated() {
            fact.name.say(i < lines.count ? lines[i].0 : "")
            fact.value.say(i < lines.count ? lines[i].1 : "")
        }
    }

    func place(_ layout: Layout) {
        self.layout = layout
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        data.isHidden = layout.data == nil || !layout.showsAny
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
        plain.say(Species.words(species, theme).plain)
        model.say(first.honesty)
        sayDetails(species, hasForecast: false)
        for (line, words) in zip(method.dropFirst(), first.method) { line.say(words) }
        let level = String(format: "%g", first.shareLevel) + first.shareUnit
        meanWords = first.counted.mean + (first.shareUnit.isEmpty ? "" : ", " + first.shareUnit.trimmingCharacters(in: .whitespaces))
        shareWords = "\(first.counted.share) above " + level
        for (row, words) in zip(rows, [meanWords, shareWords, "Maximum", ""]) { row.label.say(words) }
        for (i, column) in columns.enumerated() {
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
        for (i, part) in large.enumerated() {
            part.name.say(isShared && i < 2 ? "\(species[i].name), global mean" : [meanWords, shareWords, "Maximum"][i])
            part.number.foregroundColor = species[isShared && i < 2 ? i : 0].textColor(in: colors, on: theme)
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
        let label = step.labelParts(hours: species[0].hours)
        day.say((isForecast ? "Forecast, " : "") + label.day)
        time.say(label.time)
        average.say(species[0].span)
        // Without room beside the globe the timeline names it.
        run.say(layout?.flanks != nil ? shown.run?.words ?? "" : "")
        if hasForecast != (window.run != nil) {
            hasForecast = window.run != nil
            arrange(species.count)
        }
        sayDetails(species, hasForecast: window.run != nil)
        for (i, (column, stats)) in zip(columns, stats).enumerated() {
            let now = stats.value(shown)
            let mean = now.map { species[i].mean($0.mean) } ?? "—", share = now.map { String(format: "%.1f%%", $0.shareAbove * 100) } ?? "—"
            let peak = now.map { species[i].peak($0.max) } ?? "—"
            let place = now.map {
                String(format: "%.1f° %@, %.1f° %@", abs($0.maxLatitude), $0.maxLatitude < 0 ? "S" : "N", abs($0.maxLongitude), $0.maxLongitude < 0 ? "W" : "E")
            }
            for (line, words) in [(column.mean, mean), (column.share, share), (column.peak, peak), (rows[3].values[i], isShared ? place ?? "—" : ""), (large[i].number, mean)] { line.say(words) }
            if isShared {
                under[i].share.say("\(shareWords): \(share)")
                under[i].peak.say("Maximum: \(peak)" + (place.map { " at \($0)" } ?? ""))
            } else {
                large[1].number.say(share)
                large[2].number.say(peak)
                for label in [large[2].name, rows[2].label] { label.say("Maximum" + ((species[0].isBounded ? nil : place).map { " at \($0)" } ?? "")) }
            }
        }

        // Two lines share one axis, so their heights compare.
        let all: [[Float?]] = home == nil ? stats.map { stats in window.steps.map { stats.values[$0]?.mean } }
            : homes.map { cache in window.steps.map { cache.values[$0] } }
        func number(_ value: Float) -> String { home == nil ? species[0].mean(value) : species[0].here(value) }
        // The heading says whose line it is, and a long name is cut short before it reaches the range.
        let isCounted = home.map { species[0].counts(GridCell($0)) } ?? true
        func head(_ words: String) {
            range.say(words)
            let ending = !isCounted ? "" : moment.loaded != nil ? ", \(all.map { $0.compactMap { $0 }.count }.min() ?? 0) FIELDS" : ", \(FieldWindow.days) DAYS"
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
            head(isCounted ? "" : "No estimate past 60° \(home!.latitude < 0 ? "S" : "N")")
            return
        }
        // A dry field at home reads "under 0.1" in the satellite layer, which leaves little room for the name. Above that and under 0.1 even the strongest is a minimum.
        let isSeen = home != nil && !species[0].isModel, isMinimum = isSeen && number(high) != number(0) && high < 0.1
        let least = isMinimum ? "peak " : isSeen && number(low) == number(0) ? "up to " : "\(number(low)) to "
        head((isShared ? "Both " : "") + (number(low) == number(high) && !isMinimum ? "" : least) + number(high) + (isMinimum ? "+" : "") + (home == nil ? "" : species[0].shareUnit))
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
