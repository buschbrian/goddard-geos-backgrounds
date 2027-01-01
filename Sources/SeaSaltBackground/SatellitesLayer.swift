import AppKit
import simd

extension Theme {
    /// Satellites and the words about them have a color of their own, because they follow another clock than the globe.
    var satellite: CGColor { self == .day ? CGColor(srgbRed: 0.36, green: 0.10, blue: 0.50, alpha: 1) : CGColor(srgbRed: 0.80, green: 1, blue: 0.55, alpha: 1) }
}

/// Satellites over the globe where they are now, whatever date the globe shows, with the words that say so.
/// Covers the screen in text points, like the other text.
final class SatellitesLayer: CALayer {
    /// A trail of five minutes.
    static let pieces = 10, pieceSeconds = 30.0
    private static let fadeTime = 0.35, reach: CGFloat = 9

    private final class Mark {
        let satellite: Satellite, body = CALayer(), name = CALayer(), gives = CALayer(), trail = (0..<SatellitesLayer.pieces).map { _ in CALayer() }
        /// Now, and back along the trail. Nil where nothing is known.
        var places: [SIMD3<Double>?] = []
        var anchor = CGPoint.zero, strength = 0.0, isRising = false
        /// The name has a place, above its satellite or below, and how far it has faded in.
        var isNamed = false, isAbove = true, alpha = 0.0, box = CGRect.null
        init(_ satellite: Satellite) { self.satellite = satellite }
    }
    /// Without a box the name has no room.
    struct Shown { let id: String, anchor: CGPoint, opacity: Double, box: CGRect? }

    private let look: Style, pixelsPerPoint: CGFloat, nameArt: NameArt, givesArt: NameArt
    private let marks = Satellite.all.map(Mark.init), globe = CALayer(), caption: TextLine, credit: TextLine
    private var layout: Layout?, center = CGPoint.zero, radius = 0.0
    private var tracks: [String: SatelliteTrack] = [:]
    /// The time the satellites stand at.
    private var stands: Double?, last: CFTimeInterval?, minute: Int?
    private var wordsAt: (isShown: Bool, layers: Int)?, taken: [CGRect] = []

    init(pixelsPerPoint: CGFloat, look: Style = Style()) {
        (self.pixelsPerPoint, self.look) = (pixelsPerPoint, look)
        let ink = look.theme.satellite
        nameArt = NameArt(theme: look.theme, pixelsPerPoint: pixelsPerPoint, font: .systemFont(ofSize: 13, weight: .semibold), ink: ink)
        givesArt = NameArt(theme: look.theme, pixelsPerPoint: pixelsPerPoint, font: .systemFont(ofSize: 12, weight: .medium), ink: ink)
        caption = TextLine(size: Layout.text, weight: .medium, alpha: 1, scale: pixelsPerPoint, theme: look.theme)
        credit = TextLine(size: Layout.text, scale: pixelsPerPoint, theme: look.theme)
        super.init()
        caption.foregroundColor = ink
        globe.allowsGroupOpacity = false
        addSublayer(globe)
        let picture = drawBody()
        func show(_ layer: CALayer, _ picture: CGImage?) {
            layer.contents = picture
            layer.bounds = CGRect(x: 0, y: 0, width: CGFloat(picture?.width ?? 0) / pixelsPerPoint, height: CGFloat(picture?.height ?? 0) / pixelsPerPoint)
        }
        for mark in marks {
            for piece in mark.trail { piece.backgroundColor = ink }
            show(mark.body, picture)
            show(mark.name, nameArt.name(mark.satellite.name))
            show(mark.gives, givesArt.name(mark.satellite.gives))
        }
        // Names are over every trail.
        for part in marks.flatMap(\.trail) + marks.map(\.body) + marks.flatMap({ [$0.name, $0.gives] }) {
            part.isHidden = true
            globe.addSublayer(part)
        }
        credit.say("Positions: NASA Satellite Situation Center")
        for words in [caption, credit] {
            words.isHidden = true
            addSublayer(words)
        }
    }
    override init(layer: Any) {
        let other = layer as! SatellitesLayer
        (look, pixelsPerPoint, nameArt, givesArt, caption, credit) = (other.look, other.pixelsPerPoint, other.nameArt, other.givesArt, TextLine(layer: other.caption), TextLine(layer: other.credit))
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func place(_ layout: Layout) {
        self.layout = layout
        center = CGPoint(x: layout.center.x / layout.zoom, y: layout.center.y / layout.zoom)
        radius = layout.radius / layout.zoom
        wordsAt = nil
    }

    func setTracks(_ all: [SatelliteTrack]) {
        tracks = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        stands = nil
    }

    var shown: [Shown] { marks.filter { $0.strength > 0 }.map { Shown(id: $0.satellite.id, anchor: $0.anchor, opacity: $0.strength, box: $0.alpha > 0 ? $0.box : nil) } }

    /// Now is the real time. The moment gives only the view. The satellites move on every so many seconds, and turn with the globe each time.
    /// Without a time there is no later frame, so names do not fade in. Names of cities and events come first.
    func update(_ moment: Engine.Moment, now: Date, at time: CFTimeInterval?, every step: Double = 0.25, names: [EventsLayer.Shown] = [], kept: CGRect? = nil, showsWords: Bool = true) {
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
            }
        }
        // Without a position for now, nothing says that there is one.
        let knows = marks.contains { !$0.places.isEmpty }
        if caption.isHidden == knows { (caption.isHidden, credit.isHidden) = (!knows, !knows) }
        tell(now, layout, showsWords: showsWords, layers: moment.layers.count)
        globe.opacity = Float(moment.view?.opacity ?? 1)

        let zoom = moment.view?.zoom ?? 1
        let sight = Sight(center: center, radius: radius, longitude: moment.longitude, latitude: moment.view?.latitude(from: look.tilt) ?? Double(look.tilt.latitude), zoom: zoom)
        // The whole globe has room around it. Closer, the disc is a window, and satellites end at its edge.
        let edge = radius * (1 + max(0.25 - (zoom - 1), 0))
        func spot(_ place: SIMD3<Double>?) -> (point: CGPoint, strength: Double)? {
            guard let place, let (point, clear) = sight.seeAbove(place) else { return nil }
            let words = taken.map { hypot(max($0.minX - point.x, 0, point.x - $0.maxX), max($0.minY - point.y, 0, point.y - $0.maxY)) }.min() ?? .infinity
            let strength = min(clear / 4, (edge - hypot(point.x - center.x, point.y - center.y)) / 8, (words - 2) / 6, 1)
            return strength > 0 ? (point, strength) : nil
        }
        for mark in marks {
            let spots = mark.places.map(spot), at = spots.first ?? nil
            (mark.anchor, mark.strength) = at ?? (mark.anchor, 0)
            if let at, spots.count > 1, let before = spots[1] { mark.isRising = at.point.y > before.point.y }
            mark.body.isHidden = at == nil
            mark.body.position = mark.anchor
            mark.body.opacity = Float(mark.strength)
            for (i, piece) in mark.trail.enumerated() {
                // Without its satellite a trail would be a stray line.
                guard at != nil, i + 1 < spots.count, let a = spots[i], let b = spots[i + 1] else { piece.isHidden = true; continue }
                let length = hypot(a.point.x - b.point.x, a.point.y - b.point.y)
                piece.isHidden = false
                piece.bounds = CGRect(x: 0, y: 0, width: length, height: 2)
                piece.position = CGPoint(x: (a.point.x + b.point.x) / 2, y: (a.point.y + b.point.y) / 2)
                piece.setAffineTransform(CGAffineTransform(rotationAngle: atan2(a.point.y - b.point.y, a.point.x - b.point.x)))
                piece.opacity = Float(min(a.strength, b.strength, mark.strength) * 0.9 * (1 - Double(i) / Double(Self.pieces)))
            }
        }
        let passed = time.flatMap { now in last.map { now - $0 } } ?? .infinity
        last = time
        name(fade: passed < 0 || passed > 0.9 ? 1 : passed / Self.fadeTime, isMoving: moment.view?.isMoving ?? false,
             around: names.filter { $0.opacity > 0 }.map { $0.box.union(CGRect(x: $0.anchor.x - 6, y: $0.anchor.y - 6, width: 12, height: 12)) } + [kept].compactMap { $0 } + taken)
    }

    /// A name gives way to what is there, and comes back above or below its satellite once there is room.
    private func name(fade: Double, isMoving: Bool, around others: [CGRect]) {
        let bodies = marks.filter { $0.strength > 0 }.map { (mark: $0, box: CGRect(x: $0.anchor.x - 7, y: $0.anchor.y - 7, width: 14, height: 14)) }
        var held = others
        // Those that have a place keep it before others look for one.
        for mark in marks.filter(\.isNamed) + marks.filter({ !$0.isNamed }) {
            func box(above: Bool) -> CGRect {
                let width = max(nameArt.width(mark.satellite.name), givesArt.width(mark.satellite.gives)), height = nameArt.height + givesArt.height
                return CGRect(x: mark.anchor.x - width * (along(mark) + 1) / 2, y: above ? mark.anchor.y + Self.reach : mark.anchor.y - Self.reach - height, width: width, height: height)
            }
            /// It needs more room to come than to stay.
            func fits(_ box: CGRect, _ room: CGFloat) -> Bool {
                let whole = box.insetBy(dx: -room, dy: -room), reach = radius + 8
                return mark.strength > 0.5 && !isMoving && CGRect(x: center.x - reach, y: center.y - reach, width: 2 * reach, height: 2 * reach).contains(box)
                    && !held.contains(where: whole.intersects) && !bodies.contains { $0.mark !== mark && $0.box.intersects(whole) }
            }
            if mark.isNamed, !fits(box(above: mark.isAbove), 3) { mark.isNamed = false }
            if !mark.isNamed {
                mark.alpha = max(mark.alpha - fade, 0)
                // First on the side away from its trail.
                if mark.alpha == 0, let side = [mark.isRising, !mark.isRising].first(where: { fits(box(above: $0), 10) }) { (mark.isNamed, mark.isAbove) = (true, side) }
            }
            if mark.isNamed { mark.alpha = min(mark.alpha + fade, 1) }
            mark.box = box(above: mark.isAbove)
            if mark.alpha > 0 { held.append(mark.box) }
            let opacity = min(mark.alpha, mark.strength)
            for (layer, art, words, y) in [(mark.name, nameArt, mark.satellite.name, mark.box.maxY - nameArt.height / 2), (mark.gives, givesArt, mark.satellite.gives, mark.box.minY + givesArt.height / 2)] {
                layer.isHidden = opacity <= 0
                layer.opacity = Float(opacity)
                // Each line slides across its satellite as the globe turns, as the names of cities do.
                layer.position = CGPoint(x: mark.anchor.x - art.width(words) * along(mark) / 2, y: y)
            }
        }
    }
    private func along(_ mark: Mark) -> Double { min(max((mark.anchor.x - center.x) / radius, -1), 1) }

    // MARK: Words

    /// The time now, under the date of the globe where there is one, and where the positions are from.
    private func tell(_ now: Double, _ layout: Layout, showsWords: Bool, layers: Int) {
        if minute != Int(now / 60) {
            minute = Int(now / 60)
            caption.say(String(format: "Satellites now, %02d:%02d UTC", minute! / 60 % 24, minute! % 60))
        }
        guard wordsAt?.isShown != showsWords || wordsAt?.layers != layers else { return }
        wordsAt = (showsWords, layers)
        func shows(_ panel: Panel) -> Bool { showsWords && layout.shows(panel) }
        let block: CGRect, lines: (CGFloat, CGFloat)
        if layout.flanks != nil, let date = layout.statistics {
            func line(_ i: Int) -> CGFloat { Layout.upperLine(i, ruleAfter: 2) }
            (block, lines) = (date, !shows(.date) ? (line(1), line(2)) : layers > 1 ? (16, -1) : (line(7), line(8)))
        } else if let method = layout.method, shows(.method) || shows(.legend) {
            // Across from the events, above how it is made.
            (block, lines) = (method, (method.height + 39, method.height + 18))
        } else if layout.method != nil {
            (block, lines) = (layout.scale, (Layout.dateLine + 24, Layout.dateLine + 6))
        } else {
            // Above the date and the line for the events.
            (block, lines) = (layout.timeline, (layout.timeline.height + 54, layout.timeline.height + 36))
        }
        let isLeft = layout.isOnLeft(block), x = isLeft ? block.minX : block.maxX, edge = isLeft ? CATextLayerAlignmentMode.left : .right
        caption.put(x: x, baseline: block.minY + lines.0, edge: edge)
        credit.put(x: x, baseline: block.minY + lines.1, edge: edge)

        // What satellites and their names keep clear of.
        taken = [caption.frame.union(credit.frame)]
        /// The side that faces the globe is free as far as lines of words end before it.
        func take(_ panel: Panel, _ r: CGRect?, above: CGFloat = 0, below: CGFloat = 0, free: CGFloat = 0) {
            guard shows(panel), let r else { return }
            taken.append(CGRect(x: layout.isOnLeft(r) ? r.minX : r.minX + free, y: r.minY - below, width: r.width - free, height: r.height + below + above))
        }
        take(.dataset, layout.data, free: 14)
        take(.date, layout.statistics)
        take(.numbers, layout.flanks?.right ?? layout.statistics, free: layout.flanks == nil ? 0 : 30)
        take(.chart, layout.chart ?? layout.statistics, below: layout.chart == nil ? Layout.chartRoom : 0)
        take(.legend, layout.flanks?.left ?? layout.scale(bars: layers), free: layout.flanks == nil ? 0 : 30)
        take(.method, layout.method, free: 14)
        take(.sources, layout.sources, above: layout.flanks == nil ? 52 : 0, free: 14)
        take(.timeline, layout.timeline, above: layout.sources == nil ? 30 : 0)
    }

    // MARK: Pictures

    /// A body between two panels, with a rim in the color of the page.
    private func drawBody() -> CGImage? {
        let halo = NameArt.halo, side = 2 * (8 + halo)
        return nameArt.picture(CGSize(width: side, height: side)) { c in
            c.translateBy(x: side / 2, y: side / 2)
            c.rotate(by: .pi / 5)
            let parts = [CGRect(x: -8, y: -2.25, width: 5, height: 4.5), CGRect(x: -2, y: -3, width: 4, height: 6), CGRect(x: 3, y: -2.25, width: 5, height: 4.5)]
            c.setFillColor(look.theme.pageColor.copy(alpha: 0.8)!)
            c.fill(parts.reduce(CGRect.null) { $0.union($1.insetBy(dx: -halo, dy: -halo)) }.insetBy(dx: 0, dy: 0.5))
            c.setFillColor(look.theme.satellite)
            c.fill(parts + [CGRect(x: -3, y: -0.5, width: 6, height: 1)])
        }
    }
}
