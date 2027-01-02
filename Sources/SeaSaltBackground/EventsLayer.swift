import AppKit
import simd

/// How the shader sees the globe, the other way around: from a place to a point on the screen. In points from the bottom left.
struct Sight {
    /// The camera's distance in Earth radii, kDistance in Shaders.hpp.
    static let distance = 6.0
    let center: CGPoint, radius: Double
    private let longitude: (cos: Double, sin: Double), latitude: (cos: Double, sin: Double)

    /// The radius is that of the whole globe. Zoomed, the globe reaches past the disc that shows it.
    init(center: CGPoint, radius: Double, longitude: Double, latitude: Double, zoom: Double = 1) {
        (self.center, self.radius) = (center, radius * zoom)
        let o = longitude * .pi / 180, a = latitude * .pi / 180
        self.longitude = (cos(o), sin(o))
        self.latitude = (cos(a), sin(a))
    }

    func project(_ p: SIMD3<Double>) -> (point: CGPoint, z: Double) {
        let x = p.x * longitude.cos - p.z * longitude.sin, east = p.z * longitude.cos + p.x * longitude.sin
        let y = p.y * latitude.cos - east * latitude.sin, z = east * latitude.cos + p.y * latitude.sin
        let k = radius * (Self.distance * Self.distance - 1).squareRoot() / (Self.distance - z)
        return (CGPoint(x: center.x + x * k, y: center.y + y * k), z)
    }

    /// Facing is 1 at the middle of the globe and 0 at its edge. Nil on the far side.
    func see(_ p: SIMD3<Double>) -> (point: CGPoint, facing: Double)? {
        let edge = 1 / Self.distance, (point, z) = project(p)
        return z > edge ? (point, (z - edge) / (1 - edge)) : nil
    }

    /// For a point above the ground. Beyond the globe's edge it shows only outside the globe's outline, by clear points. Nil behind the Earth.
    func seeAbove(_ p: SIMD3<Double>) -> (point: CGPoint, clear: Double)? {
        let (point, z) = project(p), clear = z > 1 / Self.distance ? .infinity : hypot(point.x - center.x, point.y - center.y) - radius
        return clear > 0 ? (point, clear) : nil
    }
}

/// Whether a name is there, near the marks of satellites: whole or not at all, never faded under one. It needs more room to come back than to stay.
struct Clearance {
    private(set) var value = 1.0
    private var isClear = true

    /// The step is how much of the way it may come or go now.
    mutating func step(_ box: CGRect, from marks: [CGRect], by step: Double) {
        let room = marks.map(box.gap).min() ?? .infinity
        isClear = room >= (isClear ? 3 : 8)
        value = min(max(value + (isClear ? step : -step), 0), 1)
    }
}

extension CGRect {
    /// Across or up and down, whichever is more. Below 0 they overlap.
    func gap(to other: CGRect) -> CGFloat { max(minX - other.maxX, other.minX - maxX, minY - other.maxY, other.minY - maxY) }
}

/// Names of reported events, at their places on the globe. Covers the screen in text points, like the other text.
final class EventsLayer: CALayer {
    static let most = 6
    static let textSize: CGFloat = 14
    private static let halo = NameArt.halo, ring: CGFloat = 6

    /// One label. Its picture is drawn once, and then only moved.
    private final class Label {
        let ring = CALayer(), text = CALayer()
        var event: NaturalEvent?
        var alpha = 0.0, leaving = false, clearance = Clearance()
        var anchor = CGPoint.zero, box = CGRect.zero
    }
    struct Shown { let name: String, anchor: CGPoint, box: CGRect, opacity: Double }

    private let look: Style, pixelsPerPoint: CGFloat, art: NameArt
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
    private var last: CFTimeInterval?
    private var stage = 0
    private let globe = CALayer(), heading: TextLine, credit: TextLine
    private var layout: Layout?
    /// On a small screen with a forecast, the line about the present is where the credit would be.
    private var isRaised = false
    /// The words beside the globe stay without the panels, and move to the short credit.
    var showsPanels = true {
        didSet { if showsPanels != oldValue, let layout { place(layout) } }
    }

    init(pixelsPerPoint: CGFloat, look: Style = Style()) {
        (self.pixelsPerPoint, self.look) = (pixelsPerPoint, look)
        art = NameArt(theme: look.theme, pixelsPerPoint: pixelsPerPoint, font: .systemFont(ofSize: Self.textSize, weight: .semibold))
        heading = TextLine(size: 12, weight: .semibold, scale: pixelsPerPoint, theme: look.theme)
        credit = TextLine(size: Layout.text, scale: pixelsPerPoint, theme: look.theme)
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
        addSublayer(heading)
        addSublayer(credit)
        heading.say("EVENTS")
    }

    override init(layer: Any) {
        let other = layer as! EventsLayer
        (look, pixelsPerPoint, art, heading, credit) = (other.look, other.pixelsPerPoint, other.art, TextLine(layer: other.heading), TextLine(layer: other.credit))
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func place(_ layout: Layout) {
        center = CGPoint(x: layout.center.x / layout.zoom, y: layout.center.y / layout.zoom)
        radius = layout.radius / layout.zoom
        self.layout = layout
        // With the full credit: the last line of how it is made, or a block above the sources. Without it: over the short credit,
        // or, on a small screen, over the date and level with the word Forecast.
        let isFull = showsPanels && layout.hasFullCredit, block = layout.sources ?? layout.timeline, isLeft = layout.isOnLeft(block), x = isLeft ? block.minX : block.maxX
        let y = isFull && layout.flanks != nil ? layout.method!.snapped(to: pixelsPerPoint).minY + Layout.lowerLine(4)
            : isFull ? block.maxY + 18 : showsPanels && layout.sources == nil ? block.maxY + (isRaised ? 40 : 22) : layout.creditLine + CGFloat(layout.creditLines) * Layout.line
        credit.put(x: x, baseline: y, edge: isLeft ? .left : .right)
        heading.put(x: x, baseline: y + 21, edge: isLeft ? .left : .right)
        heading.isHidden = !isFull || layout.flanks != nil
        sayCredit()
    }

    /// It may reach a little into the clear space beside its column.
    private func sayCredit() { credit.say(EventFeed.credit(wanted) { credit.width(of: $0) <= Layout.labelWidth + 4 }) }

    private var strength = 1.0
    var shown: [Shown] {
        held.map { Shown(name: $0.event!.name, anchor: $0.anchor, box: $0.box, opacity: Double($0.text.opacity) * strength) }
    }

    /// Call with the moment the globe is drawn for. Without a time there is no later frame, so labels do not fade in.
    /// What is kept is for the name of a city visited, which labels make room for. What is clear is for satellites, which pass, so a label comes back.
    func update(_ moment: Engine.Moment, at time: CFTimeInterval?, secondsPerDay: Double = 8, kept: CGRect? = nil, clear: [CGRect] = []) {
        guard !isHidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let raised = moment.window?.run != nil && !NowLine.things(moment, look.theme).isEmpty
        if raised != isRaised, let layout {
            isRaised = raised
            place(layout)
        }
        let elapsed = time.map { min(max($0 - (last ?? $0), 0), 0.25) }
        last = time
        if moment.layers != layers || isStale {
            if moment.layers != layers { while !held.isEmpty { release(0) } }
            (layers, isStale) = (moment.layers, false)
            let kinds = layers.reduce(into: Set()) { $0.formUnion($1.events) }
            wanted = events.filter { kinds.contains($0.kind) }
            sayCredit()
            gone.removeAll()
            for i in held.indices.reversed() {
                if let same = wanted.first(where: { $0.id == held[i].event!.id && $0.name == held[i].event!.name }) { held[i].event = same } else { release(i) }
            }
        }
        // A label never shows without the field it explains.
        let opacity = moment.isWaiting || moment.window == nil ? 0 : min(moment.saltOpacity, moment.captions)
        strength = opacity
        // On a visit that fades instead of moving, the words beside the globe stay.
        globe.opacity = Float(opacity * (moment.view?.opacity ?? 1))
        guard opacity > 0, let window = moment.window else { return }

        let pair = window.bracket(at: moment.phase)
        let now = pair.a.date.timeIntervalSince1970 + pair.mix * Double(ModelStep.seconds)
        let sight = Sight(center: center, radius: radius, longitude: moment.longitude, latitude: moment.view?.latitude(from: look.tilt) ?? Double(look.tilt.latitude), zoom: moment.view?.zoom ?? 1)
        // Those that left for a flight or for the city's name may come back after it.
        let isMoving = moment.view?.isMoving ?? false, next = isMoving ? 1 : kept != nil ? 2 : 0
        if next != stage { gone.removeAll() }
        stage = next

        for i in held.indices.reversed() {
            let label = held[i]
            guard label.event!.isReadable(secondsPerDay), let at = spot(label.event!, now, sight) else { release(i); continue }
            (label.anchor, label.box) = (at.anchor, at.box)
            label.text.opacity = Float(at.strength)
        }
        // Turning brings labels together. The newer one leaves before they touch.
        for (i, label) in held.enumerated() {
            var room = CGFloat.infinity
            for other in held[..<i] { room = min(room, Self.gap(label.box, other.box)) }
            if room < 10 || isMoving || kept.map({ Self.gap(label.box, $0) < 10 }) ?? false { label.leaving = true }
            label.text.opacity *= Float(min(max(room / 5, 0), 1))
            if let elapsed { label.alpha = min(max(label.alpha + elapsed / (label.leaving ? -0.3 : 0.6), 0), 1) } else { label.alpha = label.leaving ? 0 : 1 }
        }
        for i in held.indices.reversed() where held[i].leaving && held[i].alpha == 0 {
            gone.insert(held[i].event!.id)
            release(i)
        }
        for event in wanted where !isMoving {
            if held.count == Self.most && gone.isEmpty { break }
            guard event.isReadable(secondsPerDay), !held.contains(where: { $0.event!.id == event.id }) else { continue }
            guard let at = spot(event, now, sight) else { gone.remove(event.id); continue }
            // Neighboring fires often share one name, which is worth saying once.
            guard held.count < Self.most, !gone.contains(event.id), kept.map({ Self.gap(at.box, $0) >= 24 }) ?? true,
                  !held.contains(where: { $0.event!.name == event.name || Self.gap($0.box, at.box) < 24 }) else { continue }
            hold(event, at, alpha: elapsed == nil ? 1 : 0)
        }
        for label in held {
            label.text.opacity *= Float(label.alpha)
            let whole = label.box.union(CGRect(x: label.anchor.x - Self.ring, y: label.anchor.y - Self.ring, width: 2 * Self.ring, height: 2 * Self.ring))
            label.clearance.step(whole, from: clear, by: elapsed.map { $0 / 0.3 } ?? 1)
            label.text.opacity *= Float(label.clearance.value)
            label.ring.opacity = label.text.opacity
            label.ring.position = label.anchor
            label.text.position = CGPoint(x: label.box.midX, y: label.box.midY)
        }
    }

    private struct Spot { let anchor: CGPoint, box: CGRect, strength: Double }

    /// Nil when the event is not reported at that time, is on the far side, or its label would leave the globe.
    private func spot(_ event: NaturalEvent, _ now: Double, _ sight: Sight) -> Spot? {
        guard let reported = event.place(at: now), reported.strength > 0, let (anchor, facing) = sight.see(reported.point) else { return nil }
        let width = art.width(event.name), height = art.height, reach = Self.ring + 3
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
        guard let label = labels.first(where: { $0.event == nil }), let picture = art.name(event.name) else { return }
        (label.event, label.alpha, label.leaving, label.anchor, label.box, label.clearance) = (event, alpha, false, at.anchor, at.box, Clearance())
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

    private func drawRing() -> CGImage? {
        let side = 2 * (Self.ring + Self.halo)
        return art.picture(CGSize(width: side, height: side)) { c in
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
