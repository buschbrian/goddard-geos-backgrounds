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

/// Scientific satellites over the globe where they are now, whatever date the globe shows. SatelliteWords says so.
/// Covers the screen in text points, like the other text.
final class SatellitesLayer: CALayer {
    /// A trail goes back in so many steps at most, and is as long as this on the screen. One that would be shorter than the least is left out.
    static let pieces = 8, pieceSeconds = 45.0
    static let trailLength: CGFloat = 44, leastTrail: CGFloat = 16
    private static let half = SatelliteStyle.half + NameArt.halo, fadeTime = 0.35
    /// A name is this much nearer its own mark than any other. A mark without room for a name of its own counts in that of one this near.
    static let clearer: CGFloat = 12, near: CGFloat = 40

    /// Where a name stands. Above and below it slides across its satellite as the globe turns, as the names of cities do, unless only one that
    /// starts there, at -1, ends there, at 1, or is between has room. Beside it a lean is up or down.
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
        /// Those of its family drawn as this one mark, itself among them. Empty when it is drawn as another. Names, because marks that held one another would never go.
        var members: [String] = []
        /// The mark whose name counts this one, and for that mark how many satellites it counts so.
        weak var leader: Mark?
        var followers = 0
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
    struct Shown { let id: String, leader: String?, members: [String], name: String, isHigh: Bool, isStrong: Bool, anchor: CGPoint, opacity: Double, box: CGRect?, trail: [CGPoint] }

    private let look: Style, pixelsPerPoint: CGFloat, art: NameArt, strongArt: NameArt
    private let marks = Satellite.all.map(Mark.init), families: [[Mark]], order = Satellite.all.map(\.id), globe = CALayer()
    private let pictures: [CGImage?]
    /// Those that stand somewhere on the screen now.
    private var present: [Mark] = []
    /// Goes under the names of cities and events. The marks go over them.
    let trails = CALayer()
    private var layout: Layout?, center = CGPoint.zero, radius = 0.0
    private var tracks: [String: SatelliteTrack] = [:]
    /// The time the satellites stand at.
    private var stands: Double?, last: CFTimeInterval?, sought = 0.0
    /// A mark that comes or goes has its name when it is stronger than this. In a still a faint one has it too.
    private var faintest = 0.9
    /// Where the words beside the globe are, the card of a satellite among them, and how far past the globe's edge there are none.
    private(set) var panels: [CGRect] = []
    private var beside: [CGRect] = []
    /// Where the symbols of events are. They are on their places and cannot make room, so no satellite and no name of one is on them.
    private var symbols: [CGRect] = []
    private var sky = 0.0
    private var wordsAt: (isShown: Bool, layers: Int)?
    private var spotlight = Spotlight()
    /// Shown in place of taking turns, in a still. There is no other moment to see it in, so it is never faint while it is in sight.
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
        tracks = Dictionary((all ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        stands = nil
    }

    /// Without a position for now, nothing may say that there is one.
    func knows(_ now: Date) -> Bool { !isHidden && tracks.values.contains { $0.place(at: now.timeIntervalSince1970) != nil } }

    /// About the satellite in the spotlight, where it is at that time.
    func card(at now: Date) -> SatelliteCard? {
        guard !isHidden, let id = described, let satellite = Satellite.all.first(where: { $0.id == id }), let place = tracks[id]?.place(at: now.timeIntervalSince1970) else { return nil }
        return SatelliteCard(satellite, at: place)
    }

    private var drawn: [Mark] { isHidden ? [] : present }
    var shown: [Shown] {
        drawn.map { mark in
            Shown(id: mark.satellite.id, leader: mark.leader?.satellite.id, members: mark.members, name: mark.text, isHigh: mark.isHigh, isStrong: mark.isStrong, anchor: mark.anchor, opacity: mark.strength,
                  box: mark.alpha > 0 ? mark.box : nil, trail: mark.path)
        }
    }

    /// Everything named on the globe. Marks stand first, whatever is there, with the name in the spotlight. Then events and cities make room,
    /// and the names of other satellites take what is left.
    func arrange(_ moment: Engine.Moment, now: Date, at time: CFTimeInterval?, every step: Double = 0.25, secondsPerDay: Double = 8, showsWords: Bool = true, words: [CGRect] = [],
                 events: EventsLayer?, places: PlacesLayer) {
        let kept = places.kept(for: moment.view)
        // A still has no frame before it in which they were drawn.
        if time == nil, !isHidden { events?.update(moment, at: nil, secondsPerDay: secondsPerDay, kept: places.kept(for: moment.view, longitude: moment.longitude)) }
        symbols = events?.symbols ?? []
        stand(moment, now: now, every: step, showsWords: showsWords, words: words)
        let passed = time.flatMap { now in last.map { now - $0 } } ?? .infinity, fade = passed < 0 || passed > 0.9 ? 1 : passed / Self.fadeTime
        last = time
        faintest = fade == 1 ? 0.5 : 0.9
        if fade == 1 { for mark in marks { mark.leader = nil } }
        count()
        let lit = drawn.first { $0.isStrong }
        if let lit { find(lit, fade: fade, held: panels + symbols + [kept].compactMap { $0 }, isMoving: false) }
        let clear = drawn.map(\.bodyBox) + (lit?.spot == nil ? [] : [lit!.box])
        func report() -> [EventsLayer.Shown] {
            events?.update(moment, at: time, secondsPerDay: secondsPerDay, kept: places.kept(for: moment.view, longitude: moment.longitude), clear: clear)
            return events.map { $0.isHidden ? [] : $0.shown } ?? []
        }
        var reported = report()
        if places.giveWay(to: reported, view: moment.view, longitude: moment.longitude, at: time) { reported = report() }
        places.update(longitude: moment.longitude, view: moment.view, events: reported, clear: clear, at: time)
        symbols = events?.symbols ?? []
        name(names: (places.isHidden ? [] : places.shown) + reported, kept: kept, lit: lit, fade: fade, isMoving: moment.view?.isMoving ?? false)
    }

    /// Puts the marks where they are now, which is the real time. The moment gives only the view. The satellites move on every so many seconds,
    /// and turn with the globe each time.
    private func stand(_ moment: Engine.Moment, now: Date, every step: Double, showsWords: Bool, words: [CGRect]) {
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
        panels = beside + words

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
            let isChosen = mark.satellite.id == chosen
            mark.strength = min(mark.strength, ((isChosen && zoom == 1 ? 1.15 * radius : edge) - out) / 3)
            // No mark is on a line of words, or on the symbol of an event.
            if let gap = (words + symbols).map({ mark.bodyBox.gap(to: $0) }).min() { mark.strength = min(mark.strength, (gap - (isChosen ? SatelliteStyle.strongHalf - SatelliteStyle.half : 0)) / 6) }
            mark.strength = mark.strength <= 0 || isChosen && !bounds.insetBy(dx: 10, dy: 10).contains(mark.anchor) ? 0 : isChosen ? 1 : mark.strength
        }
        if chosen == nil { spotlight.step(Set(marks.lazy.filter { $0.strength == 1 }.map(\.satellite.id)), of: order, at: now) }
        gather()
        present = marks.filter(\.isShown)
        for mark in marks where !mark.isHigh { follow(mark, sight, edge, words) }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        (globe.opacity, trails.opacity) = (Float(moment.view?.opacity ?? 1), Float(moment.view?.opacity ?? 1))
        for mark in marks {
            mark.body.isHidden = !mark.isShown
            guard mark.isShown else { continue }
            let isStrong = mark.members.contains { $0 == described }
            if isStrong != mark.isStrong {
                mark.isStrong = isStrong
                show(mark.body, pictures[(mark.isHigh ? 2 : 0) + (isStrong ? 1 : 0)])
            }
            mark.body.opacity = Float(mark.strength)
            mark.body.position = mark.anchor
        }
        for mark in marks { if let leader = mark.leader, !mark.isShown || !leader.isShown || leader.leader != nil || mark.isStrong || min(apart(mark, leader), away(leader.box, mark.anchor)) > 1.25 * Self.near { mark.leader = nil } }
    }

    private func apart(_ a: Mark, _ b: Mark) -> CGFloat { hypot(a.anchor.x - b.anchor.x, a.anchor.y - b.anchor.y) }
    private func away(_ box: CGRect, _ p: CGPoint) -> CGFloat { hypot(max(box.minX - p.x, 0, p.x - box.maxX), max(box.minY - p.y, 0, p.y - box.maxY)) }

    /// What each name says: "NOAA-20", "MMS ×4", or with those that it counts "MMS 1, with 3 more".
    private func count() {
        for mark in marks { mark.followers = 0 }
        for mark in marks { if let leader = mark.leader { leader.followers += mark.members.count } }
        for mark in marks where mark.isShown {
            let family = mark.members.count, isOne = family == 1 || mark.isStrong, more = mark.followers + (isOne ? family - 1 : 0)
            mark.text = (isOne ? mark.satellite.short : "\(mark.satellite.family!) ×\(family)") + (more == 0 ? "" : ", with \(more) more")
        }
    }

    /// The marks that a name there could be taken for.
    private func others(near box: CGRect, of mark: Mark, by least: CGFloat = SatellitesLayer.clearer) -> [Mark] {
        let own = away(box, mark.anchor)
        return drawn.filter { $0 !== mark && away(box, $0.anchor) < own + ($0.leader === mark ? mark.isStrong ? 1 : least / 2 : least) }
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
            guard let set = groups[ObjectIdentifier(mark)] else { mark.members = [mark.satellite.id]; continue }
            let first = set.first { $0.satellite.id == described } ?? set.min { order.firstIndex(of: $0.satellite.id)! < order.firstIndex(of: $1.satellite.id)! }!
            if first === mark { mark.members = set.map(\.satellite.id) }
        }
    }

    /// Back along the way it came, as long as a trail is, or to where it comes into sight or from under words.
    private func follow(_ mark: Mark, _ sight: Sight, _ edge: Double, _ words: [CGRect]) {
        mark.path.removeAll(keepingCapacity: true)
        mark.extent = 0
        guard mark.isShown else { return }
        mark.path.append(mark.anchor)
        for place in mark.places.dropFirst() {
            guard let place, let (point, _) = sight.seeAbove(place), hypot(point.x - center.x, point.y - center.y) < edge, !words.contains(where: { $0.contains(point) }) else { break }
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
        var held = panels + symbols + others + [kept].compactMap { $0 }
        if let lit {
            // It waits for a name that is leaving.
            if lit.spot != nil, fade < 1, others.contains(where: lit.box.intersects) { lit.alpha = max(lit.alpha - 2 * fade, 0) }
            held.append(lit.box)
        }
        let before = held
        // A still has no later frame in which those without a name are counted in another. Else that is tried a few times a second.
        let isDue = fade == 1 || last! - sought > 0.25
        if isDue { sought = last ?? 0 }
        for _ in 0..<(fade < 1 ? 1 : marks.count) {
            held = before
            for rank in 0...2 { for mark in marks where mark.rank == rank && mark.isShown && mark !== lit {
                if mark.leader != nil { mark.spot = nil; mark.alpha = max(mark.alpha - fade, 0); continue }
                find(mark, fade: fade, held: held, isMoving: isMoving)
                if mark.alpha > 0 { held.append(mark.box) }
            } }
            if isMoving || !isDue || !follow(before) { break }
        }
        for mark in marks {
            if !mark.isShown { (mark.spot, mark.alpha) = (nil, 0) }
            draw(mark)
        }
    }

    /// A mark that found no room for its name counts in that of one near it, or has a name that counts those near it, where the longer name has room.
    private func follow(_ held: [CGRect]) -> Bool {
        let all = drawn.filter { !$0.isStrong }
        func isNameless(_ mark: Mark) -> Bool { mark.leader == nil && mark.spot == nil && mark.alpha == 0 && mark.strength > faintest }
        func has(_ leader: Mark, _ more: [Mark]) -> Bool {
            for mark in more { mark.leader = leader }
            count()
            if !more.isEmpty, seek(leader, held + all.filter { one in one !== leader && one.alpha > 0 && !more.contains { $0 === one } }.map(\.box)) != nil { return true }
            for mark in more { mark.leader = nil }
            count()
            return false
        }
        for mark in all where isNameless(mark) {
            if mark.followers > 0 {
                for other in all where other.leader === mark { other.leader = nil }
                count()
                return true
            }
            let near = all.filter { $0 !== mark && $0.leader == nil && apart($0, mark) < Self.near }.sorted { apart($0, mark) < apart($1, mark) }
            let free = near.filter { $0.followers == 0 && $0.rank >= mark.rank }
            if near.contains(where: { $0.spot != nil && has($0, [mark]) }) || has(mark, free.filter(isNameless)) || has(mark, free) || has(mark, near.filter(isNameless)) { return true }
        }
        return false
    }

    /// A name that has its place keeps it while nothing comes near. Else it goes, and comes back where there is room.
    private func find(_ mark: Mark, fade: Double, held: [CGRect], isMoving: Bool) {
        if let spot = mark.spot {
            // One that has its place may come a little nearer to another mark than a new one.
            let others = others(near: box(of: mark, spot), of: mark, by: Self.clearer - 3)
            if mark.text != mark.drawn || isMoving || room(mark, spot, held) < (mark.isStrong ? 0 : 3) || others.contains(where: { !mark.isStrong || $0.leader !== mark }) { mark.spot = nil }
        }
        if mark.spot == nil {
            mark.alpha = max(mark.alpha - fade * (mark.isStrong ? 3 : 1), 0)
            if mark.alpha == 0 {
                mark.spot = isMoving ? nil : seek(mark, held) ?? (mark.isStrong ? gatherNames(mark, held) : nil)
                write(mark)
                mark.last = mark.spot ?? mark.last
            }
        }
        if mark.spot != nil { mark.alpha = min(mark.alpha + fade, 1) }
        mark.box = box(of: mark, mark.last, text: mark.drawn)
    }

    /// How far a name there is from everything.
    private func room(_ mark: Mark, _ spot: Spot, _ held: [CGRect]) -> CGFloat {
        let box = box(of: mark, spot), wide = CGRect(x: center.x - radius * 1.6, y: center.y - radius * 1.3, width: 3.2 * radius, height: 2.6 * radius).intersection(bounds.insetBy(dx: 12, dy: 12))
        guard wide.contains(box), !symbols.contains(where: { box.gap(to: $0) < 3 }), mark.isStrong ? !panels.contains(where: box.intersects) : mark.strength > faintest else { return -.infinity }
        // It may be close to those that it counts.
        let bodies = drawn.filter { $0 !== mark }.map { box.gap(to: $0.bodyBox) + ($0.leader === mark && !mark.isStrong ? 4 : 0) }
        return min(held.map(box.gap).min() ?? .infinity, bodies.min() ?? .infinity)
    }

    /// First on the side away from its trail.
    private func spots(of mark: Mark, leans: [Double], farther: [CGFloat]) -> [Spot] {
        let isRising = mark.path.count < 2 || mark.path[1].y < mark.path[0].y, sides: [Spot.Side] = isRising ? [.above, .below] : [.below, .above]
        let near = (sides + [.right, .left]).map { Spot(side: $0) } + sides.flatMap { side in leans.map { Spot(side: side, lean: $0) } }
        return farther.flatMap { more in near.map { Spot(side: $0.side, lean: $0.lean, farther: more) } }
    }

    /// Where its name has room and is clearly its own.
    private func seek(_ mark: Mark, _ held: [CGRect]) -> Spot? {
        // As far to the sides as the satellites, and rather no higher than the globe or the words beside it.
        let top = max(center.y + radius + 8, layout?.data?.maxY ?? 0), foot = center.y - radius - 8
        let limit = CGRect(x: center.x - radius * 1.15, y: foot, width: 2.3 * radius, height: top - foot).intersection(bounds.insetBy(dx: 12, dy: 0))
        let free = spots(of: mark, leans: [-1, 1], farther: mark.followers > 0 ? [0, 6, 12, 18] : [0]).filter { room(mark, $0, held) >= 6 && others(near: box(of: mark, $0), of: mark).isEmpty }
        // Rather not across a trail, and rather near the globe.
        return free.first { spot in
            let box = box(of: mark, spot)
            return limit.contains(box) && !drawn.contains { $0.path.dropFirst().contains(where: box.contains) }
        } ?? free.first { limit.contains(box(of: mark, $0)) } ?? free.first
    }

    /// The one in the spotlight always has its name. Where that would be as near to other marks, it counts them, as few as it can.
    private func gatherNames(_ mark: Mark, _ held: [CGRect]) -> Spot? {
        let leans = Array(stride(from: -1.0, through: 1, by: 0.25)), all = spots(of: mark, leans: leans, farther: [0, 6, 12, 18, 26, 36]) + leans.flatMap { lean in [Spot(side: .right, lean: lean), Spot(side: .left, lean: lean)] }
        var spot: Spot?
        for _ in 0..<8 {
            let worth = all.map { spot -> CGFloat in
                let costs = others(near: box(of: mark, spot), of: mark).map { $0.leader === mark ? 20 : 3 - $0.rank }
                return min(room(mark, spot, held), 3) * 100 - CGFloat(costs.reduce(0, +))
            }
            let best = worth.indices.max { worth[$0] < worth[$1] }!
            spot = worth[best] > -.infinity ? all[best] : nil
            let taken = spot.map { others(near: box(of: mark, $0), of: mark).filter { $0.leader !== mark } } ?? []
            guard !taken.isEmpty else { break }
            for other in drawn where other.leader.map({ one in taken.contains { $0 === one } }) ?? false { other.leader = nil }
            for other in taken { other.leader = mark }
            count()
        }
        return spot
    }

    private func write(_ mark: Mark) {
        guard mark.text != mark.drawn || mark.name.contents == nil else { return }
        mark.drawn = mark.text
        show(mark.name, art(for: mark).name(mark.text))
    }

    private func art(for mark: Mark) -> NameArt { mark.isStrong ? strongArt : art }
    private func along(_ mark: Mark) -> Double { min(max((mark.anchor.x - center.x) / radius, -1), 1) }
    private func box(of mark: Mark, _ spot: Spot, text: String? = nil) -> CGRect {
        let art = art(for: mark), width = art.width(text ?? mark.text), height = art.height, p = mark.anchor
        let half = mark.isStrong ? SatelliteStyle.strongHalf : SatelliteStyle.half, reach = half + 2 + spot.farther
        let x = spot.lean.map { p.x - half * $0.magnitude * ($0 < 0 ? 1 : -1) - width * ($0 + 1) / 2 } ?? p.x - width * (along(mark) + 1) / 2
        let y = p.y - height / 2 + (spot.lean ?? 0) * height
        return switch spot.side {
        case .above: CGRect(x: x, y: p.y + reach, width: width, height: height)
        case .below: CGRect(x: x, y: p.y - reach - height, width: width, height: height)
        case .right: CGRect(x: p.x + reach + 2, y: y, width: width, height: height)
        case .left: CGRect(x: p.x - reach - 2 - width, y: y, width: width, height: height)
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
        beside = []
        /// The side that faces the globe is free as far as lines of words end before it. Three of them keep a line of words while any panel is on.
        func take(_ panel: Panel, _ r: CGRect?, above: CGFloat = 0, below: CGFloat = 0, free: CGFloat = 0) {
            guard showsWords, layout.shows(panel) || layout.showsAny && [.dataset, .method, .timeline].contains(panel), let r else { return }
            beside.append(CGRect(x: layout.isOnLeft(r) ? r.minX : r.minX + free, y: r.minY - below, width: r.width - free, height: r.height + below + above))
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
        let room = beside.map { hypot(max($0.minX - center.x, 0, center.x - $0.maxX), max($0.minY - center.y, 0, center.y - $0.maxY)) }.min() ?? .infinity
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
