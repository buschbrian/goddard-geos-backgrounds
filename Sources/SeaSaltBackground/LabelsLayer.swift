import AppKit
import SaltCore

/// One line of text, placed by what is seen: the baseline, and the edge of the first or last glyph.
/// The frame of a text layer has empty space beside the glyphs, more for larger text, so frames in line do not look in line.
final class TextLine: CATextLayer {
    /// For the credit on the glass.
    static let quiet: CGFloat = 0.72
    private var face = NSFont.systemFont(ofSize: 11)
    private var x: CGFloat = 0, baseline: CGFloat = 0, edge = CATextLayerAlignmentMode.left
    /// Words that reach farther than this take more lines, as even as they can be. The baseline is then that of the last.
    var widest: CGFloat? { didSet { if widest != oldValue { settle() } } }
    /// How far the first baseline is over the last.
    private(set) var rise: CGFloat = 0
    var firstBaseline: CGFloat { baseline + rise }

    init(size: CGFloat, weight: NSFont.Weight = .regular, alpha: CGFloat = 0.9, scale: CGFloat, theme: Theme) {
        super.init()
        face = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        (font, fontSize) = (face, size)
        foregroundColor = theme.ink(alpha)
        contentsScale = scale
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Words change at once, never with a fade.
    override func action(forKey event: String) -> CAAction? { nil }

    func put(x: CGFloat, baseline: CGFloat, edge: CATextLayerAlignmentMode = .left) {
        (self.x, self.baseline, self.edge) = (x, baseline, edge)
        settle()
    }

    /// At the left or right edge of a block this wide.
    func put(at isLeft: Bool, of width: CGFloat, baseline: CGFloat) { put(x: isLeft ? 0 : width, baseline: baseline, edge: isLeft ? .left : .right) }

    func resize(_ size: CGFloat) {
        guard size != fontSize else { return }
        face = NSFont(descriptor: face.fontDescriptor, size: size)!
        (font, fontSize) = (face, size)
        settle()
    }

    func say(_ text: String) {
        guard string as? String != text else { return }
        string = text
        settle()
    }

    /// Whole pixels keep the glyphs sharp.
    private func settle() {
        guard let text = string as? String, !text.isEmpty else { return }
        let rows = widest.map { even(text, to: $0) } ?? [text], k = contentsScale
        func up(_ v: CGFloat) -> CGFloat { (v * k).rounded(.up) / k }
        isWrapped = rows.count > 1
        rise = (CGFloat(rows.count - 1) * (face.ascender - face.descender) * k).rounded() / k
        alignmentMode = isWrapped ? edge : .natural
        let height = up(rise + face.ascender - face.descender + 1), top = ((baseline + face.ascender) * k).rounded() / k + rise
        if isWrapped {
            // The layer breaks the words at the same places, for it has the width of the longest line.
            let all = rows.map { Self.line($0, face) }, width = up(all.map { CTLineGetTypographicBounds($0, nil, nil, nil) }.max()! + 0.1)
            let inks = all.map { (CTLineGetBoundsWithOptions($0, .useGlyphPathBounds), CTLineGetTypographicBounds($0, nil, nil, nil)) }
            let start = edge == .right ? x - width + inks.map { $0.1 - $0.0.maxX }.min()! : x - inks.map(\.0.minX).min()!
            frame = CGRect(x: (start * k).rounded() / k, y: top - height, width: width, height: height)
            return
        }
        let line = Self.line(text, face), ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let start = edge == .left ? x - ink.minX : edge == .right ? x - ink.maxX : x - ink.midX
        frame = CGRect(x: (start * k).rounded() / k, y: top - height, width: up(CTLineGetTypographicBounds(line, nil, nil, nil) + 1), height: height)
    }

    func width(of text: String) -> CGFloat { ceil(CTLineGetTypographicBounds(Self.line(text, face), nil, nil, nil) + 1) }

    private static func line(_ text: String, _ face: NSFont) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: face]))
    }

    /// Breaks a text between words so that each line fits.
    func broken(_ text: String, to width: CGFloat) -> [String] {
        var lines: [String] = []
        for word in text.split(separator: " ") {
            if let last = lines.last, CTLineGetTypographicBounds(Self.line("\(last) \(word)", face), nil, nil, nil) <= width { lines[lines.count - 1] += " \(word)" }
            else { lines.append(String(word)) }
        }
        return lines
    }

    /// The same number of lines, in the least width that holds them, so that no word is left alone, and broken after a full stop where that fits.
    private func even(_ text: String, to width: CGFloat) -> [String] {
        var best = broken(text, to: width), at = width - 4
        while best.count > 1, at > width / 3 {
            let next = broken(text, to: at)
            guard next.count == best.count, next.allSatisfy({ CTLineGetTypographicBounds(Self.line($0, face), nil, nil, nil) <= at }) else { break }
            (best, at) = (next, at - 4)
            if next.dropLast().contains(where: { $0.hasSuffix(".") }) { break }
        }
        return best
    }

    /// Stacks the lines that have words, the last at the foot and whole pixels apart. Returns the first baseline.
    @discardableResult static func stack(_ lines: [TextLine], at isLeft: Bool, x: CGFloat, foot: CGFloat, step: CGFloat) -> CGFloat {
        var at = foot, top = foot
        for line in lines.reversed() where !(line.string as? String ?? "").isEmpty {
            line.widest = Layout.side.width
            line.put(x: x, baseline: at, edge: isLeft ? .left : .right)
            top = at + line.rise
            at = top + (step * line.contentsScale).rounded() / line.contentsScale
        }
        return top
    }

    /// From the last baseline of such a stack to its first.
    static func height(_ words: [String], scale: CGFloat, step: CGFloat) -> CGFloat {
        stack(words.map { words in
            let line = TextLine(size: Layout.text, scale: scale, theme: .night)
            line.string = words
            return line
        }, at: true, x: 0, foot: 0, step: step)
    }
}

extension CALayer {
    /// Where the lines of words on it are, at any depth, for layers without a transform inside.
    var lineFrames: [CGRect] {
        if isHidden || opacity == 0 { return [] }
        return (sublayers ?? []).flatMap { layer -> [CGRect] in
            guard let line = layer as? TextLine else { return layer.lineFrames.map { $0.offsetBy(dx: layer.frame.minX, dy: layer.frame.minY) } }
            return line.isHidden || line.opacity == 0 || (line.string as? NSString)?.length ?? 0 == 0 ? [] : [line.frame]
        }
    }
}

extension CGRect {
    /// Moved to a whole pixel, so that what is drawn in it stays sharp.
    func snapped(to pixels: CGFloat) -> CGRect { CGRect(origin: CGPoint(x: (minX * pixels).rounded() / pixels, y: (minY * pixels).rounded() / pixels), size: size) }
}

extension Theme {
    /// WCAG contrast of an opaque sRGB color with the page.
    func contrast(_ color: [CGFloat]) -> CGFloat {
        func light(_ c: [CGFloat]) -> CGFloat {
            let l = c.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
        }
        let a = light(color), b = light([CGFloat(page.0), CGFloat(page.1), CGFloat(page.2)])
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

extension Species {
    /// The layer's color for words, moved toward the ink only as far as easy reading needs.
    func textColor(in style: SaltStyle, on theme: Theme) -> CGColor {
        let own = color(at: accent, alpha: 1, in: style).components!, ink = theme.ink(1).components!
        for step in 0...20 {
            let t = CGFloat(step) / 20, mixed = (0..<3).map { own[$0] * (1 - t) + ink[$0] * t }
            if theme.contrast(mixed) >= 4.5 { return CGColor(srgbRed: mixed[0], green: mixed[1], blue: mixed[2], alpha: 1) }
        }
        return theme.ink(1)
    }
}

/// The date timeline and the full credit, and the color scale where there is no legend beside the globe.
final class LabelsLayer: CALayer {
    /// The date is here only where no panel has it.
    private var date, span, first, last, note, forecastNote, percent: TextLine!, honest: [TextLine] = []
    private let sources = CALayer()
    /// The timeline with its words, and the color scale where there is no legend beside the globe.
    private let dates = CALayer(), key = CALayer()
    /// During a first load, beside the globe, where the main number will be.
    private let loading = CALayer()
    private var loadingName, loadingPercent: TextLine!, loadingCount: [TextLine] = []
    private let track = CALayer(), fill = CALayer(), knob = CALayer()
    /// Only during a first load: which fields are here.
    private let loaded = CAShapeLayer()
    private var drawnLoaded: [ClosedRange<Int>]?
    /// Only with a forecast: its dashed part of the timeline, the mark where the analysis ends, and the run.
    private let ahead = CAShapeLayer(), aheadFill = CAShapeLayer(), mark = CALayer()
    private var markDate, run, banner: TextLine!
    private var needsBanner = false
    private var window: FieldWindow?
    private struct Words: Equatable { let window: FieldWindow?, label: String?, run: ForecastRun?, status: String?, isWaiting: Bool, here: Int? }
    private var written: Words?
    private var drawnTo: CGFloat?
    private var title, scaleNote, scaleDoubt: TextLine!, barNames: [TextLine] = []
    private let bars = [CAGradientLayer(), CAGradientLayer()]
    private var knobColor: CGColor?
    private var ticks: [(value: Float, line: CALayer, text: TextLine)] = []
    private var timeline = CGRect.zero
    /// On an upright screen with nothing under the dates, they end level with the words under the color scale.
    private var isLow: Bool { layout?.statistics != nil && !hasLegend && window?.run == nil && (note.string as? String ?? "").isEmpty }
    private var wasLow = false
    private var layout: Layout?
    private var hasLegend: Bool { layout?.flanks != nil }
    private var species: [Species] = []
    private var top: Float = 1, bottom: Float = 0
    private let pixelsPerPoint: CGFloat, look: Style
    private var theme: Theme { look.theme }
    /// Coastlines, borders and city places are Natural Earth's over the lights too.
    static func earthCredit(_ look: Style) -> String { look.showsLights ? "Lights: NASA Black Marble. Map: Natural Earth" : "Map: Natural Earth" }
    /// Short form. About the Data has the full acknowledgements.
    private static func shownCredit(_ look: Style, _ species: Species = .salt) -> [String] { species.credit.lines + [
        earthCredit(look),
        "This app is not made or endorsed by NASA",
    ] }

    init(pixelsPerPoint: CGFloat, look: Style = Style()) {
        (self.pixelsPerPoint, self.look) = (pixelsPerPoint, look)
        super.init()
        func text(_ size: CGFloat = Layout.text, _ weight: NSFont.Weight = .regular, _ alpha: CGFloat = 0.9) -> TextLine {
            TextLine(size: size, weight: weight, alpha: alpha, scale: pixelsPerPoint, theme: look.theme)
        }
        (date, span, percent, run) = (text(17, .medium, 1), text(14, .medium, 1), text(Layout.text, .medium, 1), text(Layout.text, .medium))
        (first, last, markDate, note) = (text(), text(), text(), text(12))
        forecastNote = text()
        forecastNote.string = Species.forecast
        honest = (0..<3).map { _ in text() }
        banner = text(30, .medium)
        (title, scaleNote, scaleDoubt) = (text(14, .medium), text(), text())
        barNames = [text(Layout.text, .medium), text(Layout.text, .medium)]
        (loadingName, loadingPercent) = (text(14, .medium), text(Layout.number, .light, 1))
        loadingCount = (0..<3).map { _ in text(14, .medium) }
        [dates, key].forEach(addSublayer)
        for t in [date, span, percent, run, first, last, markDate] { dates.addSublayer(t!) }
        for t in [note, forecastNote] + honest { addSublayer(t!) }
        for t in [title, scaleNote, scaleDoubt] + barNames { key.addSublayer(t!) }
        addSublayer(banner)
        for t in [loadingName!, loadingPercent!] + loadingCount { loading.addSublayer(t) }
        banner.string = "Forecast"
        banner.isHidden = true
        loading.isHidden = true
        addSublayer(loading)
        addSublayer(sources)
        for (i, line) in (["SOURCES"] + Self.shownCredit(look)).enumerated() {
            let t = i == 0 ? text(12, .semibold) : text()
            t.string = line
            sources.addSublayer(t)
        }
        track.backgroundColor = theme.rule(0.22)
        knob.cornerRadius = 4
        for dashed in [ahead, aheadFill] {
            dashed.lineWidth = 2
            dashed.lineDashPattern = [4, 3]
            dashed.contentsScale = pixelsPerPoint
        }
        ahead.strokeColor = theme.rule(0.5)
        mark.backgroundColor = theme.ink(0.9)
        loaded.lineWidth = 2
        loaded.contentsScale = pixelsPerPoint
        [track, loaded, ahead, fill, aheadFill, mark, knob].forEach(dates.addSublayer)

        for bar in bars {
            bar.startPoint = CGPoint(x: 0, y: 0.5)
            bar.endPoint = CGPoint(x: 1, y: 0.5)
            bar.cornerRadius = 2
            bar.borderWidth = 1
            bar.borderColor = theme.rule(0.35)
            key.addSublayer(bar)
        }
    }

    /// In a narrow column the name of an office that goes on in the next line is one text.
    private static func stackedCredit(_ look: Style, _ species: Species) -> [String] {
        shownCredit(look, species).reduce(into: []) { all, next in if all.last?.hasSuffix(",") == true { all[all.count - 1] += " " + next } else { all.append(next) } }
    }
    /// For the words that stand on the sources where both are narrow: how high those reach over their foot, with what is between the two blocks.
    static func overSources(_ look: Style, _ species: Species, scale: CGFloat, in layout: Layout) -> CGFloat {
        Layout.noteLine + TextLine.height(stackedCredit(look, species), scale: scale, step: layout.step) + layout.headed + layout.between
    }

    /// The title, colors and tick marks of one layer, or of two on one scale.
    private func show(_ species: [Species], top shared: Float?) {
        self.species = species
        let first = species[0], isShared = species.count > 1, colors = look.core(layers: species.count)
        (top, bottom) = (shared ?? first.top, isShared ? 0 : first.bottom)
        title.say(first.legend.measure)
        scaleDoubt.say(first.isChecked ? "" : Species.uncheckedScale)
        loadingPercent.foregroundColor = isShared ? theme.ink(1) : first.textColor(in: colors, on: theme)
        fill.backgroundColor = isShared ? theme.ink(0.65) : first.color(at: first.accent, alpha: 0.75, in: colors)
        let end = isShared ? theme.ink(1) : first.color(at: 1, alpha: 1, in: colors)
        loaded.strokeColor = fill.backgroundColor
        aheadFill.strokeColor = end.copy(alpha: 0.9)
        knob.borderColor = end
        knob.backgroundColor = end
        knobColor = end
        for i in bars.indices {
            if i < species.count { barNames[i].say(species[i].name) }
        }

        let stops = 48
        // Blended in linear light over the globe's own ocean color, as the shader does it.
        for (bar, species) in zip(bars, species) {
            bar.colors = (0...stops).map { species.overOcean(at: Float($0) / Float(stops), in: colors, on: theme) }
        }

        for tick in ticks {
            tick.line.removeFromSuperlayer()
            tick.text.removeFromSuperlayer()
        }
        ticks = (isShared ? Species.sharedTicks : first.ticks).map { value in
            let line = CALayer()
            line.backgroundColor = theme.ink(0.5)
            let text = TextLine(size: 12, scale: pixelsPerPoint, theme: theme)
            text.string = String(format: "%g", value) + (value == top && !first.isBounded ? "+" : "")
            key.addSublayer(line)
            key.addSublayer(text)
            return (value, line, text)
        }
        drawnTo = nil
        if let layout { place(layout) }
    }

    override init(layer: Any) {
        (pixelsPerPoint, look) = (1, Style())
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func place(_ layout: Layout) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.layout = layout
        let l = layout.timeline.offsetBy(dx: 0, dy: isLow ? Layout.noteLine - Layout.dateLine : 0), r = layout.scale(bars: max(species.count, 1))
        (timeline, wasLow) = (l, isLow)
        // Under the chart the line of words above the timeline is empty. Elsewhere it starts at the edge of the screen.
        let isLeft = hasLegend || layout.isOnLeft(l), near = isLeft ? l.minX : l.maxX, far = isLeft ? l.maxX : l.minX
        let start = isLeft ? CATextLayerAlignmentMode.left : .right, end = isLeft ? CATextLayerAlignmentMode.right : .left
        date.put(x: near, baseline: l.minY + Layout.titleLine, edge: start)
        span.put(x: near, baseline: l.minY + Layout.titleLine, edge: start)
        // Under the chart the line has no heading of its own, and the date names the run. Without panels the run is under the large word Forecast.
        percent.put(x: hasLegend ? l.midX : far, baseline: l.minY + (hasLegend ? Layout.dateLine : Layout.titleLine), edge: hasLegend ? .center : end)
        run.isHidden = hasLegend
        if layout.statistics == nil { run.put(x: layout.isOnLeft(r) ? r.minX : r.maxX, baseline: r.maxY + 4, edge: layout.isOnLeft(r) ? .left : .right) } else { run.put(x: near, baseline: l.minY + Layout.titleLine, edge: start) }
        tellForecast()
        key.isHidden = hasLegend || !layout.shows(.legend)
        for i in bars.indices { (bars[i].isHidden, barNames[i].isHidden) = (i >= species.count, species.count < 2) }
        divide()
        first.put(x: l.minX, baseline: l.minY + Layout.dateLine)
        last.put(x: l.maxX, baseline: l.minY + Layout.dateLine, edge: .right)
        note.put(x: layout.isOnLeft(l) ? l.minX : l.maxX, baseline: l.minY + Layout.noteLine, edge: layout.isOnLeft(l) ? .left : .right)
        // Without How it is made its last lines stay where they were. The numbers need theirs only where there are numbers.
        let lasting = species.first?.lasting(withNumbers: layout.shows(.numbers) || layout.shows(.chart)) ?? []
        for (i, t) in honest.enumerated() {
            t.say(i < lasting.count ? lasting[i] : "")
            t.isHidden = layout.method == nil || layout.shows(.method) || !layout.showsAny
            t.widest = nil
            guard let block = layout.method, !layout.isStacked else { continue }
            t.put(x: layout.isOnLeft(block) ? block.minX : block.maxX, baseline: block.minY + Layout.lowerLine((hasLegend ? 4 : 3) - lasting.count + i), edge: layout.isOnLeft(block) ? .left : .right)
        }
        if layout.isStacked, let s = layout.sources { TextLine.stack(honest, at: layout.isOnLeft(s), x: layout.isOnLeft(s) ? s.minX : s.maxX, foot: s.minY + Self.overSources(look, species.first ?? .salt, scale: pixelsPerPoint, in: layout), step: layout.step) }
        sources.isHidden = !layout.hasFullCredit
        if let s = layout.sources {
            sources.frame = s.snapped(to: pixelsPerPoint)
            let first = species.first ?? .salt, words = layout.isStacked ? Self.stackedCredit(look, first) : Self.shownCredit(look, first), lines = (sources.sublayers ?? []).compactMap { $0 as? TextLine }, isLeft = layout.isOnLeft(s)
            for (i, line) in lines.enumerated() {
                if i > 0 { line.say(i <= words.count ? words[i - 1] : "") }
                line.widest = nil
                line.put(at: isLeft, of: s.width, baseline: Layout.lowerLine(i))
            }
            if layout.isStacked { lines[0].put(at: isLeft, of: s.width, baseline: TextLine.stack(Array(lines.dropFirst()), at: isLeft, x: isLeft ? 0 : s.width, foot: Layout.noteLine, step: layout.step) + layout.headed) }
        }
        if let side = layout.flanks?.right {
            loading.frame = side.snapped(to: pixelsPerPoint)
            let y = Layout.sideLines[0]
            let isLeft = layout.isOnLeft(side)
            loadingName.put(at: isLeft, of: side.width, baseline: y.label)
            loadingPercent.put(at: isLeft, of: side.width, baseline: y.number)
            for (i, line) in loadingCount.enumerated() { line.put(at: isLeft, of: side.width, baseline: y.number - 26 - CGFloat(i) * Layout.line) }
        }
        // The panel says Forecast itself. With no panels the globe may be close, so keep to the edge of the screen.
        needsBanner = layout.method == nil
        banner.put(x: layout.isOnLeft(r) ? r.minX : r.maxX, baseline: r.maxY + 22, edge: layout.isOnLeft(r) ? .left : .right)
        let titleLine = r.minY + Layout.titleLine + Layout.barRoom(max(species.count, 1))
        let isScaleLeft = layout.isOnLeft(r)
        title.put(x: isScaleLeft ? r.minX : r.maxX, baseline: titleLine, edge: isScaleLeft ? .left : .right)
        scaleDoubt.put(x: isScaleLeft ? r.minX : r.maxX, baseline: titleLine + Layout.line, edge: isScaleLeft ? .left : .right)
        // Where nothing else can say that faint satellite rain is a minimum, this does.
        if !species.isEmpty { scaleNote.say(layout.data == nil && !species[0].isModel ? "\(theme.more), faint may be too low" : Species.words(species, theme).note) }
        scaleNote.put(x: isScaleLeft ? r.minX : r.maxX, baseline: r.minY + Layout.noteLine, edge: isScaleLeft ? .left : .right)
        // The first bar is on top. Two bars leave room for their names.
        let left = species.count > 1 ? r.minX + 62 : r.minX, width = r.maxX - left
        for (i, bar) in bars.enumerated() {
            let middle = r.minY + Layout.track + CGFloat(max(species.count - 1 - i, 0)) * Layout.barHeight
            bar.frame = CGRect(x: left, y: middle - 6.5, width: width, height: species.count > 1 ? 13 : Layout.flatBar)
            barNames[i].put(x: r.minX, baseline: middle - 4)
        }
        for (value, line, text) in ticks {
            let x = left + width * CGFloat(species.count == 1 ? salt_scale_position(species[0].core, value) : cbrt(value / top))
            line.frame = CGRect(x: min(max(x - 0.5, left), r.maxX - 1), y: r.minY + Layout.track - 10.5, width: 1, height: 4)
            text.put(x: value == bottom ? left : value == top ? r.maxX : x, baseline: r.minY + Layout.dateLine, edge: value == bottom ? .left : value == top ? .right : .center)
        }
        CATransaction.commit()
    }

    /// Wherever a forecast is drawn, on the globe or on the timeline, this says that it is experimental. Only with no panel and no timeline does ForecastWord say it.
    private func tellForecast() {
        guard let layout else { return }
        let hasDates = !dates.isHidden, isSmall = layout.statistics == nil, l = timeline, isLeft = layout.isOnLeft(l)
        forecastNote.isHidden = window?.run == nil || !hasDates && (written?.run == nil || !layout.showsAny && !isSmall)
        forecastNote.say(hasDates ? Species.forecast : Species.forecastAlone)
        // Beside the dashed part: between the chart and the line, or under the dates, or over them where that line is taken.
        if hasLegend { forecastNote.put(x: l.maxX, baseline: l.minY + Layout.titleLine, edge: .right) }
        else { forecastNote.put(x: isLeft ? l.minX : l.maxX, baseline: l.minY + (isSmall || !(note.string as? String ?? "").isEmpty ? Layout.titleLine + Layout.line : Layout.noteLine), edge: isLeft ? .left : .right) }
    }

    /// Solid for the analysis, dashed for the forecast.
    private func divide() {
        let l = timeline, end = l.width * (window?.boundary ?? 1)
        track.frame = CGRect(x: l.minX, y: l.minY + Layout.track - 1, width: end, height: 2)
        loaded.frame = CGRect(x: l.minX, y: l.minY + Layout.track - 1, width: l.width, height: 2)
        drawnLoaded = nil
        let hidden = window?.run == nil
        for layer in [ahead, aheadFill, mark, markDate!] { layer.isHidden = hidden }
        guard !hidden else { return }
        for dashed in [ahead, aheadFill] { dashed.frame = CGRect(x: l.minX + end, y: l.minY + Layout.track - 1, width: l.width - end, height: 2) }
        ahead.path = Self.dash(l.width - end)
        mark.frame = CGRect(x: l.minX + end - 0.75, y: l.minY + Layout.track - 6, width: 1.5, height: 12)
        // Clear of the last date by more than the width of a letter.
        markDate.put(x: min(l.minX + end, l.maxX - last.width(of: window!.last.dayLabel) - 16), baseline: l.minY + Layout.dateLine, edge: .right)
    }

    private static func dash(_ width: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 3, y: 1))
        p.addLine(to: CGPoint(x: max(width, 3), y: 1))
        return p
    }

    func update(_ moment: Engine.Moment, status: String?) {
        // The forecast has its own fields and is not part of what a first load waits for.
        let here = moment.loaded.map { $0.map { max(min($0.upperBound, FieldWindow.count - 1) - $0.lowerBound + 1, 0) }.reduce(0, +) } ?? (moment.isWaiting ? 0 : nil)
        let words = Words(window: moment.window, label: moment.label, run: moment.run, status: status, isWaiting: moment.isWaiting, here: here)
        // Whole half-points keep this from redrawing on every frame.
        let snapped = (timeline.width * moment.phase * 2).rounded() / 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if moment.layers != species { show(moment.layers, top: moment.top) }
        if moment.window != window {
            window = moment.window
            divide()
            drawnTo = nil
        }
        // A first load says how far it is, whatever is turned off.
        let noDates = !(layout?.shows(.timeline) ?? true) && !moment.isWaiting && moment.loaded == nil
        if dates.isHidden != noDates { dates.isHidden = noDates }
        let noNotes = noDates && !(layout?.showsAny ?? true)
        if note.isHidden != noNotes { note.isHidden = noNotes }
        if opacity != Float(moment.captions) { opacity = Float(moment.captions) }
        if moment.loaded != drawnLoaded {
            drawnLoaded = moment.loaded
            let path = CGMutablePath(), step = timeline.width / CGFloat(moment.window?.intervals ?? 1)
            for range in moment.loaded ?? [] {
                // A field alone is a short mark.
                path.move(to: CGPoint(x: max(CGFloat(range.lowerBound) - 0.4, 0) * step, y: 1))
                path.addLine(to: CGPoint(x: min((CGFloat(range.upperBound) + 0.4) * step, timeline.width), y: 1))
            }
            loaded.path = path
        }
        // What has played says nothing about what is here, so only one of the two is drawn.
        fill.isHidden = moment.loaded != nil
        knob.isHidden = moment.isWaiting
        let forecast = moment.run != nil
        banner.isHidden = !(forecast && needsBanner)
        // Dates are formatted only when something they say has changed, not on every frame.
        if words != written {
            if words.run != written?.run { drawnTo = nil }
            written = words
            let hasPanels = layout?.statistics != nil
            date.say(hasPanels ? "" : moment.label ?? "Waiting for NASA data")
            // Once whole, the chart's heading has the 30 days.
            let days = here == nil && layout?.shows(.chart) == true ? "" : "\(FieldWindow.days) days", ahead = moment.window?.run == nil ? "" : days.isEmpty ? "5 days of forecast at the end" : ", then 5 of forecast"
            span.say(!hasPanels ? "" : moment.label == nil ? "Waiting for NASA data" : hasLegend || forecast ? "" : days + ahead)
            run.say(moment.run?.words ?? "")
            markDate.say(moment.window?.newest.dayLabel ?? "")
            first.say(moment.window?.oldest.dayLabel ?? "")
            last.say(moment.window?.last.dayLabel ?? "")
            let isBeside = moment.isWaiting && layout?.flanks != nil
            tell(here, of: moment.layers, problem: status.flatMap { $0.hasPrefix("Loading") ? nil : $0 }, beside: isBeside, else: hasPanels ? "" : moment.species.small)
            tellForecast()
            if let layout, isLow != wasLow {
                place(layout)
                drawnTo = nil
            }
        }
        if drawnTo != snapped {
            drawnTo = snapped
            let end = track.frame.width
            fill.frame = CGRect(x: timeline.minX, y: timeline.minY + Layout.track - 1, width: min(snapped, end), height: 2)
            aheadFill.path = Self.dash(snapped - end)
            // Hollow in the forecast.
            knob.borderWidth = forecast ? 1.5 : 0
            knob.backgroundColor = forecast ? theme.pageColor : knobColor
            knob.frame = CGRect(x: timeline.minX + snapped - 4, y: timeline.minY + Layout.track - 4, width: 8, height: 8)
        }
        CATransaction.commit()
    }

    /// How much of a first load is here: large beside the globe while there is nothing else to show, else at the timeline.
    private func tell(_ here: Int?, of layers: [Species], problem: String?, beside: Bool, else usual: String) {
        loading.isHidden = !beside
        let name = layers.count > 1 ? Show.together.name : layers[0].name
        let share = here.map { "\($0 * 100 / FieldWindow.count)%" } ?? "", count = here.map { "\($0) of \(FieldWindow.count) fields" } ?? ""
        percent.say(beside || here == nil ? "" : share)
        note.say(beside || here == nil ? usual : problem ?? "Loading \(name.lowercased()), \(count)")
        note.foregroundColor = theme.ink(beside || here == nil ? 0.9 : 1)
        guard beside else { return }
        loadingName.say(problem == nil ? "Loading \(name.lowercased())" : "\(name) so far")
        loadingPercent.say(share)
        let lines = [count] + (problem.map { loadingCount[0].broken($0, to: Layout.side.width) } ?? [])
        for (i, line) in loadingCount.enumerated() { line.say(i < lines.count ? lines[i] : "") }
    }
}
