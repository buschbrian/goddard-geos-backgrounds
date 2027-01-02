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
/// The mark is exactly on the reported place, and stays while it is in sight. The name stands off it, clear of the storm's own track, of
/// the home and of other events. It is there in full or not at all: where it finds no place, only the mark shows.
final class EventsLayer: CALayer {
    static let most = 6
    /// The widest line of a name.
    static let widest: CGFloat = 170
    private static let halo = NameArt.halo
    /// How far a name may stand off, the nearest first.
    private static let steps: [CGFloat] = [0, 14, 28, 42, 56]
    /// The room a name needs to come, and what it needs to stay. Between the two nothing changes, so nothing jumps.
    private static let (comes, stays): (CGFloat, CGFloat) = (16, 10)
    /// From the edge of the globe to a name, and how much of its strength a mark has where it can have one.
    private static let rim: CGFloat = 12, full = 0.95
    private static let inkWidth: CGFloat = 1.6, gapWidth: CGFloat = 0.7, beadWidth: CGFloat = 4.2, casing: CGFloat = 1.2

    private enum Side { case above, below, left, right }
    private struct Choice: Equatable { let side: Side, off: CGFloat }

    /// One event. Its pictures are drawn once, and then only moved.
    private final class Label {
        let mark = CALayer(), leader = CALayer(), leaderCasing = CALayer(), words = CALayer(), lines = (0..<3).map { _ in CALayer() }
        /// The track: its casing, and its ink on top.
        let casings = CALayer(), inks = CALayer()
        var event: NaturalEvent?, block = Block(kind: "", lines: [], widths: [], size: .zero)
        var form: Mark?
        var alpha = 0.0, leaving = false, comesBack = false, clearance = Clearance()
        /// Where the name stands. It fades before it moves, so it is never seen to jump.
        var choice: Choice?, moves = false, said = 0.0
        /// The room it needs to come. More each time it had to move, so that it does not hop from place to place where events are close.
        var room = EventsLayer.comes
        var spot = Spot(anchor: .zero, mark: .zero, line: [], beads: [], pieces: [], strength: 0), box = CGRect.null
        var parts: [CALayer] { [casings, inks, leaderCasing, leader, mark, words] }
    }
    /// The words of an event as they are set.
    private struct Block { let kind: String, lines: [String], widths: [CGFloat], size: CGSize }
    /// Where things are on the screen: the mark, and a storm's track behind it, as a line with a bead on each report there is room for.
    private struct Spot { let anchor: CGPoint, mark: CGRect, line: [Stroke], beads: [Stroke], pieces: [CGRect], strength: Double }
    /// A line with round ends, or a bead where both ends are one.
    struct Stroke {
        let from: CGPoint, to: CGPoint, width: CGFloat
        var length: CGFloat { hypot(to.x - from.x, to.y - from.y) }
    }

    struct Shown {
        let name: String, anchor: CGPoint, box: CGRect, opacity: Double
        /// What stands beside the words, and needs room too: the event's mark, and the track of a storm.
        var marks: [CGRect] = [], markOpacity = 0.0

        init(name: String, anchor: CGPoint, box: CGRect, opacity: Double, marks: [CGRect]? = nil, markOpacity: Double? = nil) {
            (self.name, self.anchor, self.box, self.opacity) = (name, anchor, box, opacity)
            self.marks = marks ?? [CGRect(x: anchor.x - 8, y: anchor.y - 8, width: 16, height: 16)]
            self.markOpacity = markOpacity ?? opacity
        }
    }

    private let look: Style, pixelsPerPoint: CGFloat
    /// In the inks for the layers on screen.
    private var arts: [NaturalEvent.Kind: NameArt] = [:], kindArts: [NaturalEvent.Kind: NameArt] = [:], trackInk: CGColor?, drawn: [Mark: CGImage] = [:], blocks: [String: Block] = [:]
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
    private let globe = CALayer(), tracks = CALayer(), heading: TextLine, credit: TextLine, key: EventKey
    private var layout: Layout?, hasHeading = false, keyPlace: (x: CGFloat, baseline: CGFloat, isLeft: Bool) = (0, 0, true), creditPlace: (x: CGFloat, baseline: CGFloat, isLeft: Bool) = (0, 0, true)
    /// On a small screen with a forecast, the line about the present is where the credit would be.
    private var isRaised = false
    /// The words beside the globe stay without the panels, and move to the short credit.
    var showsPanels = true {
        didSet { if showsPanels != oldValue, let layout { place(layout) } }
    }

    init(pixelsPerPoint: CGFloat, look: Style = Style()) {
        (self.pixelsPerPoint, self.look) = (pixelsPerPoint, look)
        heading = TextLine(size: 12, weight: .semibold, scale: pixelsPerPoint, theme: look.theme)
        credit = TextLine(size: Layout.text, scale: pixelsPerPoint, theme: look.theme)
        key = EventKey(pixelsPerPoint: pixelsPerPoint, look: look)
        super.init()
        addSublayer(globe)
        globe.allowsGroupOpacity = false
        // Under every name and mark.
        globe.addSublayer(tracks)
        for label in labels {
            label.lines.forEach(label.words.addSublayer)
            for part in label.parts {
                part.isHidden = true
                (part === label.casings || part === label.inks ? tracks : globe).addSublayer(part)
            }
        }
        for line in [heading, credit, key] { addSublayer(line) }
        heading.say("EVENTS")
    }

    override init(layer: Any) {
        let other = layer as! EventsLayer
        (look, pixelsPerPoint, heading, credit, key) = (other.look, other.pixelsPerPoint, TextLine(layer: other.heading), TextLine(layer: other.credit), EventKey(layer: other.key))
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
        let isUnderMethod = isFull && layout.flanks != nil, method = layout.method?.snapped(to: pixelsPerPoint)
        let y = isUnderMethod ? method!.minY + Layout.lowerLine(4)
            : isFull ? block.maxY + 18 : showsPanels && layout.sources == nil ? block.maxY + (isRaised ? 58 : 22) : layout.creditLine + CGFloat(layout.creditLines) * Layout.line
        creditPlace = (x, y, isLeft)
        heading.put(x: x, baseline: y + 21, edge: isLeft ? .left : .right)
        // On a small screen the key stays where it is when the credit makes room, and without panels it is level with the line about now across the globe.
        let small = showsPanels ? block.maxY + 40 : block.minY + Layout.dateLine
        (hasHeading, keyPlace) = (isFull && layout.flanks != nil ? false : isFull, (x, isUnderMethod ? method!.minY + Layout.lowerLine(0) + 27 : isFull ? y + 21 : layout.sources == nil ? small : y + Layout.line, isLeft))
        sayCredit()
    }

    /// It may reach a little into the clear space beside its column.
    private func sayCredit() {
        credit.say(EventFeed.credit(wanted) { credit.width(of: $0) <= Layout.labelWidth + 4 })
        let kinds = layers.reduce(into: Set()) { $0.formUnion($1.events) }
        guard let layout else { return }
        credit.widest = nil
        if layout.isStacked, showsPanels, layout.hasFullCredit, let block = layout.sources {
            // A block of its own over how it is made, as high as its lines and those under it need.
            let isLeft = layout.isOnLeft(block), x = isLeft ? block.minX : block.maxX, first = layers.first ?? .salt
            credit.widest = Layout.side.width
            // The name of the tracker stays on one line.
            credit.say((credit.string as? String ?? "").replacingOccurrences(of: "NASA EONET", with: "NASA\u{a0}EONET"))
            credit.put(x: x, baseline: block.minY + LabelsLayer.overSources(look, first, scale: pixelsPerPoint, in: layout) + TextLine.height(first.method, scale: pixelsPerPoint, step: layout.step) + layout.headed + layout.between, edge: isLeft ? .left : .right)
            key.show(wanted.isEmpty ? [] : kinds, arts, x: x, baseline: credit.firstBaseline + layout.headed, isLeft: isLeft, isClose: true, isNarrow: true, in: layout)
            heading.isHidden = true
            return
        }
        credit.put(x: creditPlace.x, baseline: creditPlace.baseline, edge: creditPlace.isLeft ? .left : .right)
        // Over the block that ends with the credit, or else in the place of the heading. Where the legend is close, halfway to its last line,
        // and with smaller marks where that is no more than two lines of text away, or where it is over the short credit.
        var baseline = keyPlace.baseline, isClose = !showsPanels || !layout.hasFullCredit
        if let side = layout.flanks?.left, showsPanels, layout.hasFullCredit {
            let foot = baseline - 27, top = side.minY + (layers.count > 1 ? 0 : 12)
            (baseline, isClose) = (min(baseline, (foot + top) / 2), top - foot < 43)
        }
        key.show(wanted.isEmpty ? [] : kinds, arts, x: keyPlace.x, baseline: baseline, isLeft: keyPlace.isLeft, isClose: isClose, in: layout)
        let isAbove = !key.isHidden
        // On an upright screen the globe may be in the way there, and the line over the legend is free.
        if !isAbove, !wanted.isEmpty, showsPanels, layout.hasFullCredit, layout.flanks == nil, let sources = layout.sources {
            let isLeft = layout.isOnLeft(layout.scale)
            key.show(kinds, arts, x: isLeft ? layout.scale.minX : layout.scale.maxX, baseline: sources.minY - 12, isLeft: isLeft, isClose: true, in: layout)
        }
        heading.isHidden = !hasHeading || isAbove
    }

    private var strength = 1.0
    var shown: [Shown] {
        held.map { label in
            Shown(name: label.event!.name, anchor: label.spot.anchor, box: label.box, opacity: Double(label.words.opacity) * strength,
                  marks: [label.spot.mark] + label.spot.pieces, markOpacity: Double(label.mark.opacity) * strength)
        }
    }
    /// The symbols as drawn, with their rims, whether or not their words show.
    var symbols: [CGRect] { isHidden ? [] : held.filter { Double($0.mark.opacity) * strength > 0 }.map { $0.spot.mark.insetBy(dx: -Self.halo, dy: -Self.halo) } }
    /// The tracks as drawn.
    var tracksShown: [(line: [Stroke], beads: [Stroke])] { held.map { ($0.spot.line, $0.spot.beads) } }

    /// Call with the moment the globe is drawn for. Without a time there is no later frame, so labels do not fade in.
    /// What is kept is for the home or the city visited, which the names of events make room for. What is clear is for satellites, which pass, so a name comes back.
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
            if moment.layers != layers {
                while !held.isEmpty { release(0) }
                layers = moment.layers
                mix()
            }
            isStale = false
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
        // Those that left for a flight may come back after it.
        let isMoving = moment.view?.isMoving ?? false, next = isMoving ? 1 : moment.view != nil ? 2 : 0
        if next != stage { gone.removeAll() }
        stage = next

        for i in held.indices.reversed() {
            if held[i].event!.isReadable(secondsPerDay), let spot = spot(held[i].event!, now, sight) { held[i].spot = spot } else { release(i) }
        }
        // Turning brings events together. The newer one moves its name, goes on without it, or leaves, before they touch.
        for (i, label) in held.enumerated() {
            let others = room(of: held[..<i]), between = Self.gap(label.spot.mark, others.solid)
            if between < Self.stays || isMoving { (label.leaving, label.comesBack) = (true, isMoving) }
            if let choice = label.choice {
                label.box = box(label.block, label.spot, choice).box
                if !label.moves, label.spot.strength < Self.full || !isClear(label, choice, others, kept, Self.stays) { (label.moves, label.room) = (true, min(label.room + 12, 40)) }
                if label.moves, !label.leaving {
                    label.said = elapsed.map { max(label.said - $0 / 0.3, 0) } ?? 0
                    if label.said == 0 { (label.choice, label.box, label.moves) = (nil, .null, false) }
                }
            }
            if label.choice == nil, !label.leaving, let choice = choose(label, others, kept) {
                // It starts to show in the next frame, so that it is never seen in two places.
                (label.choice, label.box, label.said) = (choice, box(label.block, label.spot, choice).box, elapsed == nil ? 1 : 0)
            } else if label.choice != nil, !label.moves, !label.leaving { label.said = elapsed.map { min(label.said + $0 / 0.4, 1) } ?? 1 }
            if let elapsed { label.alpha = min(max(label.alpha + elapsed / (label.leaving ? -0.3 : 0.6), 0), 1) } else { label.alpha = label.leaving ? 0 : 1 }
            func share(_ room: CGFloat) -> Double { Double(min(max(room / 10, 0), 1)) }
            label.mark.opacity = Float(label.spot.strength * label.alpha * share(between))
            // All of these are 1 where the name may stay, and only hurry one that is already leaving.
            let near = min(Self.gap(label.box, others.solid), Self.gap(label.box, label.spot.pieces + [kept].compactMap { $0 }) * 2, inside(label.box) - 2)
            label.words.opacity = label.choice == nil ? 0 : Float(label.alpha * label.said * min(label.spot.strength / Self.full, 1) * share(near))
        }
        for i in held.indices.reversed() where held[i].leaving && held[i].alpha == 0 {
            if !held[i].comesBack { gone.insert(held[i].event!.id) }
            release(i)
        }
        for event in wanted where !isMoving {
            if held.count == Self.most && gone.isEmpty { break }
            guard event.isReadable(secondsPerDay), !held.contains(where: { $0.event!.id == event.id }) else { continue }
            guard let spot = spot(event, now, sight) else { gone.remove(event.id); continue }
            // Neighboring fires often share one name, which is worth saying once.
            guard held.count < Self.most, !gone.contains(event.id), !held.contains(where: { $0.event!.name == event.name }) else { continue }
            let others = room(of: held[...])
            guard Self.gap(spot.mark, others.solid) >= Self.comes, let label = labels.first(where: { $0.event == nil }) else { continue }
            (label.event, label.block, label.spot) = (event, block(event), spot)
            label.room = Self.comes
            let choice = choose(label, others, kept)
            // Where only other events are in the way of its name, one that can have a name goes first.
            if choice == nil, choose(label, ([], []), kept) != nil { label.event = nil; continue }
            hold(label, choice, alpha: elapsed == nil ? 1 : 0)
        }
        for label in held {
            label.clearance.step(label.box.union(label.spot.mark), from: clear, by: elapsed.map { $0 / 0.3 } ?? 1)
            label.words.opacity *= Float(label.clearance.value)
            draw(label, now)
        }
    }

    /// Nil when the event is not reported at that time or is on the far side.
    private func spot(_ event: NaturalEvent, _ now: Double, _ sight: Sight) -> Spot? {
        guard let reported = event.place(at: now), reported.strength > 0, let (anchor, facing) = sight.see(reported.point) else { return nil }
        let reach = event.mark(at: now).reach, strength = min(reported.strength, (facing - 0.1) / 0.1, (radius - reach - hypot(anchor.x - center.x, anchor.y - center.y)) / 8)
        guard strength > 0 else { return nil }
        /// Inside the globe, and for the line not under the mark either.
        func clip(_ a: CGPoint, _ b: CGPoint, _ width: CGFloat) -> [Stroke] {
            let d = CGPoint(x: b.x - a.x, y: b.y - a.y), long = d.x * d.x + d.y * d.y
            guard long > 0 else { return [] }
            func at(_ t: CGFloat) -> CGPoint { CGPoint(x: a.x + d.x * t, y: a.y + d.y * t) }
            /// The part of the line that is in a circle.
            func part(_ middle: CGPoint, _ r: CGFloat) -> (CGFloat, CGFloat)? {
                let p = CGPoint(x: a.x - middle.x, y: a.y - middle.y), half = (p.x * d.x + p.y * d.y) / long, root = half * half - (p.x * p.x + p.y * p.y - r * r) / long
                guard root > 0 else { return nil }
                let (from, to) = (max(-half - root.squareRoot(), 0), min(-half + root.squareRoot(), 1))
                return from < to ? (from, to) : nil
            }
            guard let all = part(center, radius - 4) else { return [] }
            guard let hidden = part(anchor, reach - 3.5) else { return [Stroke(from: at(all.0), to: at(all.1), width: width)] }
            return [(all.0, min(all.1, hidden.0)), (max(all.0, hidden.1), all.1)].filter { $0.0 < $0.1 }.map { Stroke(from: at($0.0), to: at($0.1), width: width) }
        }
        func seen(_ parts: [(from: SIMD3<Double>, to: SIMD3<Double>)], _ width: CGFloat) -> [Stroke] {
            parts.flatMap { part in sight.see(part.from).flatMap { a in sight.see(part.to).map { b in clip(a.point, b.point, width) } } ?? [] }
        }
        /// Each part begins and ends with half a space, so that parts join evenly.
        func dashed(_ one: Stroke) -> [Stroke] {
            let n = max((one.length / 7).rounded(), 1), x = (one.to.x - one.from.x) / n, y = (one.to.y - one.from.y) / n
            return stride(from: 0, to: n, by: 1).map { i in
                func at(_ t: CGFloat) -> CGPoint { CGPoint(x: one.from.x + x * (i + t), y: one.from.y + y * (i + t)) }
                return Stroke(from: at(0.25), to: at(0.75), width: one.width)
            }
        }
        // Thin and dashed where reports are missing.
        let line = seen(event.line(at: now, acrossGaps: true), Self.gapWidth).flatMap(dashed) + seen(event.line(at: now), Self.inkWidth)
        // First those that are apart on the globe itself, counted from the first report, so that the same ones show as it turns. Then on the screen.
        let apart: CGFloat = 10, track = event.track(at: now)
        var beads: [Stroke] = []
        for fix in event.beads(apart: apart / sight.radius) {
            guard let age = track.first(where: { $0.place == fix })?.age, let at = sight.see(fix)?.point else { continue }
            // It grows out of the line at the edge of the globe, and shrinks into it at the end of the tail.
            let share = min((radius - 4 - hypot(at.x - center.x, at.y - center.y)) / 6, CGFloat(1 - age) * 10, 1), width = Self.inkWidth + (Self.beadWidth - Self.inkWidth) * share
            guard share > 0, hypot(at.x - anchor.x, at.y - anchor.y) > reach + width / 2 + 1, beads.allSatisfy({ hypot($0.from.x - at.x, $0.from.y - at.y) >= apart }) else { continue }
            beads.append(Stroke(from: at, to: at, width: width))
        }
        return Spot(anchor: anchor, mark: CGRect(x: anchor.x - reach, y: anchor.y - reach, width: 2 * reach, height: 2 * reach), line: line, beads: beads, pieces: Self.pieces(line + beads), strength: strength)
    }

    /// The middle of a name is over or under the mark. Near the edge of the globe it holds back, and a name is fit for its place until its mark
    /// is past its end. How much is left till then is the second value.
    private func box(_ block: Block, _ spot: Spot, _ choice: Choice) -> (box: CGRect, left: CGFloat) {
        let off = 3 + choice.off, size = block.size, mark = spot.mark
        switch choice.side {
        case .left, .right:
            let box = CGRect(x: choice.side == .left ? mark.minX - off - size.width : mark.maxX + off, y: mark.midY - size.height / 2, width: size.width, height: size.height)
            return (box, inside(box) - Self.rim)
        case .above, .below:
            let y = choice.side == .below ? mark.minY - off - size.height : mark.maxY + off, far = max(abs(y - center.y), abs(y + size.height - center.y)), deep = radius - Self.rim
            let room = max(deep * deep - far * far, 0).squareRoot() - size.width / 2, x = min(max(mark.midX, center.x - max(room, 0)), center.x + max(room, 0))
            return (CGRect(x: x - size.width / 2, y: y, width: size.width, height: size.height), min(room, size.width / 2 - abs(x - mark.midX)))
        }
    }

    /// From the edge of the globe to the nearest corner.
    private func inside(_ box: CGRect) -> CGFloat {
        let x = max(abs(box.minX - center.x), abs(box.maxX - center.x)), y = max(abs(box.minY - center.y), abs(box.maxY - center.y))
        return radius - hypot(x, y)
    }

    /// From the mark to the nearest point of its name. Nil where they are next to each other.
    private static func leader(_ box: CGRect, _ spot: Spot) -> Stroke? {
        let to = CGPoint(x: min(max(spot.anchor.x, box.minX), box.maxX), y: min(max(spot.anchor.y, box.minY), box.maxY))
        let x = to.x - spot.anchor.x, y = to.y - spot.anchor.y, long = hypot(x, y), from = spot.mark.width / 2 + 3
        guard long - 2 > from + 2 else { return nil }
        func at(_ r: CGFloat) -> CGPoint { CGPoint(x: spot.anchor.x + x / long * r, y: spot.anchor.y + y / long * r) }
        return Stroke(from: at(from), to: at(long - 2), width: 1.2)
    }

    private func isClear(_ label: Label, _ choice: Choice, _ others: (solid: [CGRect], tracks: [CGRect]), _ kept: CGRect?, _ room: CGFloat) -> Bool {
        let (box, left) = box(label.block, label.spot, choice), kept = [kept].compactMap { $0 }
        guard left >= (room > Self.stays ? 4 : 0), Self.gap(box, others.solid) >= room, Self.gap(box, label.spot.pieces + others.tracks + kept) >= room * 0.6 else { return false }
        // From a mark that is over the home's name, the line has to cross it.
        let crossed = others.solid + kept.filter { !$0.intersects(label.spot.mark) }
        return Self.leader(box, label.spot).map { line in Self.pieces([line]).allSatisfy { Self.gap($0, crossed) >= (room > Self.stays ? 3 : 0) } } ?? true
    }

    /// The nearest place for a name that has the room, toward the middle of the globe where there is a choice. Nil where there is none.
    private func choose(_ label: Label, _ others: (solid: [CGRect], tracks: [CGRect]), _ kept: CGRect?) -> Choice? {
        guard label.spot.strength >= 1 else { return nil }
        let isNorth = label.event!.spans[0].fixes[0].place.y > sin(Double(look.tilt.latitude) * .pi / 180), isRight = label.spot.anchor.x > center.x
        let sides: [Side] = (isNorth ? [.below, .above] : [.above, .below]) + (isRight ? [.left, .right] : [.right, .left])
        for off in Self.steps {
            for side in sides {
                let choice = Choice(side: side, off: off)
                if isClear(label, choice, others, kept, label.room) { return choice }
            }
        }
        return nil
    }

    private func room(of labels: ArraySlice<Label>) -> (solid: [CGRect], tracks: [CGRect]) {
        (labels.flatMap { $0.choice == nil ? [$0.spot.mark] : [$0.box, $0.spot.mark] }, labels.flatMap { $0.spot.pieces })
    }

    private static func gap(_ a: CGRect, _ all: [CGRect]) -> CGFloat {
        all.reduce(.infinity) { min($0, max(a.minX - $1.maxX, $1.minX - a.maxX, a.minY - $1.maxY, $1.minY - a.maxY)) }
    }

    /// Lines in pieces small enough for their boxes to follow them.
    private static func pieces(_ strokes: [Stroke]) -> [CGRect] {
        strokes.flatMap { one -> [CGRect] in
            let n = max(Int(ceil(one.length / 12)), 1), wide = one.width / 2 + casing
            return (0..<n).map { i in
                func at(_ i: Int) -> CGPoint { let t = CGFloat(i) / CGFloat(n); return CGPoint(x: one.from.x + (one.to.x - one.from.x) * t, y: one.from.y + (one.to.y - one.from.y) * t) }
                let p = at(i), q = at(i + 1)
                return CGRect(x: min(p.x, q.x) - wide, y: min(p.y, q.y) - wide, width: abs(p.x - q.x) + 2 * wide, height: abs(p.y - q.y) + 2 * wide)
            }
        }
    }

    private func hold(_ label: Label, _ choice: Choice?, alpha: Double) {
        let event = label.event!, art = arts[event.kind]!, block = label.block
        (label.choice, label.moves, label.said, label.box) = (choice, false, choice == nil ? 0 : 1, choice.map { box(block, label.spot, $0).box } ?? .null)
        (label.alpha, label.leaving, label.comesBack, label.form, label.clearance) = (alpha, false, false, nil, Clearance())
        for (i, line) in label.lines.enumerated() {
            line.isHidden = i > block.lines.count
            guard !line.isHidden, let picture = i == 0 ? kindArts[event.kind]?.name(block.kind) : art.name(block.lines[i - 1]) else { continue }
            line.contents = picture
            line.bounds = CGRect(x: 0, y: 0, width: CGFloat(picture.width) / pixelsPerPoint, height: CGFloat(picture.height) / pixelsPerPoint)
        }
        (label.leader.backgroundColor, label.leaderCasing.backgroundColor) = (art.ink, look.theme.pageColor)
        label.mark.opacity = Float(label.spot.strength * alpha)
        label.words.opacity = choice == nil ? 0 : Float(alpha)
        for part in label.parts { part.isHidden = false }
        held.append(label)
    }

    private func release(_ i: Int) {
        let label = held.remove(at: i)
        label.event = nil
        for part in label.parts { part.isHidden = true }
    }

    private func draw(_ label: Label, _ now: Double) {
        let form = label.event!.mark(at: now), anchor = label.spot.anchor, art = arts[label.event!.kind]!
        if form != label.form {
            label.form = form
            if drawn[form] == nil { drawn[form] = art.picture(of: form) }
            label.mark.contents = drawn[form]
            let side = 2 * (form.reach + Self.halo)
            label.mark.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        }
        label.mark.position = anchor
        (label.leader.isHidden, label.leaderCasing.isHidden) = (true, true)
        if let choice = label.choice {
            label.words.position = CGPoint(x: label.box.midX, y: label.box.midY)
            // Against the mark where the name is beside it.
            let lean: CGFloat = choice.side == .left ? 1 : choice.side == .right ? -1 : 0
            var top = label.box.height / 2
            for (i, width) in label.block.widths.enumerated() {
                let height = i == 0 ? kindArts[label.event!.kind]!.height : art.height
                label.lines[i].position = CGPoint(x: (label.box.width - width) / 2 * lean, y: top - height / 2)
                top -= height
            }
            if let line = Self.leader(label.box, label.spot) {
                for (layer, width) in [(label.leaderCasing, line.width + 2 * Self.casing), (label.leader, line.width)] {
                    layer.isHidden = false
                    Self.set(layer, line, width: width)
                    layer.opacity = label.words.opacity
                }
            }
        }
        // All of the track's casing is under all of its ink.
        let strokes = label.spot.line + label.spot.beads
        for (layer, color, more) in [(label.casings, look.theme.pageColor, Self.casing), (label.inks, trackInk ?? art.ink, 0)] {
            layer.opacity = label.mark.opacity
            while (layer.sublayers?.count ?? 0) < strokes.count { layer.addSublayer(CALayer()) }
            for (i, one) in (layer.sublayers ?? []).enumerated() {
                let hidden = i >= strokes.count
                if one.isHidden != hidden { one.isHidden = hidden }
                guard !hidden else { continue }
                if one.backgroundColor != color { one.backgroundColor = color }
                Self.set(one, strokes[i], width: strokes[i].width + 2 * more)
            }
        }
    }

    private static func set(_ layer: CALayer, _ line: Stroke, width: CGFloat) {
        layer.bounds = CGRect(x: 0, y: 0, width: line.length + width, height: width)
        layer.cornerRadius = width / 2
        layer.position = CGPoint(x: (line.from.x + line.to.x) / 2, y: (line.from.y + line.to.y) / 2)
        layer.setAffineTransform(CGAffineTransform(rotationAngle: atan2(line.to.y - line.from.y, line.to.x - line.from.x)))
    }

    // MARK: Pictures

    /// The inks that stand clear of the data on screen.
    private func mix() {
        for (kind, one) in [(NaturalEvent.Kind.storm, MapClass.storm), (.fire, .fire)] {
            let ink = one.ink(over: layers, in: look)
            arts[kind] = NameArt(theme: look.theme, pixelsPerPoint: pixelsPerPoint, font: one.font, ink: ink, isSoft: true)
            kindArts[kind] = NameArt(theme: look.theme, pixelsPerPoint: pixelsPerPoint, font: .systemFont(ofSize: 11, weight: .semibold), ink: ink, spacing: 0.4, isSoft: true)
        }
        trackInk = MapClass.line(arts[.storm]!.ink, on: look.theme)
        drawn.removeAll()
    }

    private func block(_ event: NaturalEvent) -> Block {
        if let known = blocks[event.name] { return known }
        let art = arts[event.kind]!, kindArt = kindArts[event.kind]!, words = event.words, lines = NaturalEvent.fold(words.name, to: Self.widest, width: art.width)
        let widths = [kindArt.width(words.kind)] + lines.map(art.width)
        let block = Block(kind: words.kind, lines: lines, widths: widths, size: CGSize(width: widths.max()!, height: kindArt.height + CGFloat(lines.count) * art.height))
        blocks[event.name] = block
        return block
    }
}

/// What the marks mean, on one line. Only the kinds that the layer on screen has.
final class EventKey: CALayer {
    private let marks: [CALayer], words: [TextLine], pixelsPerPoint: CGFloat

    init(pixelsPerPoint: CGFloat, look: Style) {
        self.pixelsPerPoint = pixelsPerPoint
        marks = (0..<3).map { _ in CALayer() }
        words = (0..<4).map { _ in TextLine(size: 12, scale: pixelsPerPoint, theme: look.theme) }
        super.init()
        for part in marks + words { addSublayer(part) }
    }
    override init(layer: Any) { (marks, words, pixelsPerPoint) = ([], [], 1); super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError("not used") }

    /// With smaller marks where there is little room, and hidden where even that would meet the globe. About the Data says the same at length.
    func show(_ kinds: Set<NaturalEvent.Kind>, _ arts: [NaturalEvent.Kind: NameArt], x: CGFloat, baseline: CGFloat, isLeft: Bool, isClose: Bool, isNarrow: Bool = false, in layout: Layout) {
        isHidden = !(isClose ? [0.75] : [1, 0.75]).contains { fits(kinds, arts, size: $0, x: x, baseline: baseline, isLeft: isLeft, isNarrow: isNarrow, in: layout) }
    }

    private func fits(_ kinds: Set<NaturalEvent.Kind>, _ arts: [NaturalEvent.Kind: NameArt], size: CGFloat, x: CGFloat, baseline: CGFloat, isLeft: Bool, isNarrow: Bool, in layout: Layout) -> Bool {
        let storms: [(Mark, String, NaturalEvent.Kind)] = [(.storm(.below, isSouth: false), "storm", .storm), (.storm(.hurricane, isSouth: false), "\(Int(NaturalEvent.hurricane))+ kt", .storm)]
        let all = (storms + [(.fire(0), "wildfire", .fire)]).filter { kinds.contains($0.2) }, after: CGFloat = isNarrow ? 3 : 4
        var before: CGFloat = isNarrow ? 6 : 8
        for part in marks + words { part.isHidden = true }
        guard !all.isEmpty else { return false }
        let texts = ["Reported:"] + all.map(\.1), widths = zip(words, texts).map { line, text in line.say(text); return line.width(of: text) - 1 }
        var whole = widths.reduce(0, +) + all.reduce(0) { $0 + 2 * size * $1.0.reach + before + after }
        // At the right, a line almost as long as its column is as long.
        if !isLeft, abs(Layout.labelWidth - whole) < 8 { (before, whole) = (before + (Layout.labelWidth - whole) / CGFloat(all.count), Layout.labelWidth) }
        let start = isLeft ? x : x - whole, box = CGRect(x: start, y: baseline - 4, width: whole, height: 16).applying(CGAffineTransform(scaleX: layout.zoom, y: layout.zoom))
        let near = CGPoint(x: min(max(layout.center.x, box.minX), box.maxX), y: min(max(layout.center.y, box.minY), box.maxY))
        guard hypot(near.x - layout.center.x, near.y - layout.center.y) > layout.radius + 6, whole <= Layout.labelWidth + 4 else { return false }
        var at = start + widths[0]
        words[0].put(x: start, baseline: baseline)
        words[0].isHidden = false
        for (i, one) in all.enumerated() {
            at += before + size * one.0.reach
            if let picture = arts[one.2]?.picture(of: one.0) { marks[i].contents = picture }
            marks[i].bounds = CGRect(x: 0, y: 0, width: 2 * size * (one.0.reach + NameArt.halo), height: 2 * size * (one.0.reach + NameArt.halo))
            marks[i].position = CGPoint(x: at, y: baseline + 4)
            at += size * one.0.reach + after
            if i == all.count - 1, !isLeft { words[i + 1].put(x: x, baseline: baseline, edge: .right) } else { words[i + 1].put(x: at, baseline: baseline) }
            at += widths[i + 1]
            (marks[i].isHidden, words[i + 1].isHidden) = (false, false)
        }
        return true
    }
}
