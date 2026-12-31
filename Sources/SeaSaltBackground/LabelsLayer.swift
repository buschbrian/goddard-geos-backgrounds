import AppKit
import SaltCore

extension CATextLayer {
    static func label(size: CGFloat, weight: NSFont.Weight, alpha: CGFloat, align: CATextLayerAlignmentMode, scale: CGFloat, theme: Theme) -> CATextLayer {
        let t = CATextLayer()
        t.style(size: size, weight: weight, alpha: alpha, align: align, scale: scale, theme: theme)
        return t
    }

    func style(size: CGFloat, weight: NSFont.Weight, alpha: CGFloat, align: CATextLayerAlignmentMode, scale: CGFloat, theme: Theme) {
        font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        fontSize = size
        foregroundColor = theme.ink(alpha)
        alignmentMode = align
        contentsScale = scale
    }
}

/// The date timeline, color scale and credit.
final class LabelsLayer: CALayer {
    private let date = CATextLayer(), first = CATextLayer(), last = CATextLayer()
    private let credit = CATextLayer(), note = CATextLayer(), sources = CALayer()
    private let track = CALayer(), fill = CALayer(), knob = CALayer()
    /// Only during a first load: which fields are here.
    private let loaded = CAShapeLayer()
    private var drawnLoaded: [ClosedRange<Int>]?
    /// Only with a forecast: its dashed part of the timeline, the mark where the analysis ends, and the run.
    private let ahead = CAShapeLayer(), aheadFill = CAShapeLayer(), mark = CALayer(), markDate = CATextLayer(), run = CATextLayer(), banner = CATextLayer()
    private var needsBanner = false
    private var window: FieldWindow?
    private struct Words: Equatable { let window: FieldWindow?, label: String?, run: ForecastRun?, status: String? }
    private var written: Words?
    private var drawnTo: CGFloat?
    private let title = CATextLayer(), scaleNote = CATextLayer(), bars = [CAGradientLayer(), CAGradientLayer()]
    private let barNames = [CATextLayer(), CATextLayer()]
    private var knobColor: CGColor?
    private var ticks: [(value: Float, line: CALayer, text: CATextLayer)] = []
    private var timeline = CGRect.zero
    private var layout: Layout?
    private var species: [Species] = []
    private var top: Float = 1, bottom: Float = 0
    private let pixelsPerPoint: CGFloat, look: Style
    private var theme: Theme { look.theme }
    /// The land outline also comes from the picture of the lights.
    private static func earthCredit(_ look: Style) -> String { look.theme != .day && look.globe == .lights ? "Lights" : "Land" }
    private static let estimate = "Model output. Motion between fields is estimated."
    private static let experimental = "Experimental forecast, for research. Motion is estimated."
    /// Short form. About the Data has the full acknowledgements.
    private static func shownCredit(_ look: Style) -> [String] { [
        "GEOS-FP: Global Modeling and Assimilation Office,",
        "NASA Goddard Space Flight Center, through NCCS",
        "\(earthCredit(look)): NASA Earth Observatory, Black Marble 2016",
        "This app is not made or endorsed by NASA",
    ] }
    private var isFull = false

    init(pixelsPerPoint: CGFloat, look: Style = Style()) {
        (self.pixelsPerPoint, self.look) = (pixelsPerPoint, look)
        super.init()
        func add(_ t: CATextLayer, _ size: CGFloat, _ weight: NSFont.Weight, _ alpha: CGFloat, _ align: CATextLayerAlignmentMode) {
            t.style(size: size, weight: weight, alpha: alpha, align: align, scale: pixelsPerPoint, theme: theme)
            addSublayer(t)
        }
        add(date, 16, .medium, 0.96, .left)
        add(first, 11, .regular, 0.86, .left)
        add(last, 11, .regular, 0.86, .right)
        add(markDate, 11, .regular, 0.86, .center)
        add(run, 11, .medium, 0.85, .left)
        add(banner, 30, .medium, 0.92, .right)
        banner.string = "Forecast"
        banner.isHidden = true
        add(credit, 10, .regular, 0.84, .left)
        add(note, 11, .regular, 0.84, .left)
        add(title, 13, .medium, 0.95, .left)
        add(scaleNote, 11, .regular, 0.84, .left)
        barNames.forEach { add($0, 11, .medium, 0.85, .left) }
        addSublayer(sources)
        let shownCredit = Self.shownCredit(look)
        for (i, line) in (["SOURCES"] + shownCredit).enumerated() {
            let t = CATextLayer.label(size: 11, weight: i == 0 ? .semibold : .regular, alpha: 0.84, align: .left, scale: pixelsPerPoint, theme: theme)
            t.string = line
            t.frame = CGRect(x: 0, y: CGFloat(shownCredit.count - i) * 15 + (i == 0 ? 2 : 0), width: Layout.labelWidth + 12, height: 15)
            sources.addSublayer(t)
        }
        track.backgroundColor = theme.rule(0.22)
        knob.cornerRadius = 3.5
        for dashed in [ahead, aheadFill] {
            dashed.lineWidth = 2
            dashed.lineDashPattern = [4, 3]
            dashed.contentsScale = pixelsPerPoint
        }
        ahead.strokeColor = theme.rule(0.5)
        mark.backgroundColor = theme.ink(0.9)
        loaded.lineWidth = 2
        loaded.contentsScale = pixelsPerPoint
        [track, loaded, ahead, fill, aheadFill, mark, knob].forEach(addSublayer)

        for bar in bars {
            bar.startPoint = CGPoint(x: 0, y: 0.5)
            bar.endPoint = CGPoint(x: 1, y: 0.5)
            bar.cornerRadius = 2
            bar.borderWidth = 1
            bar.borderColor = theme.rule(0.35)
            addSublayer(bar)
        }

    }

    /// The title, colors and tick marks of one layer, or of two on one scale.
    private func show(_ species: [Species], top shared: Float?) {
        self.species = species
        let first = species[0], isShared = species.count > 1, colors = look.core(layers: species.count)
        (top, bottom) = (shared ?? first.top, isShared ? 0 : first.bottom)
        title.string = isShared ? "Aerosol optical depth (dimensionless)" : first.title
        scaleNote.string = isShared ? "One cube-root scale for both, at 550 nm" : first.scaleNote
        fill.backgroundColor = isShared ? theme.ink(0.65) : first.color(at: 0.8, alpha: 0.75, in: colors)
        let end = isShared ? theme.ink(1) : first.color(at: 1, alpha: 1, in: colors)
        loaded.strokeColor = first.color(at: 0.8, alpha: 0.75, in: colors)
        if isShared { loaded.strokeColor = theme.ink(0.65) }
        aheadFill.strokeColor = end.copy(alpha: 0.9)
        knob.borderColor = end
        knob.backgroundColor = end
        knobColor = end
        for i in bars.indices {
            bars[i].isHidden = i >= species.count
            barNames[i].isHidden = !isShared
            if i < species.count { barNames[i].string = species[i].name }
        }

        let stops = 48
        // Blended in linear light over the globe's own ocean color, as the shader does it.
        func linear(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        func encoded(_ c: Float) -> Float { c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055 }
        for (bar, species) in zip(bars, species) {
            bar.colors = (0...stops).map { i -> CGColor in
                let t = Float(i) / Float(stops)
                var c = [Float](repeating: 0, count: 4)
                salt_color(colors, species.core, salt_scale_value(species.core, t), &c)
                let mixed = (0..<3).map { k in CGFloat(encoded(linear(theme.ocean[k]) * (1 - c[3]) + linear(c[k]) * c[3])) }
                return CGColor(srgbRed: mixed[0], green: mixed[1], blue: mixed[2], alpha: 1)
            }
        }

        for tick in ticks {
            tick.line.removeFromSuperlayer()
            tick.text.removeFromSuperlayer()
        }
        ticks = (isShared ? Species.sharedTicks : first.ticks).map { value in
            let line = CALayer()
            line.backgroundColor = theme.ink(0.5)
            let text = CATextLayer.label(size: 11, weight: .regular, alpha: 0.88, align: value == bottom ? .left : value == top ? .right : .center, scale: pixelsPerPoint, theme: theme)
            text.string = String(format: "%g", value) + (value == top ? "+" : "")
            addSublayer(line)
            addSublayer(text)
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
        let l = layout.timeline, r = layout.scale(bars: max(species.count, 1))
        timeline = l
        date.frame = CGRect(x: l.minX, y: l.minY + 44, width: l.width, height: 22)
        run.frame = CGRect(x: l.minX, y: l.minY + 66, width: l.width, height: 15)
        divide()
        first.frame = CGRect(x: l.minX, y: l.minY + 15, width: 100, height: 15)
        last.frame = CGRect(x: l.maxX - 100, y: l.minY + 15, width: 100, height: 15)
        isFull = layout.sources != nil
        sources.isHidden = !isFull
        if let s = layout.sources {
            sources.frame = s
            note.frame = CGRect(x: l.minX, y: l.minY - 1, width: l.width + 20, height: 14)
            credit.isHidden = true
        } else {
            credit.frame = CGRect(x: l.minX, y: l.minY, width: l.width + 40, height: 14)
            note.frame = CGRect(x: l.minX, y: l.minY - 13, width: l.width + 40, height: 14)
            credit.isHidden = false
        }
        // Above how it is made, or above the color scale where there are none.
        let above = (layout.method(bars: max(species.count, 1)) ?? r).maxY + 14
        banner.frame = CGRect(x: r.minX, y: above, width: r.width, height: 38)
        // The panel says Forecast itself. With no panels the globe may be close, so keep to the edge of the screen.
        needsBanner = layout.method == nil
        title.frame = CGRect(x: r.minX, y: r.maxY - 16, width: r.width, height: 18)
        scaleNote.frame = CGRect(x: r.minX, y: r.minY - 1, width: r.width, height: 14)
        // The first bar is on top. Two bars leave room for their names.
        let left = species.count > 1 ? r.minX + 58 : r.minX, width = r.maxX - left
        for (i, bar) in bars.enumerated() {
            let y = r.minY + 34 + CGFloat(max(species.count - 1 - i, 0)) * Layout.barHeight
            bar.frame = CGRect(x: left, y: y, width: width, height: 12)
            barNames[i].frame = CGRect(x: r.minX, y: y - 2, width: 56, height: 15)
        }
        for (value, line, text) in ticks {
            let x = left + width * CGFloat(species.count == 1 ? salt_scale_position(species[0].core, value) : cbrt(value / top))
            line.frame = CGRect(x: min(max(x - 0.5, left), r.maxX - 1), y: r.minY + 30, width: 1, height: 4)
            let start = value == bottom ? left : value == top ? r.maxX - 40 : x - 20
            text.frame = CGRect(x: start, y: r.minY + 15, width: 40, height: 15)
        }
        CATransaction.commit()
    }

    /// Solid for the analysis, dashed for the forecast.
    private func divide() {
        let l = timeline, end = l.width * (window?.boundary ?? 1)
        track.frame = CGRect(x: l.minX, y: l.minY + 34, width: end, height: 2)
        loaded.frame = CGRect(x: l.minX, y: l.minY + 34, width: l.width, height: 2)
        drawnLoaded = nil
        let hidden = window?.run == nil
        for layer in [ahead, aheadFill, mark, markDate] { layer.isHidden = hidden }
        guard !hidden else { return }
        for dashed in [ahead, aheadFill] { dashed.frame = CGRect(x: l.minX + end, y: l.minY + 34, width: l.width - end, height: 2) }
        ahead.path = Self.dash(l.width - end)
        mark.frame = CGRect(x: l.minX + end - 0.75, y: l.minY + 31, width: 1.5, height: 12)
        markDate.frame = CGRect(x: l.minX + end - 30, y: l.minY + 15, width: 60, height: 15)
    }

    private static func dash(_ width: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 3, y: 1))
        p.addLine(to: CGPoint(x: max(width, 3), y: 1))
        return p
    }

    func update(_ moment: Engine.Moment, status: String?) {
        let words = Words(window: moment.window, label: moment.label, run: moment.run, status: status)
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
            written = words
            func set(_ layer: CATextLayer, _ text: String) {
                if layer.string as? String != text { layer.string = text }
            }
            set(date, (forecast ? "Forecast for " : "") + (moment.label ?? "Waiting for NASA data"))
            set(run, moment.run.map { "Forecast run started \($0.label)" } ?? "")
            set(markDate, moment.window?.newest.dayLabel ?? "")
            set(first, moment.window?.oldest.dayLabel ?? "")
            set(last, moment.window?.last.dayLabel ?? "")
            set(credit, "GEOS-FP: NASA Goddard GMAO · \(Self.earthCredit(look)): NASA Earth Observatory")
            set(note, forecast ? Self.experimental : status ?? Self.estimate)
        }
        if drawnTo != snapped {
            drawnTo = snapped
            let end = track.frame.width
            fill.frame = CGRect(x: timeline.minX, y: timeline.minY + 34, width: min(snapped, end), height: 2)
            aheadFill.path = Self.dash(snapped - end)
            // Hollow in the forecast.
            knob.borderWidth = forecast ? 1.5 : 0
            knob.backgroundColor = forecast ? theme.pageColor : knobColor
            knob.frame = CGRect(x: timeline.minX + snapped - 3.5, y: timeline.minY + 31.5, width: 7, height: 7)
        }
        CATransaction.commit()
    }
}
