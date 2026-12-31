import AppKit
import SaltCore

/// Beside the globe: the main numbers, large, or a key to the colors of two layers. Upper left: what the data is. Upper right: numbers computed from the fields on screen. Above the color scale: how it is made.
final class PanelsLayer: CALayer {
    private let data = CALayer(), statistics = CALayer(), how = CALayer(), left = CALayer(), right = CALayer(), key = CALayer()
    private let pixelsPerPoint: CGFloat
    private var subject, range, collection, measure, measured, cadence, field, numbers, note: TextLine!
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
    private let leftRule = CALayer(), rightRule = CALayer()
    private var large: (meanNote: TextLine, means: [TextLine], share: TextLine, shareNote: TextLine)!
    private let square = CALayer()
    private var keyNames: [TextLine] = [], keyMarks: [(value: Float, across: TextLine, up: TextLine)] = []
    private var layout: Layout?
    private var look = Style()
    private var theme: Theme { look.theme }
    private var drawn: (species: [Species], step: ModelStep, window: FieldWindow, revisions: [Int])?
    /// The layers the words are about, kept even while there are no numbers.
    private var arranged: [Species] = []
    private static let computed = "Computed by this app, area-weighted"
    private var sparkline = CGRect.zero

    init(pixelsPerPoint: CGFloat, look chosen: Style = Style()) {
        self.pixelsPerPoint = pixelsPerPoint
        super.init()
        look = chosen
        addSublayer(data)
        addSublayer(statistics)
        [how, left, right].forEach(addSublayer)

        func text(_ string: String = "", in panel: CALayer, size: CGFloat = Layout.text, weight: NSFont.Weight = .regular, alpha: CGFloat = 0.9) -> TextLine {
            let t = TextLine(size: size, weight: weight, alpha: alpha, scale: pixelsPerPoint, theme: theme)
            t.string = string
            panel.addSublayer(t)
            return t
        }
        func heading(_ string: String, in panel: CALayer) -> TextLine { text(string, in: panel, size: 12, weight: .semibold) }
        func upper(_ i: Int) -> CGFloat { Layout.upperLine(i, ruleAfter: 3) }
        for (rule, panel) in [(leftRule, data), (rightRule, statistics)] {
            rule.backgroundColor = theme.rule(0.25)
            panel.addSublayer(rule)
        }

        subject = text(in: data, size: 28, weight: .semibold, alpha: 1)
        subject.put(x: 0, baseline: upper(0))
        heading("THE DATA", in: data).put(x: 0, baseline: upper(1))
        text("GEOS Forward Processing (GEOS-FP)", in: data, size: 15, weight: .medium, alpha: 1).put(x: 0, baseline: upper(2))
        text("NASA Goddard Space Flight Center", in: data).put(x: 0, baseline: upper(3))
        facts = [("Collection", ""), ("Variable", ""), ("Units", ""), ("Grid", "0.3125° × 0.25°  (1152 × 721)"), ("Cadence", ""), ("Window", "")]
            .map { (text($0.0, in: data), text($0.1, in: data)) }
        more = text(in: data)
        (collection, measure, measured, cadence) = (facts[0].value, facts[2].name, facts[2].value, facts[4].value)
        // The words on the right end at the edge of the screen, as those on the left start there.
        heading("HOW IT IS MADE", in: how).put(x: Layout.labelWidth, baseline: Layout.lowerLine(0), edge: .right)
        method = (0..<4).map { i in
            let t = text(in: how)
            t.put(x: Layout.labelWidth, baseline: Layout.lowerLine(i + 1), edge: .right)
            return t
        }

        field = text("At the time shown", in: statistics, size: 28, weight: .semibold, alpha: 1)
        field.put(x: Layout.labelWidth, baseline: upper(0), edge: .right)
        numbers = heading("THE NUMBERS", in: statistics)
        rows = ["Global mean", "Maximum", "Where", "Area above"].map { name in
            (text(name, in: statistics), (0..<2).map { _ in text(in: statistics, weight: .medium, alpha: 1) })
        }
        columns = (0..<2).map { i in
            Column(name: text(in: statistics, weight: .medium, alpha: 1), mean: rows[0].values[i], peak: rows[1].values[i], place: rows[2].values[i], share: rows[3].values[i])
        }
        spans = heading("GLOBAL MEAN, \(FieldWindow.days) DAYS", in: statistics)
        range = text(in: statistics)
        note = text(Self.computed, in: statistics)

        for column in columns {
            let line = column.line
            line.fillColor = nil
            line.lineWidth = 1.6
            line.lineJoin = .round
            line.lineCap = .round
            line.contentsScale = pixelsPerPoint
            column.marker.cornerRadius = 3
            statistics.addSublayer(line)
            statistics.addSublayer(column.marker)
        }

        large = (text(in: left, size: 14, weight: .medium), (0..<2).map { _ in text(in: left, size: 62, weight: .semibold, alpha: 1) },
                 text(in: right, size: 62, weight: .semibold, alpha: 1), text(in: right, size: 14, weight: .medium))
        // Salt across and dust up, blended as on the globe.
        right.addSublayer(key)
        keyNames = [text("Both together", in: key, size: 14, weight: .medium), text("Sea salt →", in: key), text("Dust ↑", in: key)]
        keyMarks = [(Float(0), "0"), (0.1, "0.1"), (Species.sharedTop, String(format: "%g+", Species.sharedTop))].map { ($0.0, text($0.1, in: key), text($0.1, in: key)) }
        square.contents = Self.keyPicture(look)
        square.cornerRadius = 2
        square.masksToBounds = true
        square.borderWidth = 1
        square.borderColor = theme.rule(0.35)
        key.addSublayer(square)
    }

    override init(layer: Any) {
        pixelsPerPoint = 1
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Both color ramps on their shared scale, mixed by the rule in the shader over the globe's ocean.
    static func keyPicture(_ look: Style) -> CGImage? {
        let n = 96
        func linear(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        func encoded(_ c: Float) -> Float { c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055 }
        func ramp(_ layer: SaltLayer) -> [[Float]] {
            (0..<n).map { i in
                var c = [Float](repeating: 0, count: 4)
                salt_color(look.core(layers: 2), layer, salt_scale_value(layer, Float(i) / Float(n - 1)), &c)
                return c[0..<3].map(linear) + [c[3]]
            }
        }
        let salt = ramp(SALT_LAYER_SEA_SALT), dust = ramp(SALT_LAYER_DUST), under = look.theme.ocean.map(linear)
        var bytes: [UInt8] = []
        for y in (0..<n).reversed() {
            for x in 0..<n {
                let (a, b) = (salt[x], dust[y]), cover = 1 - (1 - a[3]) * (1 - b[3]), last = Float(n - 1)
                let mine = a[3] * pow(Float(x) / last, 2), theirs = b[3] * pow(Float(y) / last, 2), total = mine + theirs
                for k in 0..<3 {
                    let body = total > 0 ? (a[k] * mine + b[k] * theirs) / total : 0
                    bytes.append(UInt8((encoded(under[k] * (1 - cover) + body * cover) * 255).rounded()))
                }
                bytes.append(255)
            }
        }
        return CGDataProvider(data: Data(bytes) as CFData).flatMap {
            CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    /// Closes up the rows that are shown large beside the globe and gives their room to the line.
    private func arrange(_ species: Int) {
        let isLarge = layout?.flanks != nil, width = Layout.labelWidth
        func upper(_ i: Int, _ rule: Int = 3) -> CGFloat { Layout.upperLine(i, ruleAfter: rule) }
        func place(_ rule: CALayer, after line: Int) { rule.frame = CGRect(x: 0, y: upper(line) - 10, width: width, height: 1 / pixelsPerPoint) }

        let isLong = !(more.string as? String ?? "").isEmpty
        for (i, fact) in facts.enumerated() {
            let y = upper(4 + i + (isLong && i > 1 ? 1 : 0))
            fact.name.put(x: 0, baseline: y)
            fact.value.put(x: Self.factColumn, baseline: y)
        }
        more.put(x: Self.factColumn, baseline: upper(6))
        place(leftRule, after: 3)

        let middle = width - 128
        // The names of two layers head their columns, and the heading moves over for them.
        numbers.put(x: species > 1 ? 0 : width, baseline: upper(1), edge: species > 1 ? .left : .right)
        for (i, column) in columns.enumerated() { column.name.put(x: species > 1 && i == 0 ? middle : width, baseline: upper(1), edge: .right) }
        var line = 1
        for (i, row) in rows.enumerated() {
            let hidden = isLarge && (i == 0 || i == 3 && species == 1)
            row.label.isHidden = hidden
            for (k, value) in row.values.enumerated() { value.isHidden = hidden || k >= species }
            guard !hidden else { continue }
            line += 1
            row.label.put(x: 0, baseline: upper(line, line))
            for (k, value) in row.values.enumerated() { value.put(x: species > 1 && k == 0 ? middle : width, baseline: upper(line, line), edge: .right) }
        }
        rightRule.frame = CGRect(x: 0, y: upper(line, line) - 10, width: width, height: 1 / pixelsPerPoint)
        let top = upper(line + 1, line), bottom = upper(isLong || !isLarge ? 10 : 9)
        spans.put(x: 0, baseline: top)
        range.put(x: width, baseline: top, edge: .right)
        note.put(x: width, baseline: bottom, edge: .right)
        sparkline = CGRect(x: 0, y: bottom + 16, width: width, height: top - bottom - 26)
        for column in columns { column.line.frame = sparkline }

        let y = Layout.sideLines(species), edge = Layout.side.width
        large.meanNote.put(x: 0, baseline: y.label)
        for (i, mean) in large.means.enumerated() { mean.put(x: 0, baseline: y.first - CGFloat(i) * Layout.sideStep) }
        large.shareNote.put(x: edge, baseline: y.label, edge: .right)
        large.share.put(x: edge, baseline: y.first, edge: .right)
        placeKey()
    }

    /// The key hangs from the line of the numbers beside it, as large as the room above the text below allows.
    private func placeKey() {
        guard let layout, let side = layout.flanks?.right, let below = layout.method else { return }
        let edge = Layout.side.width, y = Layout.sideLines(2), top = y.first + 44
        let bottom = min(y.first - Layout.sideStep, max(top - 150, below.maxY + 50 - side.minY)), width = top - bottom
        square.frame = CGRect(x: edge - width, y: bottom, width: width, height: width)
        keyNames[0].put(x: edge, baseline: y.label, edge: .right)
        keyNames[1].put(x: edge, baseline: bottom - 34, edge: .right)
        keyNames[2].put(x: edge - width - 8, baseline: y.first, edge: .right)
        for (i, mark) in keyMarks.enumerated() {
            let t = CGFloat(cbrt(mark.value / Species.sharedTop)) * width
            mark.across.put(x: edge - width + t, baseline: bottom - 17, edge: [.left, .center, .right][i])
            mark.up.put(x: edge - width - 8, baseline: bottom + [0, t - 5, width - 9][i], edge: .right)
        }
    }
    private static let factColumn: CGFloat = 82

    func place(_ layout: Layout) {
        self.layout = layout
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        data.isHidden = layout.data == nil
        statistics.isHidden = layout.statistics == nil
        if let r = layout.data { data.frame = r.snapped(to: pixelsPerPoint) }
        if let r = layout.statistics { statistics.frame = r.snapped(to: pixelsPerPoint) }
        how.isHidden = layout.method == nil
        left.isHidden = layout.flanks == nil
        right.isHidden = layout.flanks == nil
        if let r = layout.flanks { (left.frame, right.frame) = (r.left.snapped(to: pixelsPerPoint), r.right.snapped(to: pixelsPerPoint)) }
        arrange(max(arranged.count, 1))
        if let r = layout.method { how.frame = r.snapped(to: pixelsPerPoint) }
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
        let words = first.method
        for (i, line) in method.enumerated() { line.say(i < words.count ? words[i] : "") }
        let above = "above " + String(format: "%g", first.shareLevel) + first.shareUnit
        rows[3].label.say("Area " + above)
        for (i, column) in columns.enumerated() {
            column.name.isHidden = i >= species.count || !isShared
            column.line.isHidden = i >= species.count
            large.means[i].isHidden = i >= species.count
            guard i < species.count else { column.marker.isHidden = true; continue }
            let ink = species[i].textColor(in: colors, on: theme)
            large.means[i].foregroundColor = ink
            column.name.say(species[i].name)
            column.name.foregroundColor = ink
            column.line.strokeColor = species[i].color(at: species[i].accent, alpha: 0.9, in: colors)
            column.marker.backgroundColor = species[i].color(at: 1, alpha: 1, in: colors)
        }
        arrange(species.count)
        large.meanNote.say("Global mean" + (first.shareUnit.isEmpty ? "" : "," + first.shareUnit))
        key.isHidden = !isShared
        large.share.isHidden = isShared
        large.shareNote.isHidden = isShared
        large.share.foregroundColor = first.textColor(in: colors, on: theme)
        large.shareNote.say("Global area " + above)
        CATransaction.commit()
    }

    @MainActor
    func update(_ moment: Engine.Moment, stats: [StatsCache]) {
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
            for panel in [statistics, left, right] { panel.opacity = opacity }
            CATransaction.commit()
            drawn = nil
        }
        guard !statistics.isHidden, !moment.isWaiting, let window = moment.window else { return }
        stats.forEach { $0.prepare(window) }
        let revisions = stats.map(\.revision)
        let shown = window.shown(at: moment.phase), step = shown.step
        if let drawn, drawn == (species, step, window, revisions) { return }
        drawn = (species, step, window, revisions)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let isForecast = shown.run != nil, isShared = species.count > 1
        field.say(isForecast ? "Forecast" : step.offset == 0 ? "At the time shown" : "Over these 3 hours")
        facts[5].value.say(window.run == nil ? "\(FieldWindow.count) fields, \(FieldWindow.days) days" : "\(FieldWindow.days) days, then 5 of forecast")
        note.say(moment.loaded != nil ? "From \(stats.map { stats in window.steps.filter { stats.values[$0] != nil }.count }.min() ?? 0) of \(FieldWindow.count) fields so far"
            : window.run == nil ? Self.computed : isShared ? "Weighted by area. Lines are past days only" : "Area-weighted by this app. Line is past days only")
        for (i, (column, stats)) in zip(columns, stats).enumerated() {
            let now = stats.value(shown)
            let mean = now.map { species[i].mean($0.mean) } ?? "—", share = now.map { String(format: "%.1f%%", $0.shareAbove * 100) } ?? "—"
            column.mean.say(mean)
            large.means[i].say(mean)
            column.peak.say(now.map { species[i].peak($0.max) } ?? "—")
            // Two places side by side leave room for one decimal.
            column.place.say(now.map {
                String(format: isShared ? "%.1f° %@, %.1f° %@" : "%.2f° %@, %.2f° %@", abs($0.maxLatitude), $0.maxLatitude < 0 ? "S" : "N",
                       abs($0.maxLongitude), $0.maxLongitude < 0 ? "W" : "E")
            } ?? "—")
            column.share.say(share)
            if i == 0 { large.share.say(share) }
        }

        // Two lines share one axis, so their heights compare.
        let all = stats.map { stats in window.steps.map { stats.values[$0]?.mean } }
        let known = all.joined().compactMap { $0 }
        guard let low = known.min(), let high = known.max() else {
            for column in columns { column.line.path = nil; column.marker.isHidden = true }
            range.say("")
            return
        }
        range.say((isShared ? "Both " : "") + "\(species[0].mean(low)) to \(species[0].mean(high))")
        func point(_ i: Int, _ v: Float) -> CGPoint {
            let y = high > low ? CGFloat((v - low) / (high - low)) : 0.5
            return CGPoint(x: sparkline.width * CGFloat(i) / CGFloat(FieldWindow.count - 1), y: 2 + y * (sparkline.height - 4))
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
