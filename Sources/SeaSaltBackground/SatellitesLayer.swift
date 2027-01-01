import AppKit
import simd

/// Satellites over the globe where they are now, whatever date the globe shows. NowCaption says so.
/// Covers the screen in text points, like the other text.
final class SatellitesLayer: CALayer {
    /// What the caption calls them, and where they are from.
    static let thing = "Satellites", credit = "Positions: NASA Satellite Situation Center"
    /// A trail of five minutes.
    static let pieces = 10, pieceSeconds = 30.0
    /// Half of a mark with its rim, and from its middle to its name.
    private static let half: CGFloat = 9, reach: CGFloat = 12
    private static let fadeTime = 0.35

    /// Where a name stands, and whether it has its second line. Above and below it slides across its satellite as the globe turns, as the names
    /// of cities do, unless only a name that starts or ends there has room.
    private struct Spot: Equatable {
        enum Side { case above, below, right, left }
        var side: Side, lean: Double? = nil, isShort: Bool
    }
    private final class Mark {
        let satellite: Satellite, body = CALayer(), name = CALayer(), gives = CALayer()
        let trail = (0..<SatellitesLayer.pieces).map { _ in (rim: CALayer(), line: CALayer()) }
        /// Now, and back along the trail. Nil where nothing is known.
        var places: [SIMD3<Double>?] = [], ahead: SIMD3<Double>?
        /// On the screen, back from the mark as far as the trail is in sight.
        var path: [CGPoint] = []
        /// How much of the trail is drawn, in pieces, and how much there is room for.
        var length = 0.0, goal = 0.0
        var anchor = CGPoint.zero, strength = 0.0, heading = 0.0
        var spot: Spot?, last = Spot(side: .above, isShort: false), alpha = 0.0, box = CGRect.null
        init(_ satellite: Satellite) { self.satellite = satellite }
        var bodyBox: CGRect { CGRect(x: anchor.x - half, y: anchor.y - half, width: 2 * half, height: 2 * half) }
    }
    /// Without a box the name has no room. The trail is from the mark to its end.
    struct Shown { let id: String, anchor: CGPoint, opacity: Double, box: CGRect?, trail: [CGPoint] }

    private let look: Style, pixelsPerPoint: CGFloat, nameArt: NameArt, givesArt: NameArt
    private let marks = Satellite.all.map(Mark.init), globe = CALayer()
    /// Goes under the names of cities and events. The marks go over them.
    let trails = CALayer()
    private var layout: Layout?, center = CGPoint.zero, radius = 0.0
    private var tracks: [String: SatelliteTrack] = [:]
    /// The time the satellites stand at.
    private var stands: Double?, last: CFTimeInterval?
    /// Where the words beside the globe are.
    private(set) var panels: [CGRect] = []
    private var wordsAt: (isShown: Bool, layers: Int)?, taken: [CGRect] = []

    init(pixelsPerPoint: CGFloat, look: Style = Style()) {
        (self.pixelsPerPoint, self.look) = (pixelsPerPoint, look)
        let ink = look.theme.now
        nameArt = NameArt(theme: look.theme, pixelsPerPoint: pixelsPerPoint, font: .systemFont(ofSize: 13, weight: .semibold), ink: ink)
        givesArt = NameArt(theme: look.theme, pixelsPerPoint: pixelsPerPoint, font: .systemFont(ofSize: 12, weight: .medium), ink: ink)
        super.init()
        globe.allowsGroupOpacity = false
        trails.allowsGroupOpacity = false
        addSublayer(globe)
        let picture = drawBody()
        func show(_ layer: CALayer, _ picture: CGImage?) {
            layer.contents = picture
            layer.bounds = CGRect(x: 0, y: 0, width: CGFloat(picture?.width ?? 0) / pixelsPerPoint, height: CGFloat(picture?.height ?? 0) / pixelsPerPoint)
        }
        for mark in marks {
            for piece in mark.trail { (piece.rim.backgroundColor, piece.line.backgroundColor) = (look.theme.pageColor, ink) }
            show(mark.body, picture)
            show(mark.name, nameArt.name(mark.satellite.name))
            show(mark.gives, givesArt.name(mark.satellite.gives))
        }
        for part in marks.flatMap({ $0.trail.map(\.rim) }) + marks.flatMap({ $0.trail.map(\.line) }) {
            part.isHidden = true
            trails.addSublayer(part)
        }
        // Marks are over every name.
        for part in marks.flatMap({ [$0.name, $0.gives] }) + marks.map(\.body) {
            part.isHidden = true
            globe.addSublayer(part)
        }
    }
    override init(layer: Any) {
        let other = layer as! SatellitesLayer
        (look, pixelsPerPoint, nameArt, givesArt) = (other.look, other.pixelsPerPoint, other.nameArt, other.givesArt)
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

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

    /// The marks, for other names to keep clear of.
    var bodies: [EventsLayer.Shown] { isHidden ? [] : marks.filter { $0.strength > 0 }.map { .init(name: "", anchor: $0.anchor, box: $0.bodyBox, opacity: 1) } }
    var shown: [Shown] {
        isHidden ? [] : marks.filter { $0.strength > 0 }.map { mark in
            Shown(id: mark.satellite.id, anchor: mark.anchor, opacity: mark.strength, box: mark.alpha > 0 ? mark.box : nil, trail: Self.cut(mark.path, mark.length))
        }
    }

    /// Everything named on the globe. Marks stand first. Then events, cities and the names of satellites make room, in that order.
    func arrange(_ moment: Engine.Moment, now: Date, at time: CFTimeInterval?, every step: Double = 0.25, secondsPerDay: Double = 8, showsWords: Bool = true, caption: [CGRect] = [],
                 events: EventsLayer?, places: PlacesLayer) {
        let kept = places.kept(for: moment.view)
        stand(moment, now: now, every: step, showsWords: showsWords, caption: caption)
        events?.update(moment, at: time, secondsPerDay: secondsPerDay, kept: kept, satellites: bodies)
        let reported = events.map { $0.isHidden ? [] : $0.shown } ?? []
        places.update(longitude: moment.longitude, view: moment.view, events: reported + bodies, at: time)
        name(moment, at: time, names: (places.isHidden ? [] : places.shown) + reported, kept: kept)
    }

    /// Puts the marks where they are now, which is the real time. The moment gives only the view. The satellites move on every so many seconds,
    /// and turn with the globe each time.
    private func stand(_ moment: Engine.Moment, now: Date, every step: Double, showsWords: Bool, caption: [CGRect]) {
        guard !isHidden, let layout else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let now = now.timeIntervalSince1970
        if stands.map({ !(0..<step).contains(now - $0) }) ?? true {
            stands = now
            for mark in marks {
                let track = tracks[mark.satellite.id]
                mark.places = track?.place(at: now) == nil ? [] : (0...Self.pieces).map { track?.place(at: now - Double($0) * Self.pieceSeconds) }
                mark.ahead = track?.place(at: now + Self.pieceSeconds)
            }
        }
        findPanels(layout, showsWords: showsWords, layers: moment.layers.count)
        taken = panels + caption
        (globe.opacity, trails.opacity) = (Float(moment.view?.opacity ?? 1), Float(moment.view?.opacity ?? 1))

        let zoom = moment.view?.zoom ?? 1
        let sight = Sight(center: center, radius: radius, longitude: moment.longitude, latitude: moment.view?.latitude(from: look.tilt) ?? Double(look.tilt.latitude), zoom: zoom)
        // The whole globe has room around it. Closer, the disc is a window, and satellites end at its edge.
        let edge = radius * (1 + max(0.25 - (zoom - 1), 0))
        func inside(_ p: CGPoint) -> Double { edge - hypot(p.x - center.x, p.y - center.y) }
        for mark in marks {
            mark.path.removeAll(keepingCapacity: true)
            mark.strength = 0
            if let first = mark.places.first ?? nil, let (point, clear) = sight.seeAbove(first) {
                let spot = CGRect(origin: point, size: .zero), words = taken.map { hypot(max($0.minX - spot.minX, 0, spot.minX - $0.maxX), max($0.minY - spot.minY, 0, spot.minY - $0.maxY)) }.min() ?? .infinity
                mark.anchor = point
                mark.strength = max(min(clear / 4, inside(point) / 8, (words - 2) / 6, 1), 0)
                // Back to where it first is out of sight, so that no piece is loose.
                for place in mark.places { if let place, let at = sight.seeAbove(place), inside(at.point) > 0 { mark.path.append(at.point) } else { break } }
                // Along its way over the ground, as the trail is.
                let before = mark.path.count > 1 ? mark.path[1] : nil, after = before == nil ? mark.ahead.map(sight.project)?.point : nil
                if let before { mark.heading = atan2(point.y - before.y, point.x - before.x) } else if let after { mark.heading = atan2(after.y - point.y, after.x - point.x) }
            }
            mark.body.isHidden = mark.strength <= 0
            mark.body.opacity = Float(mark.strength)
            mark.body.position = mark.anchor
            mark.body.setAffineTransform(CGAffineTransform(rotationAngle: mark.heading))
        }
    }

    /// The names of satellites and their trails, clear of the names there are. Without a time there is no later frame, so nothing fades in.
    private func name(_ moment: Engine.Moment, at time: CFTimeInterval?, names: [EventsLayer.Shown], kept: CGRect?) {
        guard !isHidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let passed = time.flatMap { now in last.map { now - $0 } } ?? .infinity, fade = passed < 0 || passed > 0.9 ? 1 : passed / Self.fadeTime
        last = time
        let others = names.filter { $0.opacity > 0 }.map { $0.box.union(CGRect(x: $0.anchor.x - 7, y: $0.anchor.y - 7, width: 14, height: 14)) } + [kept].compactMap { $0 }
        // A trail ends before a name, a city's dot or other words, which would cut it in two or make it look like their own line.
        for mark in marks {
            let free = Self.room(mark.path, others.map { $0.insetBy(dx: -8, dy: -8) } + taken.map { $0.insetBy(dx: -3, dy: -3) })
            mark.goal = mark.strength > 0 && Self.extent(Self.cut(mark.path, free)) >= 14 ? free : 0
            let step = fade * Double(Self.pieces)
            mark.length = mark.strength <= 0 ? 0 : mark.goal > mark.length ? min(mark.length + step, mark.goal) : max(mark.length - 3 * step, mark.goal)
        }
        choose(fade: fade, isMoving: moment.view?.isMoving ?? false, around: others + taken)
        for mark in marks { draw(mark) }
    }

    /// A name gives way to what is there, and comes back beside its satellite once there is room.
    private func choose(fade: Double, isMoving: Bool, around others: [CGRect]) {
        let seen = marks.filter { $0.strength > 0 }, ways = seen.map { (id: $0.satellite.id, way: Self.cut($0.path, max($0.length, $0.goal))) }
        var held = others
        // As far to the sides as the satellites, and no higher than the globe or the words beside it.
        let top = max(center.y + radius + 8, layout?.data?.maxY ?? 0), foot = center.y - radius - 8
        let limit = CGRect(x: center.x - radius * 1.15, y: foot, width: 2.3 * radius, height: top - foot).intersection(bounds.insetBy(dx: 12, dy: 0))
        // Those that have a place keep it, and those that leave are gone, before others look for one.
        for mark in marks.filter({ $0.spot != nil }) + marks.filter({ $0.spot == nil && $0.alpha > 0 }) + marks.filter({ $0.spot == nil && $0.alpha == 0 }) {
            /// It needs more room to come than to stay.
            func fits(_ spot: Spot, _ room: CGFloat) -> Bool {
                let box = box(of: mark, spot), whole = box.insetBy(dx: -room, dy: -room), apart = box.insetBy(dx: -2 * room, dy: -2 * room)
                return mark.strength > 0.9 && !isMoving && limit.contains(box) && !held.contains(where: whole.intersects)
                    && !seen.contains { $0 !== mark && $0.bodyBox.intersects(apart) } && !ways.contains { way in
                        // Its own trail starts right beside it.
                        let gap = way.id == mark.satellite.id ? room / 3 : room * 2 / 3
                        return Self.room(way.way, [box.insetBy(dx: -gap, dy: -gap)]) < Double(way.way.count)
                    }
            }
            if let spot = mark.spot, !fits(spot, 5) { mark.spot = nil }
            if mark.spot == nil {
                mark.alpha = max(mark.alpha - fade, 0)
                if mark.alpha == 0 {
                    // First on the side away from its trail, and with one line only where there is no room for two.
                    let isRising = sin(mark.heading) >= 0, first: Spot.Side = isRising ? .above : .below, second: Spot.Side = isRising ? .below : .above
                    let spots: [(Spot.Side, Double?)] = [(first, nil), (second, nil), (.right, nil), (.left, nil), (first, -1), (first, 1), (second, -1), (second, 1)]
                    mark.spot = [false, true].lazy.flatMap { short in spots.map { Spot(side: $0.0, lean: $0.1, isShort: short) } }.first { fits($0, 9) }
                    mark.last = mark.spot ?? mark.last
                }
            }
            if mark.spot != nil { mark.alpha = min(mark.alpha + fade, 1) }
            mark.box = box(of: mark, mark.last)
            if mark.alpha > 0 { held.append(mark.box) }
        }
    }

    private func along(_ mark: Mark) -> Double { min(max((mark.anchor.x - center.x) / radius, -1), 1) }
    private func box(of mark: Mark, _ spot: Spot) -> CGRect {
        let named = nameArt.width(mark.satellite.name), width = spot.isShort ? named : max(named, givesArt.width(mark.satellite.gives))
        let height = nameArt.height + (spot.isShort ? 0 : givesArt.height), p = mark.anchor
        let x = spot.lean.map { $0 < 0 ? p.x - Self.half : p.x + Self.half - width } ?? p.x - width * (along(mark) + 1) / 2
        return switch spot.side {
        case .above: CGRect(x: x, y: p.y + Self.reach, width: width, height: height)
        case .below: CGRect(x: x, y: p.y - Self.reach - height, width: width, height: height)
        case .right: CGRect(x: p.x + Self.reach + 2, y: p.y - height / 2, width: width, height: height)
        case .left: CGRect(x: p.x - Self.reach - 2 - width, y: p.y - height / 2, width: width, height: height)
        }
    }

    private func draw(_ mark: Mark) {
        let opacity = min(mark.alpha, mark.strength), box = mark.box, spot = mark.last
        for (layer, art, words, y) in [(mark.name, nameArt, mark.satellite.name, box.maxY - nameArt.height / 2), (mark.gives, givesArt, mark.satellite.gives, box.minY + givesArt.height / 2)] {
            layer.isHidden = opacity <= 0 || spot.isShort && layer === mark.gives
            layer.opacity = Float(opacity)
            let width = art.width(words), x = spot.side == .right || spot.lean == -1 ? box.minX + width / 2 : spot.side == .left || spot.lean == 1 ? box.maxX - width / 2 : mark.anchor.x - width * along(mark) / 2
            layer.position = CGPoint(x: x, y: y)
        }
        let way = Self.cut(mark.path, mark.length)
        for (i, piece) in mark.trail.enumerated() {
            let isHidden = i + 1 >= way.count
            (piece.rim.isHidden, piece.line.isHidden) = (isHidden, isHidden)
            guard !isHidden else { continue }
            let (a, b) = (way[i], way[i + 1]), turn = CGAffineTransform(rotationAngle: atan2(a.y - b.y, a.x - b.x))
            for (layer, width) in [(piece.rim, 5.0), (piece.line, 2.0)] {
                layer.bounds = CGRect(x: 0, y: 0, width: hypot(a.x - b.x, a.y - b.y), height: width)
                layer.position = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                layer.setAffineTransform(turn)
                layer.opacity = Float(mark.strength * (layer === piece.rim ? 0.5 : 1) * (1 - 0.9 * Double(i) / mark.length))
            }
        }
    }

    // MARK: Trails

    /// The start of a path, as long as so many of its pieces.
    private static func cut(_ path: [CGPoint], _ length: Double) -> [CGPoint] {
        guard length > 0, path.count > 1 else { return [] }
        let whole = min(Int(length), path.count - 1), part = length - Double(whole)
        guard part > 0, whole + 1 < path.count else { return Array(path[0...whole]) }
        let (a, b) = (path[whole], path[whole + 1])
        return path[0...whole] + [CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part)]
    }
    private static func extent(_ path: [CGPoint]) -> Double { zip(path, path.dropFirst()).map { hypot($0.x - $1.x, $0.y - $1.y) }.reduce(0, +) }

    /// How many pieces of a path come before it enters any of the boxes. All of its points if none do.
    private static func room(_ path: [CGPoint], _ boxes: [CGRect]) -> Double {
        for i in path.indices.dropLast() {
            let (a, b) = (path[i], path[i + 1])
            let first = boxes.compactMap { box -> Double? in
                var (from, to) = (0.0, 1.0)
                for (p, d, low, high) in [(a.x, b.x - a.x, box.minX, box.maxX), (a.y, b.y - a.y, box.minY, box.maxY)] {
                    if abs(d) < 1e-9 { if p < low || p > high { return nil } else { continue } }
                    let (s, t) = ((low - p) / d, (high - p) / d)
                    (from, to) = (max(from, min(s, t)), min(to, max(s, t)))
                }
                return from <= to ? from : nil
            }.min()
            if let first { return Double(i) + first }
        }
        return Double(path.count)
    }

    // MARK: Words and pictures

    /// The words beside the globe, which satellites and their names keep clear of.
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
        take(.sources, layout.sources, above: isBeside ? 0 : 52, free: 14)
        take(.timeline, layout.timeline, above: layout.sources == nil ? 30 : 0)
    }

    /// A body between two panels, with a nose that points the way it goes, here to the right. The rim is in the color of the page.
    private func drawBody() -> CGImage? {
        let halo = NameArt.halo, side = 2 * (9 + halo)
        return nameArt.picture(CGSize(width: side, height: side)) { c in
            c.translateBy(x: side / 2, y: side / 2)
            let shape = CGMutablePath()
            shape.addLines(between: [CGPoint(x: 8.5, y: 0), CGPoint(x: 3, y: 3), CGPoint(x: -4, y: 3), CGPoint(x: -4, y: -3), CGPoint(x: 3, y: -3)])
            shape.closeSubpath()
            for y in [-9.0, 4] { shape.addRect(CGRect(x: -2.75, y: y, width: 4.5, height: 5)) }
            shape.addRect(CGRect(x: -1, y: -5, width: 1, height: 10))
            c.setLineJoin(.round)
            c.addPath(shape)
            c.setStrokeColor(look.theme.pageColor.copy(alpha: 0.85)!)
            c.setLineWidth(2 * halo)
            c.strokePath()
            c.addPath(shape)
            c.setFillColor(look.theme.now)
            c.fillPath()
        }
    }
}
