import AppKit
import simd

/// How the shader sees the globe, the other way around: from a place to a point on the screen. In points from the bottom left.
struct Sight {
    /// The camera's distance in Earth radii, kDistance in Shaders.hpp.
    static let distance = 6.0
    let center: CGPoint, radius: Double
    private let longitude: (cos: Double, sin: Double), latitude: (cos: Double, sin: Double)

    init(center: CGPoint, radius: Double, longitude: Double, latitude: Double) {
        (self.center, self.radius) = (center, radius)
        let o = longitude * .pi / 180, a = latitude * .pi / 180
        self.longitude = (cos(o), sin(o))
        self.latitude = (cos(a), sin(a))
    }

    /// Facing is 1 at the middle of the globe and 0 at its edge. Nil on the far side.
    func see(_ p: SIMD3<Double>) -> (point: CGPoint, facing: Double)? {
        let x = p.x * longitude.cos - p.z * longitude.sin, east = p.z * longitude.cos + p.x * longitude.sin
        let y = p.y * latitude.cos - east * latitude.sin, z = east * latitude.cos + p.y * latitude.sin
        let edge = 1 / Self.distance
        guard z > edge else { return nil }
        let k = radius * (Self.distance * Self.distance - 1).squareRoot() / (Self.distance - z)
        return (CGPoint(x: center.x + x * k, y: center.y + y * k), (z - edge) / (1 - edge))
    }
}

/// Names of reported events, at their places on the globe. Covers the screen in text points, like the other text.
final class EventsLayer: CALayer {
    static let most = 6
    static let textSize: CGFloat = 14
    private static let halo: CGFloat = 2, ring: CGFloat = 6

    /// One label. Its picture is drawn once, and then only moved.
    private final class Label {
        let ring = CALayer(), text = CALayer()
        var event: NaturalEvent?
        var alpha = 0.0, leaving = false
        var anchor = CGPoint.zero, box = CGRect.zero
    }
    struct Shown { let name: String, anchor: CGPoint, box: CGRect, opacity: Double }

    private let look: Style, pixelsPerPoint: CGFloat
    private var center = CGPoint.zero, radius = 0.0
    private let labels = (0..<EventsLayer.most).map { _ in Label() }
    /// In use, the longest shown first.
    private var held: [Label] = []
    /// Left because another came too close. They stay away until their time or place is over.
    private var gone: Set<String> = []
    private var wanted: [NaturalEvent] = []
    private var layers: [Species] = [], isStale = false
    /// Every event, those to choose first at the front.
    var events: [NaturalEvent] = [] { didSet { if events != oldValue { isStale = true } } }
    private var widths: [String: CGFloat] = [:]
    private var last: CFTimeInterval?
    private let globe = CALayer(), heading = CATextLayer(), credit = CATextLayer()
    private let height: CGFloat

    init(pixelsPerPoint: CGFloat, look: Style = Style()) {
        (self.pixelsPerPoint, self.look) = (pixelsPerPoint, look)
        height = ceil(Self.font.ascender - Self.font.descender)
        super.init()
        addSublayer(globe)
        globe.allowsGroupOpacity = false
        let circle = drawRing(), side = 2 * (Self.ring + Self.halo)
        for label in labels {
            label.ring.contents = circle
            label.ring.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            for part in [label.ring, label.text] {
                part.isHidden = true
                globe.addSublayer(part)
            }
        }
        for (line, weight) in [(heading, NSFont.Weight.semibold), (credit, .regular)] {
            line.style(size: 11, weight: weight, alpha: 0.84, align: .left, scale: pixelsPerPoint, theme: look.theme)
            addSublayer(line)
        }
        heading.string = "EVENTS"
    }

    override init(layer: Any) {
        let other = layer as! EventsLayer
        (look, pixelsPerPoint, height) = (other.look, other.pixelsPerPoint, other.height)
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func place(_ layout: Layout) {
        center = CGPoint(x: layout.center.x / layout.zoom, y: layout.center.y / layout.zoom)
        radius = layout.radius / layout.zoom
        // A block like the sources and above them, or one line above the date where they have no room.
        let y = layout.sources.map { $0.maxY + 14 } ?? layout.timeline.maxY + 18, width = layout.timeline.width + 12
        credit.frame = CGRect(x: layout.timeline.minX, y: y, width: width, height: 15)
        heading.frame = CGRect(x: layout.timeline.minX, y: y + 17, width: width, height: 15)
        heading.isHidden = layout.sources == nil
        credit.string = heading.isHidden ? "Events: reports listed by NASA EONET, approximate" : "Reports listed by NASA EONET, approximate"
    }

    /// For tests.
    var shown: [Shown] {
        held.map { Shown(name: $0.event!.name, anchor: $0.anchor, box: $0.box, opacity: Double($0.text.opacity * globe.opacity)) }
    }

    /// Call with the moment the globe is drawn for. Without a time there is no later frame, so labels do not fade in.
    func update(_ moment: Engine.Moment, at time: CFTimeInterval?, secondsPerDay: Double = 14) {
        guard !isHidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let elapsed = time.map { min(max($0 - (last ?? $0), 0), 0.25) }
        last = time
        if moment.layers != layers || isStale {
            if moment.layers != layers { while !held.isEmpty { release(0) } }
            (layers, isStale) = (moment.layers, false)
            let kinds = layers.reduce(into: Set()) { $0.formUnion($1.events) }
            wanted = events.filter { kinds.contains($0.kind) }
            gone.removeAll()
            for i in held.indices.reversed() {
                if let same = wanted.first(where: { $0.id == held[i].event!.id && $0.name == held[i].event!.name }) { held[i].event = same } else { release(i) }
            }
        }
        // A label never shows without the field it explains.
        let opacity = moment.isWaiting || moment.window == nil ? 0 : min(moment.saltOpacity, moment.captions)
        globe.opacity = Float(opacity)
        guard opacity > 0, let window = moment.window else { return }

        let pair = window.bracket(at: moment.phase)
        let now = pair.a.date.timeIntervalSince1970 + pair.mix * Double(ModelStep.seconds)
        let sight = Sight(center: center, radius: radius, longitude: moment.longitude, latitude: Double(look.tilt.latitude))
        // An event with only a date is on screen for a day. At the fastest speed that is too short to read.
        let skipsDays = secondsPerDay < 5

        for i in held.indices.reversed() {
            let label = held[i]
            guard !(skipsDays && label.event!.kind != .storm), let at = spot(label.event!, now, sight) else { release(i); continue }
            (label.anchor, label.box) = (at.anchor, at.box)
            label.text.opacity = Float(at.strength)
        }
        // Turning brings labels together. The newer one leaves before they touch.
        for (i, label) in held.enumerated() {
            var room = CGFloat.infinity
            for other in held[..<i] { room = min(room, Self.gap(label.box, other.box)) }
            if room < 10 { label.leaving = true }
            label.text.opacity *= Float(min(max(room / 5, 0), 1))
            if let elapsed { label.alpha = min(max(label.alpha + elapsed / (label.leaving ? -0.3 : 0.6), 0), 1) } else { label.alpha = label.leaving ? 0 : 1 }
        }
        for i in held.indices.reversed() where held[i].leaving && held[i].alpha == 0 {
            gone.insert(held[i].event!.id)
            release(i)
        }
        for event in wanted {
            if held.count == Self.most && gone.isEmpty { break }
            guard !(skipsDays && event.kind != .storm), !held.contains(where: { $0.event!.id == event.id }) else { continue }
            guard let at = spot(event, now, sight) else { gone.remove(event.id); continue }
            // Neighboring fires often share one name, which is worth saying once.
            guard held.count < Self.most, !gone.contains(event.id),
                  !held.contains(where: { $0.event!.name == event.name || Self.gap($0.box, at.box) < 24 }) else { continue }
            hold(event, at, alpha: elapsed == nil ? 1 : 0)
        }
        for label in held {
            label.text.opacity *= Float(label.alpha)
            label.ring.opacity = label.text.opacity
            label.ring.position = label.anchor
            label.text.position = CGPoint(x: label.box.midX, y: label.box.midY)
        }
    }

    private struct Spot { let anchor: CGPoint, box: CGRect, strength: Double }

    /// Nil when the event is not reported at that time, is on the far side, or its label would leave the globe.
    private func spot(_ event: NaturalEvent, _ now: Double, _ sight: Sight) -> Spot? {
        guard let reported = event.place(at: now), reported.strength > 0, let (anchor, facing) = sight.see(reported.point) else { return nil }
        let width = width(event.name), reach = Self.ring + 3
        // The name slides from the right of its place to the left as the globe turns, so it needs no jump to stay inside.
        let along = (anchor.x - center.x) / radius
        let isBelow = event.spans[0].fixes[0].place.y > sin(Double(look.tilt.latitude) * .pi / 180)
        let box = CGRect(x: anchor.x - width * (along + 1) / 2, y: isBelow ? anchor.y - reach - height : anchor.y + reach, width: width, height: height)
        let x = max(abs(box.minX - center.x), abs(box.maxX - center.x)), y = max(abs(box.minY - center.y), abs(box.maxY - center.y))
        let strength = min(reported.strength, (radius - 6 - hypot(x, y)) / 16, (facing - 0.1) / 0.1)
        return strength > 0 ? Spot(anchor: anchor, box: box, strength: strength) : nil
    }

    /// Between two names with their rings. Below 0 they overlap.
    private static func gap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let reach = 2 * ring + 3
        return max(a.minX - b.maxX, b.minX - a.maxX, a.minY - b.maxY - reach, b.minY - a.maxY - reach)
    }

    private func hold(_ event: NaturalEvent, _ at: Spot, alpha: Double) {
        guard let label = labels.first(where: { $0.event == nil }), let picture = draw(event.name) else { return }
        (label.event, label.alpha, label.leaving, label.anchor, label.box) = (event, alpha, false, at.anchor, at.box)
        label.text.contents = picture
        label.text.bounds = CGRect(x: 0, y: 0, width: CGFloat(picture.width) / pixelsPerPoint, height: CGFloat(picture.height) / pixelsPerPoint)
        label.text.opacity = Float(at.strength)
        label.text.isHidden = false
        label.ring.isHidden = false
        held.append(label)
    }

    private func release(_ i: Int) {
        let label = held.remove(at: i)
        label.event = nil
        label.text.isHidden = true
        label.ring.isHidden = true
    }

    // MARK: Pictures

    private static let font = NSFont.systemFont(ofSize: textSize, weight: .semibold)

    private static func line(_ name: String) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: name, attributes: [
            .font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]))
    }

    private func width(_ name: String) -> CGFloat {
        if let known = widths[name] { return known }
        let width = ceil(CTLineGetTypographicBounds(Self.line(name), nil, nil, nil))
        widths[name] = width
        return width
    }

    private func picture(_ size: CGSize, _ body: (CGContext) -> Void) -> CGImage? {
        let context = CGContext(data: nil, width: Int(ceil(size.width * pixelsPerPoint)), height: Int(ceil(size.height * pixelsPerPoint)), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.scaleBy(x: pixelsPerPoint, y: pixelsPerPoint)
        context.map(body)
        return context?.makeImage()
    }

    /// A rim in the color of the page keeps the ink readable over any field, without a box that hides it.
    private func draw(_ name: String) -> CGImage? {
        let line = Self.line(name), halo = Self.halo
        return picture(CGSize(width: width(name) + 2 * halo, height: height + 2 * halo)) { c in
            let start = CGPoint(x: halo, y: halo - Self.font.descender)
            c.setLineJoin(.round)
            c.setLineWidth(2 * halo)
            c.setStrokeColor(look.theme.pageColor.copy(alpha: 0.8)!)
            c.setTextDrawingMode(.stroke)
            c.textPosition = start
            CTLineDraw(line, c)
            c.setFillColor(look.theme.ink(1))
            c.setTextDrawingMode(.fill)
            c.textPosition = start
            CTLineDraw(line, c)
        }
    }

    private func drawRing() -> CGImage? {
        let side = 2 * (Self.ring + Self.halo)
        return picture(CGSize(width: side, height: side)) { c in
            let circle = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: Self.halo + 1, dy: Self.halo + 1)
            c.setStrokeColor(look.theme.pageColor.copy(alpha: 0.8)!)
            c.setLineWidth(2 + 2 * Self.halo - 1)
            c.strokeEllipse(in: circle)
            c.setStrokeColor(look.theme.ink(1))
            c.setLineWidth(2)
            c.strokeEllipse(in: circle)
        }
    }
}
