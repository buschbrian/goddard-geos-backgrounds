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
    private let title = CATextLayer(), scaleNote = CATextLayer(), bars = [CAGradientLayer(), CAGradientLayer()]
    private let barNames = [CATextLayer(), CATextLayer()]
    private var ticks: [(value: Float, line: CALayer, text: CATextLayer)] = []
    private var timeline = CGRect.zero
    private var layout: Layout?
    private var species: [Species] = []
    private var top: Float = 1
    private let pixelsPerPoint: CGFloat
    private static let shortCredit = "GEOS-FP: NASA Goddard GMAO · Lights: NASA Earth Observatory"
    private static let estimate = "Model output. Motion between fields is estimated."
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
        style(credit, 10, .regular, 0.72, .left)
        style(note, 11, .regular, 0.72, .left)
        style(title, 12, .medium, 0.9, .left)
        style(scaleNote, 11, .regular, 0.72, .left)
        barNames.forEach { style($0, 11, .medium, 0.85, .left) }
        addSublayer(sources)
        for (i, line) in (["SOURCES"] + Self.shownCredit).enumerated() {
            let t = CATextLayer.label(size: 11, weight: i == 0 ? .semibold : .regular, alpha: 0.72, align: .left, scale: pixelsPerPoint)
            t.string = line
            t.frame = CGRect(x: 0, y: CGFloat(Self.shownCredit.count - i) * 15 + (i == 0 ? 2 : 0), width: Layout.labelWidth + 12, height: 15)
            sources.addSublayer(t)
        }
        track.backgroundColor = CGColor(srgbRed: 0.7, green: 0.85, blue: 1, alpha: 0.22)
        knob.cornerRadius = 3.5
        [track, fill, knob].forEach(addSublayer)

        for bar in bars {
            bar.startPoint = CGPoint(x: 0, y: 0.5)
            bar.endPoint = CGPoint(x: 1, y: 0.5)
            bar.cornerRadius = 2
            bar.borderWidth = 1
            bar.borderColor = CGColor(srgbRed: 0.7, green: 0.85, blue: 1, alpha: 0.35)
            addSublayer(bar)
        }

    }

    /// The title, colors and tick marks of one layer, or of two on one scale.
    private func show(_ species: [Species], top shared: Float?) {
        self.species = species
        let first = species[0], isShared = species.count > 1
        top = shared ?? first.top
        title.string = isShared ? "Aerosol optical depth (dimensionless)" : "\(first.name) aerosol optical depth (dimensionless)"
        scaleNote.string = isShared ? "One square-root scale for both, at 550 nm" : "Fixed square-root scale, optical depth at 550 nm"
        fill.backgroundColor = isShared ? CGColor(srgbRed: 0.72, green: 0.80, blue: 0.88, alpha: 0.75) : first.color(at: 0.8, alpha: 0.75)
        knob.backgroundColor = isShared ? CGColor(srgbRed: 0.90, green: 0.95, blue: 1, alpha: 1) : first.color(at: 1, alpha: 1)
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
                salt_color(species.core, species.top * t * t, &c)
                let under: [Float] = [0.04, 0.05, 0.11]
                let mixed = (0..<3).map { k in CGFloat(encoded(linear(under[k]) * (1 - c[3]) + linear(c[k]) * c[3])) }
                return CGColor(srgbRed: mixed[0], green: mixed[1], blue: mixed[2], alpha: 1)
            }
        }

        for tick in ticks {
            tick.line.removeFromSuperlayer()
            tick.text.removeFromSuperlayer()
        }
        ticks = (isShared ? Species.sharedTicks : first.ticks).map { value in
            let line = CALayer()
            line.backgroundColor = CGColor(srgbRed: 0.9, green: 0.95, blue: 1, alpha: 0.5)
            let text = CATextLayer.label(size: 11, weight: .regular, alpha: 0.8, align: value == 0 ? .left : value == top ? .right : .center, scale: pixelsPerPoint)
            text.string = String(format: "%g", value) + (value == top ? "+" : "")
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
        let l = layout.timeline, r = layout.scale(bars: max(species.count, 1))
        timeline = l
        date.frame = CGRect(x: l.minX, y: l.minY + 44, width: l.width, height: 18)
        track.frame = CGRect(x: l.minX, y: l.minY + 34, width: l.width, height: 2)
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
        title.frame = CGRect(x: r.minX, y: r.maxY - 15, width: r.width, height: 16)
        scaleNote.frame = CGRect(x: r.minX, y: r.minY - 1, width: r.width, height: 14)
        // The first bar is on top. Two bars leave room for their names.
        let left = species.count > 1 ? r.minX + 58 : r.minX, width = r.maxX - left
        for (i, bar) in bars.enumerated() {
            let y = r.minY + 34 + CGFloat(max(species.count - 1 - i, 0)) * Layout.barHeight
            bar.frame = CGRect(x: left, y: y, width: width, height: 9)
            barNames[i].frame = CGRect(x: r.minX, y: y - 3, width: 56, height: 15)
        }
        for (value, line, text) in ticks {
            let x = left + width * CGFloat((value / top).squareRoot())
            line.frame = CGRect(x: min(max(x - 0.5, left), r.maxX - 1), y: r.minY + 30, width: 1, height: 4)
            let start = value == 0 ? left : value == top ? r.maxX - 40 : x - 20
            text.frame = CGRect(x: start, y: r.minY + 15, width: 40, height: 15)
        }
        CATransaction.commit()
    }

    func update(_ moment: Engine.Moment, status: String?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if moment.layers != species { show(moment.layers, top: moment.top) }
        func set(_ layer: CATextLayer, _ text: String) {
            if layer.string as? String != text { layer.string = text }
        }
        set(date, moment.label ?? "Waiting for NASA data")
        set(first, moment.window?.oldest.dayLabel ?? "")
        set(last, moment.window?.newest.dayLabel ?? "")
        set(credit, Self.shortCredit)
        set(note, status ?? Self.estimate)
        let x = timeline.width * moment.phase
        // Whole half-points keep this from redrawing on every frame.
        let snapped = (x * 2).rounded() / 2
        if fill.frame.width != snapped || fill.frame.minX != timeline.minX {
            fill.frame = CGRect(x: timeline.minX, y: timeline.minY + 34, width: snapped, height: 2)
            knob.frame = CGRect(x: timeline.minX + snapped - 3.5, y: timeline.minY + 31.5, width: 7, height: 7)
        }
        CATransaction.commit()
    }
}
