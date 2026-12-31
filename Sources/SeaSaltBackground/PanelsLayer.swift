import AppKit
import SaltCore

/// Upper left: what the data is. Above the color scale: numbers computed from the fields on screen.
final class PanelsLayer: CALayer {
    private let data = CALayer(), statistics = CALayer()
    private var mean, peak, place, share, range, variable, collection, measure, measured, cadence, shareName, length, field, note: CATextLayer!
    private var method: [CATextLayer] = []
    private let line = CAShapeLayer(), marker = CALayer()
    private var drawn: (species: Species, step: ModelStep, window: FieldWindow, revision: Int)?
    private static let computed = "Computed by this app, area-weighted"
    private static let sparkline = CGRect(x: 0, y: 22, width: Layout.labelWidth, height: 36)

    init(pixelsPerPoint: CGFloat) {
        super.init()
        addSublayer(data)
        addSublayer(statistics)

        /// y is measured down from the top of the panel.
        func text(_ string: String, in panel: CALayer, height: CGFloat, y: CGFloat, x: CGFloat = 0, size: CGFloat = 11,
                  weight: NSFont.Weight = .regular, alpha: CGFloat = 0.82, align: CATextLayerAlignmentMode = .left) -> CATextLayer {
            let t = CATextLayer.label(size: size, weight: weight, alpha: alpha, align: align, scale: pixelsPerPoint)
            t.string = string
            t.frame = CGRect(x: x, y: height - y - (size + 4), width: Layout.labelWidth - x, height: size + 4)
            panel.addSublayer(t)
            return t
        }
        func heading(_ string: String, in panel: CALayer, height: CGFloat, y: CGFloat) {
            _ = text(string, in: panel, height: height, y: y, size: 11, weight: .semibold, alpha: 0.72)
        }
        func rule(in panel: CALayer, height: CGFloat, y: CGFloat) {
            let r = CALayer()
            r.backgroundColor = CGColor(srgbRed: 0.7, green: 0.85, blue: 1, alpha: 0.18)
            r.frame = CGRect(x: 0, y: height - y, width: Layout.labelWidth, height: 0.5)
            panel.addSublayer(r)
        }

        heading("THE DATA", in: data, height: 240, y: 0)
        _ = text("GEOS Forward Processing (GEOS-FP)", in: data, height: 240, y: 17, size: 13, weight: .medium, alpha: 0.92)
        _ = text("NASA Goddard · Global Modeling and Assimilation Office", in: data, height: 240, y: 35, size: 11, alpha: 0.78)
        rule(in: data, height: 240, y: 55)
        let rows = [("Collection", ""), ("Variable", ""),
                    ("", ""), ("Grid", "0.3125° × 0.25°  (1152 × 721)"),
                    ("Cadence", ""), ("Window", "136 fields, 17 days")]
        var names: [CATextLayer] = [], values: [CATextLayer] = []
        for (i, row) in rows.enumerated() {
            let y = 62 + CGFloat(i) * 17
            names.append(text(row.0, in: data, height: 240, y: y, alpha: 0.72))
            values.append(text(row.1, in: data, height: 240, y: y, x: 80))
        }
        (collection, variable, measure, measured, cadence) = (values[0], values[1], names[2], values[2], values[4])
        length = values[5]
        rule(in: data, height: 240, y: 169)
        heading("HOW IT IS MADE", in: data, height: 240, y: 177)
        method = (0..<3).map { text("", in: data, height: 240, y: 194 + CGFloat($0) * 15, size: 11, alpha: 0.82) }

        field = text("THIS FIELD", in: statistics, height: 190, y: 0, size: 11, weight: .semibold, alpha: 0.72)
        func value(_ name: String, y: CGFloat, size: CGFloat = 13) -> CATextLayer {
            let label = text(name, in: statistics, height: 190, y: y + size - 11, alpha: 0.72)
            if name.isEmpty { shareName = label }
            return text("", in: statistics, height: 190, y: y, x: 100, size: size, weight: .medium, alpha: 0.94, align: .right)
        }
        mean = value("Global mean", y: 17)
        peak = value("Maximum", y: 36)
        place = value("Maximum at", y: 55, size: 11)
        share = value("", y: 72)
        rule(in: statistics, height: 190, y: 98)
        heading("GLOBAL MEAN, 17 DAYS", in: statistics, height: 190, y: 106)
        range = text("", in: statistics, height: 190, y: 106, x: 150, size: 11, alpha: 0.78, align: .right)
        note = text(Self.computed, in: statistics, height: 190, y: 175, size: 11, alpha: 0.72)

        line.fillColor = nil
        line.lineWidth = 1.2
        line.lineJoin = .round
        line.lineCap = .round
        line.contentsScale = pixelsPerPoint
        line.frame = Self.sparkline
        marker.cornerRadius = 3
        statistics.addSublayer(line)
        statistics.addSublayer(marker)
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("not used") }

    func place(_ layout: Layout) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        data.isHidden = layout.data == nil
        statistics.isHidden = layout.statistics == nil
        if let r = layout.data { data.frame = r }
        if let r = layout.statistics { statistics.frame = r }
        CATransaction.commit()
    }

    private func show(_ species: Species) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        collection.string = species.collection
        variable.string = species.variableNote
        (measure.string, measured.string) = (species.measure.label, species.measure.value)
        cadence.string = species.cadence
        for (line, words) in zip(method, species.method) { line.string = words }
        shareName.string = "Globe above " + String(format: "%g", species.shareLevel) + (species == .vapor ? " kg/m²" : "")
        line.strokeColor = species.color(at: 0.85, alpha: 0.9)
        marker.backgroundColor = species.color(at: 1, alpha: 1)
        CATransaction.commit()
    }

    @MainActor
    func update(_ moment: Engine.Moment, stats: StatsCache) {
        guard !isHidden else { return }
        if drawn?.species != moment.species { show(moment.species) }
        guard !statistics.isHidden, let window = moment.window else { return }
        stats.prepare(window)
        let shown = window.shown(at: moment.phase), step = shown.step
        if let drawn, drawn == (moment.species, step, window, stats.revision) { return }
        drawn = (moment.species, step, window, stats.revision)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let now = stats.value(shown)
        field.string = shown.run == nil ? "THIS FIELD" : "THIS FORECAST FIELD"
        length.string = "136 fields, 17 days" + (window.run == nil ? "" : ", then 5 of forecast")
        note.string = window.run == nil ? Self.computed : "Area-weighted by this app. Line is analysis only"
        mean.string = now.map { moment.species.mean($0.mean) } ?? "—"
        peak.string = now.map { moment.species.peak($0.max) } ?? "—"
        place.string = now.map {
            String(format: "%.2f° %@, %.2f° %@", abs($0.maxLatitude), $0.maxLatitude < 0 ? "S" : "N",
                   abs($0.maxLongitude), $0.maxLongitude < 0 ? "W" : "E")
        } ?? "—"
        share.string = now.map { String(format: "%.1f%%", $0.shareAbove * 100) } ?? "—"

        let means = window.steps.map { stats.values[$0]?.mean }
        let known = means.compactMap { $0 }
        guard let low = known.min(), let high = known.max() else {
            line.path = nil
            marker.isHidden = true
            range.string = ""
            return
        }
        range.string = "\(moment.species.mean(low)) to \(moment.species.mean(high))"
        func point(_ i: Int, _ v: Float) -> CGPoint {
            let y = high > low ? CGFloat((v - low) / (high - low)) : 0.5
            return CGPoint(x: Self.sparkline.width * CGFloat(i) / CGFloat(FieldWindow.count - 1), y: 2 + y * (Self.sparkline.height - 4))
        }
        let path = CGMutablePath()
        var open = false
        for (i, v) in means.enumerated() {
            guard let v else { open = false; continue }
            if open { path.addLine(to: point(i, v)) } else { path.move(to: point(i, v)) }
            // A field alone between gaps still shows, as a dot.
            if !open { path.addLine(to: point(i, v)) }
            open = true
        }
        line.path = path
        // The line is analysis only, so a forecast field has no place on it.
        marker.isHidden = now == nil || shown.run != nil
        if let now, shown.run == nil {
            let p = point(window.oldest.distance(to: step), now.mean)
            marker.frame = CGRect(x: p.x - 3, y: Self.sparkline.minY + p.y - 3, width: 6, height: 6)
        }
    }
}
