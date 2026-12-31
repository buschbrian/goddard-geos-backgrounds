import AppKit
import SaltCore

/// Upper left: what the data is. Upper right: numbers computed from the fields on screen. Above the color scale: how it is made.
final class PanelsLayer: CALayer {
    private let data = CALayer(), statistics = CALayer(), how = CALayer()
    private var subject, range, variable, collection, measure, measured, cadence, shareName, length, field, note: CATextLayer!
    private var method: [CATextLayer] = []
    /// One layer's numbers and its line. The second is for a layer shown at the same time.
    private struct Column { let name, mean, peak, place, share: CATextLayer; let line = CAShapeLayer(), marker = CALayer() }
    private var columns: [Column] = []
    private var layout: Layout?
    private var drawn: (species: [Species], step: ModelStep, window: FieldWindow, revisions: [Int])?
    private static let computed = "Computed by this app, area-weighted"
    private static let sparkline = CGRect(x: 0, y: 22, width: Layout.labelWidth, height: 44)

    init(pixelsPerPoint: CGFloat) {
        super.init()
        addSublayer(data)
        addSublayer(statistics)
        addSublayer(how)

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

        subject = text("", in: data, height: 204, y: -4, size: 28, weight: .semibold, alpha: 1)
        heading("THE DATA", in: data, height: 204, y: 38)
        _ = text("GEOS Forward Processing (GEOS-FP)", in: data, height: 204, y: 55, size: 13, weight: .medium, alpha: 0.95)
        _ = text("NASA Goddard · Global Modeling and Assimilation Office", in: data, height: 204, y: 73, size: 11, alpha: 0.82)
        rule(in: data, height: 204, y: 93)
        let rows = [("Collection", ""), ("Variable", ""),
                    ("", ""), ("Grid", "0.3125° × 0.25°  (1152 × 721)"),
                    ("Cadence", ""), ("Window", "136 fields, 17 days")]
        var names: [CATextLayer] = [], values: [CATextLayer] = []
        for (i, row) in rows.enumerated() {
            let y = 100 + CGFloat(i) * 17
            names.append(text(row.0, in: data, height: 204, y: y, alpha: 0.72))
            values.append(text(row.1, in: data, height: 204, y: y, x: 80))
        }
        (collection, variable, measure, measured, cadence) = (values[0], values[1], names[2], values[2], values[4])
        length = values[5]
        heading("HOW IT IS MADE", in: how, height: 64, y: 0)
        method = (0..<3).map { text("", in: how, height: 64, y: 17 + CGFloat($0) * 15, size: 11, alpha: 0.82) }

        field = text("THIS FIELD", in: statistics, height: 198, y: 0, size: 11, weight: .semibold, alpha: 0.72)
        func value(_ name: String?, y: CGFloat, size: CGFloat = 13) -> [CATextLayer] {
            if let name {
                let label = text(name, in: statistics, height: 198, y: y + size - 11, alpha: 0.72)
                if name.isEmpty { shareName = label }
            }
            return (0..<2).map { _ in text("", in: statistics, height: 198, y: y, x: size == 11 ? 70 : 100, size: size, weight: .medium, alpha: 0.94, align: .right) }
        }
        let titles = value(nil, y: 0, size: 11), mean = value("Global mean", y: 17), peak = value("Maximum", y: 36)
        let place = value("Maximum at", y: 55, size: 11), share = value("", y: 72)
        columns = (0..<2).map { Column(name: titles[$0], mean: mean[$0], peak: peak[$0], place: place[$0], share: share[$0]) }
        rule(in: statistics, height: 198, y: 98)
        heading("GLOBAL MEAN, 17 DAYS", in: statistics, height: 198, y: 106)
        range = text("", in: statistics, height: 198, y: 106, x: 150, size: 11, alpha: 0.78, align: .right)
        note = text(Self.computed, in: statistics, height: 198, y: 183, size: 11, alpha: 0.72)

        for column in columns {
            let line = column.line
            line.fillColor = nil
            line.lineWidth = 1.6
            line.lineJoin = .round
            line.lineCap = .round
            line.contentsScale = pixelsPerPoint
            line.frame = Self.sparkline
            column.marker.cornerRadius = 3
            statistics.addSublayer(line)
            statistics.addSublayer(column.marker)
        }
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("not used") }

    func place(_ layout: Layout) {
        self.layout = layout
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        data.isHidden = layout.data == nil
        statistics.isHidden = layout.statistics == nil
        if let r = layout.data { data.frame = r }
        if let r = layout.statistics { statistics.frame = r }
        how.isHidden = layout.method == nil
        if let r = layout.method(bars: max(drawn?.species.count ?? 1, 1)) { how.frame = r }
        CATransaction.commit()
    }

    private func show(_ species: [Species]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Two layers shown together are of one collection and measured alike.
        let first = species[0], isShared = species.count > 1
        subject.string = isShared ? Show.together.name : first.name
        subject.foregroundColor = isShared ? CGColor(srgbRed: 0.92, green: 0.96, blue: 1, alpha: 1) : first.color(at: 0.85, alpha: 1)
        collection.string = first.collection
        variable.string = isShared ? species.map { "\($0.variable.uppercased()) \($0.name.lowercased())" }.joined(separator: ", ") : first.variableNote
        (measure.string, measured.string) = (first.measure.label, first.measure.value)
        cadence.string = first.cadence
        let words = isShared ? first.method.dropLast() + ["Assimilates total aerosol depth, not each kind alone"] : first.method
        for (line, words) in zip(method, words) { line.string = words }
        shareName.string = "Globe above " + String(format: "%g", first.shareLevel) + first.shareUnit
        for (i, column) in columns.enumerated() {
            let right = Layout.labelWidth - (isShared && i == 0 ? 115 : 0)
            for text in [column.name, column.mean, column.peak, column.place, column.share] {
                text.isHidden = i >= species.count
                text.frame.size.width = right - text.frame.minX
            }
            column.line.isHidden = i >= species.count
            guard i < species.count else { column.marker.isHidden = true; continue }
            column.name.string = isShared ? species[i].name : ""
            column.name.foregroundColor = species[i].color(at: 0.85, alpha: 1)
            column.line.strokeColor = species[i].color(at: 0.85, alpha: 0.9)
            column.marker.backgroundColor = species[i].color(at: 1, alpha: 1)
        }
        if let r = layout?.method(bars: species.count) { how.frame = r }
        CATransaction.commit()
    }

    @MainActor
    func update(_ moment: Engine.Moment, stats: [StatsCache]) {
        guard !isHidden else { return }
        let species = moment.layers
        if drawn?.species != species { show(species) }
        // With no data yet, the numbers still there belong to another layer.
        let opacity: Float = moment.window == nil ? 0 : 1
        if statistics.opacity != opacity {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            statistics.opacity = opacity
            CATransaction.commit()
            drawn = nil
        }
        guard !statistics.isHidden, let window = moment.window else { return }
        stats.forEach { $0.prepare(window) }
        let revisions = stats.map(\.revision)
        let shown = window.shown(at: moment.phase), step = shown.step
        if let drawn, drawn == (species, step, window, revisions) { return }
        drawn = (species, step, window, revisions)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let isForecast = shown.run != nil, isShared = species.count > 1
        field.string = !isForecast ? "THIS FIELD" : isShared ? "FORECAST FIELD" : "THIS FORECAST FIELD"
        length.string = "136 fields, 17 days" + (window.run == nil ? "" : ", then 5 of forecast")
        note.string = window.run == nil ? Self.computed : "Area-weighted by this app. \(isShared ? "Lines are" : "Line is") analysis only"
        for (i, (column, stats)) in zip(columns, stats).enumerated() {
            let now = stats.value(shown)
            column.mean.string = now.map { species[i].mean($0.mean) } ?? "—"
            column.peak.string = now.map { species[i].peak($0.max) } ?? "—"
            column.place.string = now.map {
                String(format: "%.2f° %@, %.2f° %@", abs($0.maxLatitude), $0.maxLatitude < 0 ? "S" : "N",
                       abs($0.maxLongitude), $0.maxLongitude < 0 ? "W" : "E")
            } ?? "—"
            column.share.string = now.map { String(format: "%.1f%%", $0.shareAbove * 100) } ?? "—"
        }

        // Two lines share one axis, so their heights compare.
        let all = stats.map { stats in window.steps.map { stats.values[$0]?.mean } }
        let known = all.joined().compactMap { $0 }
        guard let low = known.min(), let high = known.max() else {
            for column in columns { column.line.path = nil; column.marker.isHidden = true }
            range.string = ""
            return
        }
        range.string = (isShared ? "Both " : "") + "\(species[0].mean(low)) to \(species[0].mean(high))"
        func point(_ i: Int, _ v: Float) -> CGPoint {
            let y = high > low ? CGFloat((v - low) / (high - low)) : 0.5
            return CGPoint(x: Self.sparkline.width * CGFloat(i) / CGFloat(FieldWindow.count - 1), y: 2 + y * (Self.sparkline.height - 4))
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
                column.marker.frame = CGRect(x: p.x - 3, y: Self.sparkline.minY + p.y - 3, width: 6, height: 6)
            }
        }
    }
}
