import AppKit
import simd

/// Which satellite is described: each one in view for a while, always in the same order.
struct Spotlight {
    static let seconds = 12.0
    private(set) var id: String?
    private var since = 0.0

    /// The order is that of every satellite there is. One that goes out of view gives up the rest of its time.
    mutating func step(_ inView: Set<String>, of order: [String], at now: Double) {
        if let id, inView.contains(id), (0..<Self.seconds).contains(now - since) { return }
        let start = id.flatMap(order.firstIndex).map { $0 + 1 } ?? 0
        id = (order[start...] + order[..<start]).first(where: inView.contains)
        since = now
    }
}

/// Scientific satellites over the globe where they are now, whatever date the globe shows. NowCaption says so.
/// Covers the screen in text points, like the other text.
final class SatellitesLayer: CALayer {
    /// What the caption calls them, where they are from, and what it says without them.
    static let thing = "Satellites", credit = "Positions: NASA Satellite Situation Center", missing = "Satellite positions are not available now"
    /// A trail goes back in so many steps at most, and is as long as this on the screen. One that would be shorter than the least is left out.
    static let pieces = 8, pieceSeconds = 45.0
    static let trailLength: CGFloat = 44, leastTrail: CGFloat = 16
    private static let half = SatelliteStyle.half + NameArt.halo, fadeTime = 0.35

    /// Where a name stands. Above and below it slides across its satellite as the globe turns, as the names of cities do, unless only a name that
    /// starts or ends there has room.
    private struct Spot: Equatable {
        enum Side { case above, below, right, left }
        var side: Side, lean: Double? = nil, farther: CGFloat = 0
    }
    private final class Mark {
        let satellite: Satellite, isHigh: Bool, rank: Int, body = CALayer(), name = CALayer(), trail: [(rim: CALayer, line: CALayer)]
        /// Now, and back along the trail. Nil where nothing is known.
        var places: [SIMD3<Double>?] = []
        /// On the screen, from the mark to the end of its trail.
        var path: [CGPoint] = [], extent = 0.0
        var anchor = CGPoint.zero, strength = 0.0
        /// Those of its family drawn as this one mark, itself among them. Empty when it is drawn as another.
        var members: [Mark] = []
        var text = "", drawn = "", isStrong = false
        var spot: Spot?, last = Spot(side: .above), alpha = 0.0, box = CGRect.null
        init(_ satellite: Satellite) {
            (self.satellite, isHigh) = (satellite, satellite.orbit == .high)
            rank = satellite.feeds ? 0 : satellite.isEarthScience ? 1 : 2
            trail = satellite.orbit == .high ? [] : (0..<SatellitesLayer.pieces).map { _ in (CALayer(), CALayer()) }
        }
        var bodyBox: CGRect { CGRect(x: anchor.x - half, y: anchor.y - half, width: 2 * half, height: 2 * half) }
        var isShown: Bool { strength > 0 && !members.isEmpty }
    }
    /// One mark. Without a box its name has no room. The trail is from the mark to its end.
    struct Shown { let id: String, members: [String], name: String, isHigh: Bool, anchor: CGPoint, opacity: Double, box: CGRect?, trail: [CGPoint] }

    private let look: Style, pixelsPerPoint: CGFloat, art: NameArt, strongArt: NameArt
    private let marks = Satellite.all.map(Mark.init), families: [[Mark]], order = Satellite.all.map(\.id), globe = CALayer()
    private let pictures: [CGImage?]
    /// Goes under the names of cities and events. The marks go over them.
    let trails = CALayer()
    private var layout: Layout?, center = CGPoint.zero, radius = 0.0
    private var tracks: [String: SatelliteTrack] = [:]
    /// The time the satellites stand at.
    private var stands: Double?, last: CFTimeInterval?
    /// Where the words beside the globe are, and how far past the globe's edge there are none.
    private(set) var panels: [CGRect] = []
    private var sky = 0.0
    private var wordsAt: (isShown: Bool, layers: Int)?, taken: [CGRect] = []
    private var spotlight = Spotlight()
    /// Shown in place of taking turns, in a still.
    var chosen: String?
    /// The satellite in the spotlight.
    var described: String? { chosen ?? spotlight.id }

    init(pixelsPerPoint: CGFloat, look: Style = Style()) {
        (self.pixelsPerPoint, self.look) = (pixelsPerPoint, look)
        let style = SatelliteStyle(look.theme), art = NameArt(theme: look.theme, pixelsPerPoint: pixelsPerPoint, font: style.font, ink: style.ink)
        self.art = art
        strongArt = NameArt(theme: look.theme, pixelsPerPoint: pixelsPerPoint, font: style.strongFont, ink: style.ink)
        families = Dictionary(grouping: marks.filter { $0.satellite.family != nil }, by: { $0.satellite.family! }).values.filter { $0.count > 1 }
        pictures = [false, true].flatMap { isHigh in [false, true].map { Self.draw(isHigh: isHigh, isStrong: $0, style, art) } }
        super.init()
        for layer in [globe, trails] { layer.allowsGroupOpacity = false }
        addSublayer(globe)
        for mark in marks { for piece in mark.trail { (piece.rim.backgroundColor, piece.line.backgroundColor) = (look.theme.pageColor, style.ink) } }
        for part in marks.flatMap({ $0.trail.map(\.rim) }) + marks.flatMap({ $0.trail.map(\.line) }) {
            part.isHidden = true
            trails.addSublayer(part)
        }
        // Marks are over every name, and the more important ones over the others.
        for part in marks.map(\.name) + marks.reversed().map(\.body) {
            part.isHidden = true
            globe.addSublayer(part)
        }
        for mark in marks { show(mark.body, pictures[mark.isHigh ? 2 : 0]) }
    }
    override init(layer: Any) {
        let other = layer as! SatellitesLayer
        (look, pixelsPerPoint, art, strongArt, families, pictures) = (other.look, other.pixelsPerPoint, other.art, other.strongArt, [], [])
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    private func show(_ layer: CALayer, _ picture: CGImage?) {
        layer.contents = picture
        layer.bounds = CGRect(x: 0, y: 0, width: CGFloat(picture?.width ?? 0) / pixelsPerPoint, height: CGFloat(picture?.height ?? 0) / pixelsPerPoint)
    }

    func place(_ layout: Layout) {
        self.layout = layout
        center = CGPoint(x: layout.center.x / layout.zoom, y: layout.center.y / layout.zoom)
        radius = layout.radius / layout.zoom
        wordsAt = nil
    }

    /// Nil hides them.
    func setTracks(_ all: [SatelliteTrack]?) {
        (isHidden, trails.isHidden) = (all == nil, all == nil)
        tracks = Dictionary(uniqueKeysWithValues: (all ?? []).map { ($0.id, $0) })
        stands = nil
    }

    /// Without a position for now, nothing may say that there is one.
    func knows(_ now: Date) -> Bool { !isHidden && tracks.values.contains { $0.place(at: now.timeIntervalSince1970) != nil } }

    /// About the satellite in the spotlight, where it is at that time.
    func card(at now: Date) -> SatelliteCard? {
        guard !isHidden, let id = described, let satellite = Satellite.all.first(where: { $0.id == id }), let place = tracks[id]?.place(at: now.timeIntervalSince1970) else { return nil }
        return SatelliteCard(satellite, at: place)
    }

    private var drawn: [Mark] { isHidden ? [] : marks.filter(\.isShown) }
    var shown: [Shown] {
        drawn.map { mark in
            Shown(id: mark.satellite.id, members: mark.members.map(\.satellite.id), name: mark.text, isHigh: mark.isHigh, anchor: mark.anchor, opacity: mark.strength,
                  box: mark.alpha > 0 ? mark.box : nil, trail: mark.path)
        }
    }

    /// Everything named on the globe. Marks stand first, whatever is there, with the name in the spotlight. Then events and cities make room,
    /// and the names of other satellites take what is left.
    func arrange(_ moment: Engine.Moment, now: Date, at time: CFTimeInterval?, every step: Double = 0.25, secondsPerDay: Double = 8, showsWords: Bool = true, caption: [CGRect] = [],
                 events: EventsLayer?, places: PlacesLayer) {
        let kept = places.kept(for: moment.view)
        stand(moment, now: now, every: step, showsWords: showsWords, caption: caption)
        let passed = time.flatMap { now in last.map { now - $0 } } ?? .infinity, fade = passed < 0 || passed > 0.9 ? 1 : passed / Self.fadeTime
        last = time
        let lit = drawn.first { $0.isStrong }
        if let lit { find(lit, fade: fade, held: taken + [kept].compactMap { $0 }, isMoving: false) }
        let clear = drawn.map(\.bodyBox) + (lit?.spot == nil ? [] : [lit!.box])
        events?.update(moment, at: time, secondsPerDay: secondsPerDay, kept: kept, clear: clear)
        let reported = events.map { $0.isHidden ? [] : $0.shown } ?? []
        places.update(longitude: moment.longitude, view: moment.view, events: reported, clear: clear, at: time)
        name(names: (places.isHidden ? [] : places.shown) + reported, kept: kept, lit: lit, fade: fade, isMoving: moment.view?.isMoving ?? false)
    }

    /// Puts the marks where they are now, which is the real time. The moment gives only the view. The satellites move on every so many seconds,
    /// and turn with the globe each time.
    private func stand(_ moment: Engine.Moment, now: Date, every step: Double, showsWords: Bool, caption: [CGRect]) {
        guard !isHidden, let layout else { return }
        let now = now.timeIntervalSince1970
        if stands.map({ !(0..<step).contains(now - $0) }) ?? true {
            stands = now
            for mark in marks {
                let track = tracks[mark.satellite.id], here = track?.place(at: now)
                mark.places = here == nil ? [] : mark.isHigh ? [here! / (here! * here!).sum().squareRoot()]
                    : [here] + (1...Self.pieces).map { track!.place(at: now - Double($0) * Self.pieceSeconds) }
            }
        }
        findPanels(layout, showsWords: showsWords, layers: moment.layers.count)
        taken = panels + caption

        let zoom = moment.view?.zoom ?? 1
        let sight = Sight(center: center, radius: radius, longitude: moment.longitude, latitude: moment.view?.latitude(from: look.tilt) ?? Double(look.tilt.latitude), zoom: zoom)
        // The whole globe has a little sky around it. Closer, the disc is a window, and satellites end at its edge.
        let edge = radius + max(sky - radius * (zoom - 1), 0)
        for mark in marks {
            (mark.strength, mark.members) = (0, [])
            guard let first = mark.places.first ?? nil else { continue }
            if mark.isHigh {
                guard let (point, facing) = sight.see(first) else { continue }
                (mark.anchor, mark.strength) = (point, min(facing / 0.02, 1))
            } else {
                guard let (point, clear) = sight.seeAbove(first) else { continue }
                (mark.anchor, mark.strength) = (point, min(clear / 4, 1))
            }
            let out = hypot(mark.anchor.x - center.x, mark.anchor.y - center.y)
            mark.strength = min(mark.strength, (edge - out) / 3)
            // Under the globe the caption stands in the sky.
            if out > radius, let gap = caption.map({ mark.bodyBox.gap(to: $0) }).min() { mark.strength = min(mark.strength, gap / 6) }
            mark.strength = max(mark.strength, 0)
        }
        if chosen == nil { spotlight.step(Set(marks.lazy.filter { $0.strength == 1 }.map(\.satellite.id)), of: order, at: now) }
        gather()
        for mark in marks where !mark.isHigh { follow(mark, sight, edge, caption) }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        (globe.opacity, trails.opacity) = (Float(moment.view?.opacity ?? 1), Float(moment.view?.opacity ?? 1))
        for mark in marks {
            mark.body.isHidden = !mark.isShown
            guard mark.isShown else { continue }
            let isStrong = mark.members.contains { $0.satellite.id == described }
            if isStrong != mark.isStrong {
                mark.isStrong = isStrong
                show(mark.body, pictures[(mark.isHigh ? 2 : 0) + (isStrong ? 1 : 0)])
            }
            let others = mark.members.count - 1, one = mark.satellite
            mark.text = others == 0 ? one.short : isStrong ? "\(one.short), with \(others) more" : "\(one.family!) ×\(others + 1)"
            mark.body.opacity = Float(mark.strength)
            mark.body.position = mark.anchor
        }
    }

    /// Satellites of one family that are closer together than a mark is wide are one mark, that of the spotlight or of the first.
    private func gather() {
        var groups: [ObjectIdentifier: [Mark]] = [:]
        for family in families {
            var sets: [[Mark]] = []
            for mark in family where mark.strength > 0 {
                let near = sets.indices.filter { sets[$0].contains { hypot($0.anchor.x - mark.anchor.x, $0.anchor.y - mark.anchor.y) < 2 * SatelliteStyle.half } }
                let joined = near.flatMap { sets[$0] } + [mark]
                for i in near.reversed() { sets.remove(at: i) }
                sets.append(joined)
            }
            for set in sets where set.count > 1 { for mark in set { groups[ObjectIdentifier(mark)] = set } }
        }
        for mark in marks where mark.strength > 0 {
            guard let set = groups[ObjectIdentifier(mark)] else { mark.members = [mark]; continue }
            let first = set.first { $0.satellite.id == described } ?? set.min { order.firstIndex(of: $0.satellite.id)! < order.firstIndex(of: $1.satellite.id)! }!
            if first === mark { mark.members = set }
        }
    }

    /// Back along the way it came, as long as a trail is, or to where it comes into sight or from under the caption.
    private func follow(_ mark: Mark, _ sight: Sight, _ edge: Double, _ caption: [CGRect]) {
        mark.path.removeAll(keepingCapacity: true)
        mark.extent = 0
        guard mark.isShown else { return }
        mark.path.append(mark.anchor)
        for place in mark.places.dropFirst() {
            guard let place, let (point, _) = sight.seeAbove(place), hypot(point.x - center.x, point.y - center.y) < edge, !caption.contains(where: { $0.contains(point) }) else { break }
            let from = mark.path.last!, step = hypot(point.x - from.x, point.y - from.y), share = min((Self.trailLength - mark.extent) / max(step, 1e-9), 1)
            mark.path.append(CGPoint(x: from.x + (point.x - from.x) * share, y: from.y + (point.y - from.y) * share))
            mark.extent += step * share
            if share < 1 { break }
        }
        if mark.extent < Self.leastTrail { mark.path.removeAll(keepingCapacity: true) }
    }

    // MARK: Names

    private func name(names: [EventsLayer.Shown], kept: CGRect?, lit: Mark?, fade: Double, isMoving: Bool) {
        guard !isHidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let others = names.filter { $0.opacity > 0 }.map { $0.box.union(CGRect(x: $0.anchor.x - 7, y: $0.anchor.y - 7, width: 14, height: 14)) }
        var held = taken + others + [kept].compactMap { $0 }
        if let lit {
            // It waits for a name that is leaving.
            if lit.spot != nil, fade < 1, others.contains(where: lit.box.intersects) { lit.alpha = max(lit.alpha - 2 * fade, 0) }
            held.append(lit.box)
        }
        for rank in 0...2 { for mark in marks where mark.rank == rank && mark.isShown && mark !== lit {
            find(mark, fade: fade, held: held, isMoving: isMoving)
            if mark.alpha > 0 { held.append(mark.box) }
        } }
        for mark in marks {
            if !mark.isShown { (mark.spot, mark.alpha) = (nil, 0) }
            draw(mark)
        }
    }

    /// A name that has its place keeps it while nothing comes near. Else it goes, and comes back where there is room.
    private func find(_ mark: Mark, fade: Double, held: [CGRect], isMoving: Bool) {
        let bodies = drawn.filter { $0 !== mark }.map(\.bodyBox)
        // As far to the sides as the satellites, and no higher than the globe or the words beside it.
        let top = max(center.y + radius + 8, layout?.data?.maxY ?? 0), foot = center.y - radius - 8
        let limit = CGRect(x: center.x - radius * 1.15, y: foot, width: 2.3 * radius, height: top - foot).intersection(bounds.insetBy(dx: 12, dy: 0))
        /// How far it is from everything.
        func room(_ spot: Spot) -> CGFloat {
            let box = box(of: mark, spot)
            guard mark.isStrong || mark.strength > 0.9 && !isMoving, limit.contains(box) else { return -.infinity }
            return min(held.map(box.gap).min() ?? .infinity, bodies.map(box.gap).min() ?? .infinity)
        }
        if let spot = mark.spot, room(spot) < 3 || mark.text != mark.drawn { mark.spot = nil }
        if mark.spot == nil {
            mark.alpha = max(mark.alpha - fade * (mark.isStrong ? 3 : 1), 0)
            if mark.alpha == 0 {
                write(mark)
                // First on the side away from its trail.
                let isRising = mark.path.count < 2 || mark.path[1].y < mark.path[0].y, first: Spot.Side = isRising ? .above : .below, second: Spot.Side = isRising ? .below : .above
                let spots = [Spot(side: first), Spot(side: second), Spot(side: .right), Spot(side: .left)] + [first, second].flatMap { side in [-1.0, 1].map { Spot(side: side, lean: $0) } }
                // Rather not across a trail.
                let free = spots.filter { room($0) >= 6 }
                mark.spot = free.first { spot in
                    let box = box(of: mark, spot)
                    return !drawn.contains { $0.path.dropFirst().contains(where: box.contains) }
                } ?? free.first
                if mark.spot == nil, mark.isStrong {
                    // This one always has its name, wherever there is the most room.
                    mark.spot = (spots + [6, 12, 18, 26].flatMap { more in spots.map { Spot(side: $0.side, lean: $0.lean, farther: more) } }).map { ($0, min(room($0), 4)) }.max { $0.1 < $1.1 }.flatMap { $0.1 > -.infinity ? $0.0 : nil }
                }
                mark.last = mark.spot ?? mark.last
            }
        }
        if mark.spot != nil { mark.alpha = min(mark.alpha + fade, 1) }
        mark.box = box(of: mark, mark.last)
    }

    private func write(_ mark: Mark) {
        guard mark.text != mark.drawn || mark.name.contents == nil else { return }
        mark.drawn = mark.text
        show(mark.name, art(for: mark).name(mark.text))
    }

    private func art(for mark: Mark) -> NameArt { mark.isStrong ? strongArt : art }
    private func along(_ mark: Mark) -> Double { min(max((mark.anchor.x - center.x) / radius, -1), 1) }
    private func box(of mark: Mark, _ spot: Spot) -> CGRect {
        let art = art(for: mark), width = art.width(mark.drawn.isEmpty ? mark.text : mark.drawn), height = art.height, p = mark.anchor
        let half = mark.isStrong ? SatelliteStyle.strongHalf : SatelliteStyle.half, reach = half + 2 + spot.farther
        let x = spot.lean.map { $0 < 0 ? p.x - half : p.x + half - width } ?? p.x - width * (along(mark) + 1) / 2
        return switch spot.side {
        case .above: CGRect(x: x, y: p.y + reach, width: width, height: height)
        case .below: CGRect(x: x, y: p.y - reach - height, width: width, height: height)
        case .right: CGRect(x: p.x + reach + 2, y: p.y - height / 2, width: width, height: height)
        case .left: CGRect(x: p.x - reach - 2 - width, y: p.y - height / 2, width: width, height: height)
        }
    }

    private func draw(_ mark: Mark) {
        let opacity = min(mark.alpha, mark.strength)
        mark.name.isHidden = opacity <= 0
        mark.name.opacity = Float(opacity)
        mark.name.position = CGPoint(x: mark.box.midX, y: mark.box.midY)
        // It thins out toward its end, and comes and goes at its least length without a jump.
        let way = mark.path, strength = mark.strength * min((mark.extent - Self.leastTrail) / 6, 1)
        for (i, piece) in mark.trail.enumerated() {
            let isHidden = i + 1 >= way.count
            (piece.rim.isHidden, piece.line.isHidden) = (isHidden, isHidden)
            guard !isHidden else { continue }
            let (a, b) = (way[i], way[i + 1]), turn = CGAffineTransform(rotationAngle: atan2(a.y - b.y, a.x - b.x))
            for (layer, width) in [(piece.rim, 3.5), (piece.line, 1.5)] {
                layer.bounds = CGRect(x: 0, y: 0, width: hypot(a.x - b.x, a.y - b.y), height: width)
                layer.position = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                layer.setAffineTransform(turn)
                layer.opacity = Float(strength * (layer === piece.rim ? 0.4 : 0.9) * (1 - 0.85 * (Double(i) + 0.5) / Double(way.count - 1)))
            }
        }
    }

    // MARK: Words and pictures

    /// The words beside the globe, which the names of satellites keep clear of, and how wide the sky around the globe is without them.
    private func findPanels(_ layout: Layout, showsWords: Bool, layers: Int) {
        guard wordsAt?.isShown != showsWords || wordsAt?.layers != layers else { return }
        wordsAt = (showsWords, layers)
        panels = []
        /// The side that faces the globe is free as far as lines of words end before it.
        func take(_ panel: Panel, _ r: CGRect?, above: CGFloat = 0, below: CGFloat = 0, free: CGFloat = 0) {
            guard showsWords, layout.shows(panel), let r else { return }
            panels.append(CGRect(x: layout.isOnLeft(r) ? r.minX : r.minX + free, y: r.minY - below, width: r.width - free, height: r.height + below + above))
        }
        let isBeside = layout.flanks != nil
        take(.dataset, layout.data, free: 14)
        // With the numbers beside the globe, the words under the date end above the foot of their room.
        take(.date, layout.statistics, below: !isBeside ? 0 : layers > 1 ? -20 : -56)
        take(.numbers, layout.flanks?.right ?? layout.statistics, free: isBeside ? 30 : 0)
        take(.chart, layout.chart ?? layout.statistics, below: layout.chart == nil ? Layout.chartRoom : 0)
        take(.legend, layout.flanks?.left ?? layout.scale(bars: layers), free: isBeside ? 30 : 0)
        take(.method, layout.method, free: 14)
        take(.sources, layout.sources, above: isBeside ? 0 : 52, below: 18, free: 14)
        take(.timeline, layout.timeline, above: layout.sources == nil ? 38 : 0)
        let room = panels.map { hypot(max($0.minX - center.x, 0, center.x - $0.maxX), max($0.minY - center.y, 0, center.y - $0.maxY)) }.min() ?? .infinity
        sky = min(max(room - radius - Self.half, 6), 0.15 * radius)
    }

    /// Hollow, with a rim in the color of the page: a diamond for a satellite at its height, and a triangle that points down at the place beneath one
    /// that is farther out.
    private static func draw(isHigh: Bool, isStrong: Bool, _ style: SatelliteStyle, _ art: NameArt) -> CGImage? {
        let r = isStrong ? SatelliteStyle.strongHalf : SatelliteStyle.half, side = 2 * (r + NameArt.halo + 1)
        return art.picture(CGSize(width: side, height: side)) { c in
            c.translateBy(x: side / 2, y: side / 2)
            let shape = CGMutablePath(), page = art.theme.pageColor
            shape.addLines(between: isHigh ? [CGPoint(x: -r, y: r * 0.75), CGPoint(x: r, y: r * 0.75), CGPoint(x: 0, y: -r)] : [CGPoint(x: 0, y: r), CGPoint(x: r, y: 0), CGPoint(x: 0, y: -r), CGPoint(x: -r, y: 0)])
            shape.closeSubpath()
            c.setLineJoin(.round)
            c.addPath(shape)
            c.setStrokeColor(page.copy(alpha: 0.85)!)
            c.setLineWidth(SatelliteStyle.line + 2 * NameArt.halo - 1)
            c.strokePath()
            c.addPath(shape)
            c.setFillColor(isStrong ? style.ink : page.copy(alpha: 0.85)!)
            c.setStrokeColor(style.ink)
            c.setLineWidth(SatelliteStyle.line)
            c.drawPath(using: .fillStroke)
        }
    }
}
