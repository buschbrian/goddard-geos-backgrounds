import AppKit
import SaltCore

/// Beside the globe: the main numbers, large, or a key to the colors of two layers. Upper left: what the data is. Upper right: numbers computed from the fields on screen. Above the color scale: how it is made.
final class PanelsLayer: CALayer {
    private let data = CALayer(), statistics = CALayer(), how = CALayer(), left = CALayer(), right = CALayer(), key = CALayer()
    private var subject, range, variable, collection, measure, measured, cadence, shareName, length, field, note: CATextLayer!
    private var method: [CATextLayer] = []
    /// One layer's numbers and its line. The second is for a layer shown at the same time.
    private struct Column { let name, mean, peak, place, share: CATextLayer; let line = CAShapeLayer(), marker = CALayer() }
    private var columns: [Column] = []
    /// The rows of numbers from the top down. The mean and share are left out where they are shown large.
    private struct Row { let label: CATextLayer?, values: [CATextLayer], height: CGFloat }
    private var rows: [Row] = []
    private var underRows: [(layer: CALayer, gap: CGFloat)] = []
    private var large: (means: [CATextLayer], share: CATextLayer, shareNote: CATextLayer)!
    private var layout: Layout?
    private var look = Style()
    private var theme: Theme { look.theme }
    private var drawn: (species: [Species], step: ModelStep, window: FieldWindow, revisions: [Int])?
    private static let computed = "Computed by this app, area-weighted"
    private var sparkline = CGRect(x: 0, y: 22, width: Layout.labelWidth, height: 44)

    init(pixelsPerPoint: CGFloat, look chosen: Style = Style()) {
        super.init()
        look = chosen
        addSublayer(data)
        addSublayer(statistics)
        [how, left, right].forEach(addSublayer)

        /// y is measured down from the top of the panel.
        func text(_ string: String, in panel: CALayer, height: CGFloat, y: CGFloat, x: CGFloat = 0, size: CGFloat = 11,
                  weight: NSFont.Weight = .regular, alpha: CGFloat = 0.82, align: CATextLayerAlignmentMode = .left) -> CATextLayer {
            let t = CATextLayer.label(size: size, weight: weight, alpha: alpha, align: align, scale: pixelsPerPoint, theme: theme)
            t.string = string
            t.frame = CGRect(x: x, y: height - y - (size + 4), width: Layout.labelWidth - x, height: size + 4)
            panel.addSublayer(t)
            return t
        }
        func heading(_ string: String, in panel: CALayer, height: CGFloat, y: CGFloat) {
            _ = text(string, in: panel, height: height, y: y, size: 11, weight: .semibold, alpha: 0.84)
        }
        func rule(in panel: CALayer, height: CGFloat, y: CGFloat) {
            let r = CALayer()
            r.backgroundColor = theme.rule(0.18)
            r.frame = CGRect(x: 0, y: height - y, width: Layout.labelWidth, height: 0.5)
            panel.addSublayer(r)
        }

        subject = text("", in: data, height: 204, y: -4, size: 28, weight: .semibold, alpha: 1)
        heading("THE DATA", in: data, height: 204, y: 38)
        _ = text("GEOS Forward Processing (GEOS-FP)", in: data, height: 204, y: 55, size: 13, weight: .medium, alpha: 0.95)
        _ = text("NASA Goddard · Global Modeling and Assimilation Office", in: data, height: 204, y: 73, size: 11, alpha: 0.9)
        rule(in: data, height: 204, y: 93)
        let rows = [("Collection", ""), ("Variable", ""),
                    ("", ""), ("Grid", "0.3125° × 0.25°  (1152 × 721)"),
                    ("Cadence", ""), ("Window", "136 fields, 17 days")]
        var names: [CATextLayer] = [], values: [CATextLayer] = []
        for (i, row) in rows.enumerated() {
            let y = 100 + CGFloat(i) * 17
            names.append(text(row.0, in: data, height: 204, y: y, alpha: 0.84))
            values.append(text(row.1, in: data, height: 204, y: y, x: 80))
        }
        (collection, variable, measure, measured, cadence) = (values[0], values[1], names[2], values[2], values[4])
        length = values[5]
        heading("HOW IT IS MADE", in: how, height: 80, y: 0)
        method = (0..<3).map { text("", in: how, height: 80, y: 17 + CGFloat($0) * 15, size: 11, alpha: 0.9) }

        field = text("This field", in: statistics, height: 204, y: -4, size: 28, weight: .semibold, alpha: 1)
        func value(_ name: String?, y: CGFloat, size: CGFloat = 13) -> [CATextLayer] {
            let label = name.map { text($0, in: statistics, height: 204, y: y + size - 11, alpha: 0.84) }
            if name?.isEmpty == true { shareName = label }
            let values = (0..<2).map { _ in text("", in: statistics, height: 204, y: y, x: size == 11 ? 70 : 100, size: size, weight: .medium, alpha: 0.94, align: .right) }
            if let label { self.rows.append(Row(label: label, values: values, height: size == 11 ? 17 : 19)) }
            return values
        }
        let titles = value(nil, y: 12, size: 11), mean = value("Global mean", y: 38), peak = value("Maximum", y: 57)
        let place = value("Maximum at", y: 76, size: 11), share = value("", y: 93)
        columns = (0..<2).map { Column(name: titles[$0], mean: mean[$0], peak: peak[$0], place: place[$0], share: share[$0]) }
        rule(in: statistics, height: 204, y: 119)
        underRows.append((statistics.sublayers!.last!, 7.5))
        heading("GLOBAL MEAN, 17 DAYS", in: statistics, height: 204, y: 127)
        underRows.append((statistics.sublayers!.last!, 30))
        range = text("", in: statistics, height: 204, y: 127, x: 150, size: 11, alpha: 0.86, align: .right)
        underRows.append((range, 30))
        note = text(Self.computed, in: statistics, height: 204, y: 189, size: 11, alpha: 0.84)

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

        func side(_ string: String, in panel: CALayer, y: CGFloat, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat, width: CGFloat = 200) -> CATextLayer {
            let t = CATextLayer.label(size: size, weight: weight, alpha: alpha, align: panel === left ? .left : .right, scale: pixelsPerPoint, theme: theme)
            t.string = string
            t.frame = CGRect(x: 0, y: y, width: width, height: size * 1.25)
            panel.addSublayer(t)
            return t
        }
        large = ((0..<2).map { side("", in: left, y: 62 - CGFloat($0) * 58, size: 54, weight: .semibold, alpha: 1) },
                 side("", in: right, y: 62, size: 54, weight: .semibold, alpha: 1),
                 side("", in: right, y: 42, size: 14, weight: .medium, alpha: 0.9))
        _ = side("Global mean", in: left, y: 130, size: 14, weight: .medium, alpha: 0.9)
        // Salt across and dust up, blended as on the globe.
        key.frame = CGRect(x: 0, y: 0, width: 200, height: 150)
        right.addSublayer(key)
        _ = side("Both together", in: key, y: 130, size: 14, weight: .medium, alpha: 0.9)
        _ = side("Sea salt →", in: key, y: 10, size: 12, weight: .regular, alpha: 0.9)
        _ = side("Dust ↑", in: key, y: 110, size: 12, weight: .regular, alpha: 0.9, width: 94)
        let square = CALayer()
        square.frame = CGRect(x: 102, y: 28, width: 98, height: 98)
        square.contents = Self.keyPicture(look)
        square.cornerRadius = 2
        square.masksToBounds = true
        square.borderWidth = 1
        square.borderColor = theme.rule(0.35)
        key.addSublayer(square)
    }

    override init(layer: Any) { super.init(layer: layer) }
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
                let (a, b) = (salt[x], dust[y]), total = a[3] + b[3], cover = 1 - (1 - a[3]) * (1 - b[3])
                for k in 0..<3 {
                    let body = total > 0 ? (a[k] * a[3] + b[k] * b[3]) / total : 0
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
        let isLarge = layout?.flanks != nil
        var y: CGFloat = 38
        for (i, row) in rows.enumerated() {
            let hidden = isLarge && (i == 0 || i == 3 && species == 1)
            row.label?.isHidden = hidden
            for (k, value) in row.values.enumerated() { value.isHidden = hidden || k >= species }
            guard !hidden else { continue }
            let size = row.height - 6
            row.values.forEach { $0.frame.origin.y = 204 - y - $0.frame.height }
            row.label?.frame.origin.y = 204 - (y + size - 11) - row.label!.frame.height
            y += row.height
        }
        for (layer, gap) in underRows { layer.frame.origin.y = 204 - y - gap }
        sparkline.size.height = 204 - y - 34 - sparkline.minY
        for column in columns { column.line.frame = sparkline }
    }

    func place(_ layout: Layout) {
        self.layout = layout
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        data.isHidden = layout.data == nil
        statistics.isHidden = layout.statistics == nil
        if let r = layout.data { data.frame = r }
        if let r = layout.statistics { statistics.frame = r }
        how.isHidden = layout.method == nil
        left.isHidden = layout.flanks == nil
        right.isHidden = layout.flanks == nil
        if let r = layout.flanks { (left.frame, right.frame) = r }
        arrange(max(drawn?.species.count ?? 1, 1))
        if let r = layout.method(bars: max(drawn?.species.count ?? 1, 1)) { how.frame = r }
        CATransaction.commit()
    }

    private func show(_ species: [Species]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Two layers shown together are of one collection and measured alike.
        let first = species[0], isShared = species.count > 1, colors = look.core(layers: species.count)
        subject.string = isShared ? Show.together.name : first.name
        subject.foregroundColor = isShared ? theme.ink(1) : first.color(at: 0.85, alpha: 1, in: colors)
        collection.string = first.collection
        variable.string = isShared ? species.map { "\($0.variable.uppercased()) \($0.name.lowercased())" }.joined(separator: ", ") : first.variableNote
        (measure.string, measured.string) = (first.measure.label, first.measure.value)
        cadence.string = first.cadence
        let words = isShared ? first.method.dropLast() + ["Assimilates total aerosol depth, not each kind alone"] : first.method
        for (line, words) in zip(method, words) { line.string = words }
        shareName.string = "Globe above " + String(format: "%g", first.shareLevel) + first.shareUnit
        for (i, column) in columns.enumerated() {
            let right = Layout.labelWidth - (isShared && i == 0 ? 115 : 0)
            column.name.isHidden = i >= species.count
            for text in [column.name, column.mean, column.peak, column.place, column.share] {
                text.frame.size.width = right - text.frame.minX
            }
            column.line.isHidden = i >= species.count
            large.means[i].isHidden = i >= species.count
            guard i < species.count else { column.marker.isHidden = true; continue }
            large.means[i].foregroundColor = species[i].color(at: 0.85, alpha: 1, in: colors)
            column.name.string = isShared ? species[i].name : ""
            column.name.foregroundColor = species[i].color(at: 0.85, alpha: 1, in: colors)
            column.line.strokeColor = species[i].color(at: 0.85, alpha: 0.9, in: colors)
            column.marker.backgroundColor = species[i].color(at: 1, alpha: 1, in: colors)
        }
        arrange(species.count)
        key.isHidden = !isShared
        large.share.isHidden = isShared
        large.shareNote.isHidden = isShared
        large.share.foregroundColor = first.color(at: 0.85, alpha: 1, in: colors)
        large.shareNote.string = "of the globe above " + String(format: "%g", first.shareLevel) + first.shareUnit
        if let r = layout?.method(bars: species.count) { how.frame = r }
        CATransaction.commit()
    }

    @MainActor
    func update(_ moment: Engine.Moment, stats: [StatsCache]) {
        guard !isHidden else { return }
        let species = moment.layers
        if drawn?.species != species { show(species) }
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
        field.string = isForecast ? "Forecast" : "This field"
        length.string = "136 fields, 17 days" + (window.run == nil ? "" : ", then 5 of forecast")
        note.string = window.run == nil ? Self.computed : "Area-weighted by this app. \(isShared ? "Lines are" : "Line is") analysis only"
        for (i, (column, stats)) in zip(columns, stats).enumerated() {
            let now = stats.value(shown)
            column.mean.string = now.map { species[i].mean($0.mean) } ?? "—"
            large.means[i].string = column.mean.string
            column.peak.string = now.map { species[i].peak($0.max) } ?? "—"
            column.place.string = now.map {
                String(format: "%.2f° %@, %.2f° %@", abs($0.maxLatitude), $0.maxLatitude < 0 ? "S" : "N",
                       abs($0.maxLongitude), $0.maxLongitude < 0 ? "W" : "E")
            } ?? "—"
            column.share.string = now.map { String(format: "%.1f%%", $0.shareAbove * 100) } ?? "—"
            if i == 0 { large.share.string = column.share.string }
        }

        // Two lines share one axis, so their heights compare.
        let all = stats.map { stats in window.steps.map { stats.values[$0]?.mean } }
        let known = all.joined().compactMap { $0 }
        if moment.loaded != nil { note.string = "From \(all.map { $0.compactMap { $0 }.count }.min() ?? 0) of \(FieldWindow.count) fields so far" }
        guard let low = known.min(), let high = known.max() else {
            for column in columns { column.line.path = nil; column.marker.isHidden = true }
            range.string = ""
            return
        }
        range.string = (isShared ? "Both " : "") + "\(species[0].mean(low)) to \(species[0].mean(high))"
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
