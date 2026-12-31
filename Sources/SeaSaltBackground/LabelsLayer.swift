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
    private let title = CATextLayer(), bar = CAGradientLayer()
    private var ticks: [(value: Float, line: CALayer, text: CATextLayer)] = []
    private var timeline = CGRect.zero
    private static let shortCredit = "GEOS-FP: NASA Goddard GMAO · Lights: NASA Earth Observatory"
    private static let estimate = "Model output. Motion between fields is estimated by this app."
    /// GMAO's requested acknowledgement, then the Earth Observatory's own image credit.
    static let fullCredit = [
        "The GEOS data used in this project have been provided by",
        "the Global Modeling and Assimilation Office (GMAO) at",
        "NASA Goddard Space Flight Center through the online data",
        "portal in the NASA Center for Climate Simulation.",
        "Lights (Black Marble 2016): NASA Earth Observatory images",
        "by Joshua Stevens, using Suomi NPP VIIRS data from",
        "Miguel Román, NASA GSFC.",
        "This app is not made or endorsed by NASA.",
    ]
    private var isFull = false

    init(pixelsPerPoint: CGFloat) {
        super.init()
        func style(_ t: CATextLayer, _ size: CGFloat, _ weight: NSFont.Weight, _ alpha: CGFloat, _ align: CATextLayerAlignmentMode) {
            t.style(size: size, weight: weight, alpha: alpha, align: align, scale: pixelsPerPoint)
            addSublayer(t)
        }
        style(date, 13, .medium, 0.92, .left)
        style(first, 10, .regular, 0.62, .left)
        style(last, 10, .regular, 0.62, .right)
        style(credit, 10, .regular, 0.55, .left)
        style(note, 10, .regular, 0.55, .left)
        style(title, 11, .medium, 0.85, .left)
        addSublayer(sources)
        for (i, line) in (["SOURCES"] + Self.fullCredit).enumerated() {
            let t = CATextLayer.label(size: 10, weight: i == 0 ? .semibold : .regular, alpha: 0.55, align: .left, scale: pixelsPerPoint)
            t.string = line
            t.frame = CGRect(x: 0, y: CGFloat(Self.fullCredit.count - i) * 13 + (i == 0 ? 2 : 0), width: Layout.labelWidth, height: 14)
            sources.addSublayer(t)
        }
        title.string = "Sea salt aerosol optical depth (dimensionless)"

        track.backgroundColor = CGColor(srgbRed: 0.7, green: 0.85, blue: 1, alpha: 0.22)
        fill.backgroundColor = CGColor(srgbRed: 0.45, green: 0.86, blue: 0.86, alpha: 0.75)
        knob.backgroundColor = CGColor(srgbRed: 0.88, green: 0.99, blue: 0.95, alpha: 1)
        knob.cornerRadius = 3.5
        [track, fill, knob].forEach(addSublayer)

        let stops = 48
        // Blended in linear light over the globe's own ocean color, as the shader does it.
        func linear(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        func encoded(_ c: Float) -> Float { c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055 }
        bar.colors = (0...stops).map { i -> CGColor in
            let t = Float(i) / Float(stops)
            var c = [Float](repeating: 0, count: 4)
            salt_color(0.25 * t * t, &c)
            let under: [Float] = [0.04, 0.05, 0.11]
            let mixed = (0..<3).map { k in CGFloat(encoded(linear(under[k]) * (1 - c[3]) + linear(c[k]) * c[3])) }
            return CGColor(srgbRed: mixed[0], green: mixed[1], blue: mixed[2], alpha: 1)
        }
        bar.startPoint = CGPoint(x: 0, y: 0.5)
        bar.endPoint = CGPoint(x: 1, y: 0.5)
        bar.cornerRadius = 2
        bar.borderWidth = 0.5
        bar.borderColor = CGColor(srgbRed: 0.7, green: 0.85, blue: 1, alpha: 0.35)
        addSublayer(bar)

        for (value, name) in [(0, "0"), (0.01, "0.01"), (0.025, "0.025"), (0.05, "0.05"), (0.1, "0.1"), (0.15, "0.15"), (0.25, "0.25+")] as [(Float, String)] {
            let line = CALayer(), text = CATextLayer()
            line.backgroundColor = CGColor(srgbRed: 0.9, green: 0.95, blue: 1, alpha: 0.5)
            style(text, 10, .regular, 0.75, value == 0 ? .left : value == 0.25 ? .right : .center)
            text.string = name
            addSublayer(line)
            ticks.append((value, line, text))
        }
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("not used") }

    func place(_ layout: Layout) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let l = layout.timeline, r = layout.scale
        timeline = l
        date.frame = CGRect(x: l.minX, y: l.minY + 44, width: l.width, height: 18)
        track.frame = CGRect(x: l.minX, y: l.minY + 34, width: l.width, height: 2)
        first.frame = CGRect(x: l.minX, y: l.minY + 16, width: 100, height: 13)
        last.frame = CGRect(x: l.maxX - 100, y: l.minY + 16, width: 100, height: 13)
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
        title.frame = CGRect(x: r.minX, y: r.minY + 44, width: r.width, height: 15)
        bar.frame = CGRect(x: r.minX, y: r.minY + 28, width: r.width, height: 9)
        for (value, line, text) in ticks {
            let x = r.minX + r.width * CGFloat(salt_scale_position(value))
            line.frame = CGRect(x: min(max(x - 0.5, r.minX), r.maxX - 1), y: r.minY + 24, width: 1, height: 4)
            let left = value == 0 ? r.minX : value == 0.25 ? r.maxX - 40 : x - 20
            text.frame = CGRect(x: left, y: r.minY + 9, width: 40, height: 13)
        }
        CATransaction.commit()
    }

    func update(_ moment: Engine.Moment, status: String?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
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
