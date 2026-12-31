import AppKit
import SaltCore

extension CATextLayer {
    static func label(size: CGFloat, weight: NSFont.Weight, alpha: CGFloat, align: CATextLayerAlignmentMode, scale: CGFloat) -> CATextLayer {
        let t = CATextLayer()
        t.style(size: size, weight: weight, alpha: alpha, align: align, scale: scale)
        return t
    }

    func style(size: CGFloat, weight: NSFont.Weight, alpha: CGFloat, align: CATextLayerAlignmentMode, scale: CGFloat) {
        font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
        fontSize = size
        foregroundColor = CGColor(srgbRed: 0.90, green: 0.95, blue: 1, alpha: alpha)
        alignmentMode = align
        contentsScale = scale
    }
}

/// The date timeline, color scale and credit.
final class LabelsLayer: CALayer {
    private let date = CATextLayer(), first = CATextLayer(), last = CATextLayer()
    private let credit = CATextLayer(), note = CATextLayer(), sources = CALayer()
    private let track = CALayer(), fill = CALayer(), knob = CALayer()
    /// Only with a forecast: its dashed part of the timeline, the mark where the analysis ends, and the run.
    private let ahead = CAShapeLayer(), aheadFill = CAShapeLayer(), mark = CALayer(), markDate = CATextLayer(), run = CATextLayer()
    private var window: FieldWindow?
    private var drawnTo: CGFloat?
    private let title = CATextLayer(), scaleNote = CATextLayer(), bar = CAGradientLayer()
    private var ticks: [(value: Float, line: CALayer, text: CATextLayer)] = []
    private var timeline = CGRect.zero
    private var layout: Layout?
    private var species: Species?
    private let pixelsPerPoint: CGFloat
    private static let shortCredit = "GEOS-FP: NASA Goddard GMAO · Lights: NASA Earth Observatory"
    private static let estimate = "Model output. Motion between fields is estimated."
    private static let experimental = "Experimental forecast, for research. Motion is estimated."
    /// Short form. About the Data has the full acknowledgements.
    private static let shownCredit = [
        "GEOS-FP: Global Modeling and Assimilation Office,",
        "NASA Goddard Space Flight Center, through NCCS",
        "Lights: NASA Earth Observatory, Black Marble 2016",
        "This app is not made or endorsed by NASA",
    ]
    private var isFull = false

    init(pixelsPerPoint: CGFloat) {
        self.pixelsPerPoint = pixelsPerPoint
        super.init()
        func style(_ t: CATextLayer, _ size: CGFloat, _ weight: NSFont.Weight, _ alpha: CGFloat, _ align: CATextLayerAlignmentMode) {
            t.style(size: size, weight: weight, alpha: alpha, align: align, scale: pixelsPerPoint)
            addSublayer(t)
        }
        style(date, 13, .medium, 0.92, .left)
        style(first, 11, .regular, 0.75, .left)
        style(last, 11, .regular, 0.75, .right)
        style(markDate, 11, .regular, 0.75, .center)
        style(run, 11, .medium, 0.85, .left)
        style(credit, 10, .regular, 0.72, .left)
        style(note, 11, .regular, 0.72, .left)
        style(title, 12, .medium, 0.9, .left)
        style(scaleNote, 11, .regular, 0.72, .left)
        scaleNote.string = "Fixed square-root scale, optical depth at 550 nm"
        addSublayer(sources)
        for (i, line) in (["SOURCES"] + Self.shownCredit).enumerated() {
            let t = CATextLayer.label(size: 11, weight: i == 0 ? .semibold : .regular, alpha: 0.72, align: .left, scale: pixelsPerPoint)
            t.string = line
            t.frame = CGRect(x: 0, y: CGFloat(Self.shownCredit.count - i) * 15 + (i == 0 ? 2 : 0), width: Layout.labelWidth + 12, height: 15)
            sources.addSublayer(t)
        }
        track.backgroundColor = CGColor(srgbRed: 0.7, green: 0.85, blue: 1, alpha: 0.22)
        knob.cornerRadius = 3.5
        for dashed in [ahead, aheadFill] {
            dashed.lineWidth = 2
            dashed.lineDashPattern = [4, 3]
            dashed.contentsScale = pixelsPerPoint
        }
        ahead.strokeColor = CGColor(srgbRed: 0.7, green: 0.85, blue: 1, alpha: 0.5)
        mark.backgroundColor = CGColor(srgbRed: 0.9, green: 0.95, blue: 1, alpha: 0.9)
        [track, ahead, fill, aheadFill, mark, knob].forEach(addSublayer)

        bar.startPoint = CGPoint(x: 0, y: 0.5)
        bar.endPoint = CGPoint(x: 1, y: 0.5)
        bar.cornerRadius = 2
        bar.borderWidth = 1
        bar.borderColor = CGColor(srgbRed: 0.7, green: 0.85, blue: 1, alpha: 0.35)
        addSublayer(bar)

    }

    /// The title, colors and tick marks of one layer.
    private func show(_ species: Species) {
        self.species = species
        title.string = "\(species.name) aerosol optical depth (dimensionless)"
        fill.backgroundColor = species.color(at: 0.8, alpha: 0.75)
        aheadFill.strokeColor = species.color(at: 1, alpha: 0.9)
        knob.borderColor = species.color(at: 1, alpha: 1)
        knob.backgroundColor = species.color(at: 1, alpha: 1)

        let stops = 48
        // Blended in linear light over the globe's own ocean color, as the shader does it.
        func linear(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        func encoded(_ c: Float) -> Float { c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055 }
        bar.colors = (0...stops).map { i -> CGColor in
            let t = Float(i) / Float(stops)
            var c = [Float](repeating: 0, count: 4)
            salt_color(species.core, species.top * t * t, &c)
            let under: [Float] = [0.04, 0.05, 0.11]
            let mixed = (0..<3).map { k in CGFloat(encoded(linear(under[k]) * (1 - c[3]) + linear(c[k]) * c[3])) }
            return CGColor(srgbRed: mixed[0], green: mixed[1], blue: mixed[2], alpha: 1)
        }

        for tick in ticks {
            tick.line.removeFromSuperlayer()
            tick.text.removeFromSuperlayer()
        }
        ticks = species.ticks.map { value in
            let line = CALayer()
            line.backgroundColor = CGColor(srgbRed: 0.9, green: 0.95, blue: 1, alpha: 0.5)
            let text = CATextLayer.label(size: 11, weight: .regular, alpha: 0.8, align: value == 0 ? .left : value == species.top ? .right : .center, scale: pixelsPerPoint)
            text.string = String(format: "%g", value) + (value == species.top ? "+" : "")
            addSublayer(line)
            addSublayer(text)
            return (value, line, text)
        }
        if let layout { place(layout) }
    }

    override init(layer: Any) {
        pixelsPerPoint = 1
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func place(_ layout: Layout) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.layout = layout
        let l = layout.timeline, r = layout.scale
        timeline = l
        date.frame = CGRect(x: l.minX, y: l.minY + 44, width: l.width, height: 18)
        run.frame = CGRect(x: l.minX, y: l.minY + 62, width: l.width, height: 15)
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
        title.frame = CGRect(x: r.minX, y: r.minY + 47, width: r.width, height: 16)
        scaleNote.frame = CGRect(x: r.minX, y: r.minY - 1, width: r.width, height: 14)
        bar.frame = CGRect(x: r.minX, y: r.minY + 34, width: r.width, height: 9)
        for (value, line, text) in ticks {
            let x = r.minX + r.width * CGFloat(salt_scale_position(species?.core ?? SALT_LAYER_SEA_SALT, value))
            line.frame = CGRect(x: min(max(x - 0.5, r.minX), r.maxX - 1), y: r.minY + 30, width: 1, height: 4)
            let left = value == 0 ? r.minX : value == species?.top ? r.maxX - 40 : x - 20
            text.frame = CGRect(x: left, y: r.minY + 15, width: 40, height: 15)
        }
        CATransaction.commit()
    }

    /// Solid for the analysis, dashed for the forecast.
    private func divide() {
        let l = timeline, end = l.width * (window?.boundary ?? 1)
        track.frame = CGRect(x: l.minX, y: l.minY + 34, width: end, height: 2)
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if moment.species != species { show(moment.species) }
        if moment.window != window {
            window = moment.window
            divide()
            drawnTo = nil
        }
        func set(_ layer: CATextLayer, _ text: String) {
            if layer.string as? String != text { layer.string = text }
        }
        let forecast = moment.run != nil
        set(date, (forecast ? "Forecast for " : "") + (moment.label ?? "Waiting for NASA data"))
        set(run, moment.run.map { "Forecast run started \($0.label)" } ?? "")
        set(markDate, moment.window?.newest.dayLabel ?? "")
        set(first, moment.window?.oldest.dayLabel ?? "")
        set(last, moment.window?.last.dayLabel ?? "")
        set(credit, Self.shortCredit)
        set(note, forecast ? Self.experimental : status ?? Self.estimate)
        let x = timeline.width * moment.phase
        // Whole half-points keep this from redrawing on every frame.
        let snapped = (x * 2).rounded() / 2
        if drawnTo != snapped || fill.frame.minX != timeline.minX {
            drawnTo = snapped
            let end = track.frame.width
            fill.frame = CGRect(x: timeline.minX, y: timeline.minY + 34, width: min(snapped, end), height: 2)
            aheadFill.path = Self.dash(snapped - end)
            // Hollow in the forecast.
            knob.borderWidth = forecast ? 1.5 : 0
            knob.backgroundColor = forecast ? .black : moment.species.color(at: 1, alpha: 1)
            knob.frame = CGRect(x: timeline.minX + snapped - 3.5, y: timeline.minY + 31.5, width: 7, height: 7)
        }
        CATransaction.commit()
    }
}
