import AppKit
import simd

/// A city on the globe, to find your way by.
struct Place {
    let name: String, latitude: Double, longitude: Double, point: SIMD3<Double>, isSouth: Bool
    /// At most one of a person's own cities. Its name has its own color and comes before every other.
    var isHome = false
    init(_ name: String, _ latitude: Double, _ longitude: Double, isHome: Bool = false) {
        (self.name, self.latitude, self.longitude, self.isHome) = (name, latitude, longitude, isHome)
        (point, isSouth) = (NaturalEvent.point(latitude: latitude, longitude: longitude), latitude < 0)
    }

    /// The same city, home or not.
    func isSame(_ other: Place?) -> Bool { name == other?.name && point == other?.point }

    /// Mostly capitals, spread so that every side of the globe has some. Where two come close, the first one stays.
    /// Places are from Natural Earth's populated places, 1:10 million.
    static let all = [
        Place("Washington, D.C.", 38.90, -77.01), Place("London", 51.50, -0.12), Place("Tokyo", 35.69, 139.75), Place("Cairo", 30.05, 31.25),
        Place("New Delhi", 28.60, 77.20), Place("Brasília", -15.78, -47.92), Place("Canberra", -35.28, 149.13), Place("Cape Town", -33.92, 18.43),
        Place("Nairobi", -1.28, 36.81), Place("Mexico City", 19.44, -99.13), Place("Beijing", 39.90, 116.39), Place("Honolulu", 21.30, -157.86),
        Place("Salt Lake City", 40.78, -111.93), Place("Buenos Aires", -34.61, -58.43), Place("Moscow", 55.75, 37.61), Place("Jakarta", -6.17, 106.83),
        Place("Dakar", 14.72, -17.48), Place("Reykjavík", 64.14, -21.94), Place("Wellington", -41.29, 174.78), Place("Lima", -12.05, -77.05),
        Place("Anchorage", 61.21, -149.89), Place("Manila", 14.61, 120.98), Place("Riyadh", 24.63, 46.72), Place("Perth", -31.95, 115.84),
        Place("Astana", 51.18, 71.43), Place("Antananarivo", -18.91, 47.51), Place("Papeete", -17.53, -149.57), Place("Abuja", 9.05, 7.49),
        Place("Bangkok", 13.75, 100.51), Place("Bogotá", 4.60, -74.09), Place("Suva", -18.13, 178.44), Place("Rome", 41.90, 12.48),
        Place("Nuuk", 64.20, -51.73), Place("Port Moresby", -9.46, 147.19), Place("Yakutsk", 62.03, 129.74), Place("Lisbon", 38.72, -9.15),
        Place("Punta Arenas", -53.16, -70.94), Place("McMurdo Station", -77.73, 166.87),
    ]
}

/// How many cities there are to show. Each choice adds to the one before it, and names still give way where they would meet.
enum CityDensity: String, CaseIterable {
    case own, few, standard, many, most

    var name: String {
        switch self {
        case .own: "Only Yours"
        case .few: "Fewer"
        case .standard: "Standard"
        case .many: "More"
        case .most: "Most"
        }
    }

    /// The cities of More and of Most, from the file made by tools/cities.py.
    private static let others: [[Place]] = {
        let file = Bundle.main.url(forResource: "cities", withExtension: "txt") ?? URL(filePath: "Resources/cities.txt")
        return ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n\n").map { group in
            group.split(separator: "\n").compactMap { line in
                let parts = line.split(separator: "\t")
                guard parts.count == 3, let latitude = Double(parts[1]), let longitude = Double(parts[2]) else { return nil }
                return Place(String(parts[0]), latitude, longitude)
            }
        }
    }()

    /// So many names that one is always near another. Each is then shown or not, with a short fade between, and none stays half faded.
    var isCrowded: Bool { self == .many || self == .most }

    var places: [Place] {
        switch self {
        case .own: []
        case .few: Array(Place.all.prefix(16))
        case .standard: Place.all
        case .many: Place.all + Self.others.prefix(1).joined()
        case .most: Place.all + Self.others.joined()
        }
    }
}

/// Names of cities at their places on the globe. They belong to the globe, so they stay while the data changes.
final class PlacesLayer: CALayer {
    private let art: NameArt, homeArt: NameArt, look: Style
    private var center = CGPoint.zero, radius = 0.0
    private let marks: [(place: Place, dot: CALayer, text: CALayer)], pixelsPerPoint: CGFloat
    /// What stands under the home's name: the words, and the longest they get for these layers, so that its room does not change with every field.
    struct Note: Equatable { let text: String, widest: String, strength: Double }
    var note: Note?
    private let noteArt: NameArt, noteLayer = CALayer()
    private var noteText = ""
    private(set) var shown: [EventsLayer.Shown] = []
    /// For a crowded list: how far each name has faded in, and whether it has its place.
    private let isCrowded: Bool
    private var fades: [(value: Double, isOn: Bool, box: CGRect)], last: Double?
    private var clearances: [Clearance]
    /// Where a name stands at its dot: 0 is the usual side, over or under it, 1 the other of the two, 2 the right and 3 the left.
    private struct Stand: Equatable { var side = 0, off: CGFloat = 0 }
    /// Only for the home and the city visited, whose names go to another side where the symbol of an event needs the place. A name fades before it moves.
    private var turns: [(at: Stand, next: Stand?, value: Double)]
    private static let fadeTime = 0.35
    private static let apart: CGFloat = 8
    /// Seconds after a visit in which names still take their time.
    private var settling = 0.0

    /// A person's own cities come first, so a name too close to one gives way.
    init(pixelsPerPoint: CGFloat, look: Style = Style(), own: [Place] = [], cities: CityDensity = .standard) {
        (self.look, self.pixelsPerPoint) = (look, pixelsPerPoint)
        func named(_ kind: MapClass) -> NameArt { NameArt(theme: look.theme, pixelsPerPoint: pixelsPerPoint, font: kind.font, ink: kind.inks(in: look.theme)[0], dotRadius: kind.mark.reach) }
        let (art, homeArt) = (named(.place), named(.home))
        (self.art, self.homeArt) = (art, homeArt)
        noteArt = NameArt(theme: look.theme, pixelsPerPoint: pixelsPerPoint, font: .monospacedDigitSystemFont(ofSize: MapClass.place.font.pointSize, weight: .medium), ink: look.theme.home)
        let own = own.filter(\.isHome) + own.filter { !$0.isHome }
        marks = (own + cities.places.filter { place in !own.contains { $0.name == place.name } }).map { ($0, CALayer(), CALayer()) }
        (isCrowded, fades, clearances) = (cities.isCrowded, Array(repeating: (0, false, .null), count: marks.count), Array(repeating: Clearance(), count: marks.count))
        turns = Array(repeating: (Stand(), nil, 1), count: marks.count)
        super.init()
        let spots = [art, homeArt].map { ($0.dot(), 2 * ($0.dotRadius + NameArt.halo)) }
        for (place, dot, text) in marks {
            let (spot, side) = spots[place.isHome ? 1 : 0]
            dot.contents = spot
            dot.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            for part in [dot, text] {
                part.isHidden = true
                addSublayer(part)
            }
            if place.isHome {
                noteLayer.isHidden = true
                addSublayer(noteLayer)
            }
        }
    }
    override init(layer: Any) {
        let other = layer as! PlacesLayer
        (art, homeArt, noteArt, look, marks, pixelsPerPoint, isCrowded, fades, clearances, turns) = (other.art, other.homeArt, other.noteArt, other.look, [], other.pixelsPerPoint, other.isCrowded, [], [], [])
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func place(_ layout: Layout) {
        center = CGPoint(x: layout.center.x / layout.zoom, y: layout.center.y / layout.zoom)
        radius = layout.radius / layout.zoom
    }

    /// Whether a box this size is ever fully on the globe, which it is most nearly with its city straight ahead.
    private func fits(_ place: Place, from latitude: Double, width: CGFloat, height: CGFloat, reach: CGFloat) -> Bool {
        guard let (anchor, _) = Sight(center: center, radius: radius, longitude: place.longitude, latitude: latitude).see(place.point) else { return false }
        let bottom = place.isSouth ? anchor.y - reach - height : anchor.y + reach
        return hypot(width / 2, max(abs(bottom - center.y), abs(bottom + height - center.y))) <= radius - 20
    }

    /// The room a name takes. With a value under it, the name and the value are one box for every rule here.
    /// Where that box could never show, even with its city in the middle, the name stays and the value goes. It must not take the name with it.
    private func box(of place: Place, _ view: Flight.View?) -> (width: CGFloat, height: CGFloat, hasNote: Bool) {
        let art = place.isHome ? homeArt : art, named = art.width(place.name)
        guard place.isHome, let note else { return (named, art.height, false) }
        let width = max(named, noteArt.width(note.widest), noteArt.width(note.text)), height = art.height + noteArt.height
        // A visit brings its city to the middle, whatever the view was. On the way back the value stays until the name has faded.
        let isNear = view.map { ($0.showsPlace || $0.isLeaving && $0.share > 0.5) && place.isSame($0.place) } ?? false
        return fits(place, from: isNear ? place.latitude : Double(look.tilt.latitude), width: width, height: height, reach: art.dotRadius + 3) ? (width, height, true) : (named, art.height, false)
    }

    /// The name, which slides from the right of its dot to the left as the globe turns, so it needs no jump to stay inside. And both together.
    private func room(of place: Place, at anchor: CGPoint, _ view: Flight.View?, _ stand: Stand) -> (box: CGRect, whole: CGRect, hasNote: Bool) {
        let reach = (place.isHome ? homeArt : art).dotRadius + 3 + stand.off, (width, height, hasNote) = box(of: place, view), along = (anchor.x - center.x) / radius
        let x = stand.side < 2 ? anchor.x - width * (along + 1) / 2 : stand.side == 2 ? anchor.x + reach : anchor.x - reach - width
        let y = stand.side > 1 ? anchor.y - height / 2 : place.isSouth == (stand.side == 0) ? anchor.y - reach - height : anchor.y + reach
        let box = CGRect(x: x, y: y, width: width, height: height)
        return (box, box.union(CGRect(x: anchor.x - 4, y: anchor.y - 4, width: 8, height: 8)), hasNote)
    }
    /// Names fade near the edge of the globe.
    private func strength(of box: CGRect, _ facing: Double) -> Double {
        let x = max(abs(box.minX - center.x), abs(box.maxX - center.x)), y = max(abs(box.minY - center.y), abs(box.maxY - center.y))
        return min((radius - 10 - hypot(x, y)) / 10, (facing - 0.2) / 0.06, 1)
    }

    private func visited(_ view: Flight.View?) -> Int? { view.flatMap { view in view.isLeaving ? nil : marks.firstIndex { $0.place.isSame(view.place) } } }

    /// What events make room for. On a visit, where the city visited has its name, in the middle of the globe, from shortly before it
    /// gets there. Else, with the longitude the globe is seen from, the name of the home.
    func kept(for view: Flight.View?, longitude: Double? = nil) -> CGRect? {
        if view == nil, !isHidden, let longitude, let home = marks.first?.place, home.isHome,
           let (anchor, facing) = Sight(center: center, radius: radius, longitude: longitude, latitude: Double(look.tilt.latitude)).see(home.point) {
            let room = room(of: home, at: anchor, nil, turns[0].at)
            guard strength(of: room.box, facing) > 0 else { return nil }
            return turns[0].next.map { room.whole.union(self.room(of: home, at: anchor, nil, $0).whole) } ?? room.whole
        }
        guard !isHidden, let view, view.showsPlace, let i = visited(view) else { return nil }
        if turns[i].at != Stand() || turns[i].next != nil {
            return [turns[i].at, turns[i].next].compactMap { $0 }.map { room(of: marks[i].place, at: center, view, $0).whole }.reduce(.null) { $0.union($1) }
        }
        let place = marks[i].place, art = place.isHome ? homeArt : art, reach = art.dotRadius + 3, (width, height, _) = box(of: place, view)
        return CGRect(x: center.x - width / 2, y: place.isSouth ? center.y - reach - height : center.y - 8, width: width, height: reach + height + 8)
    }

    /// The symbol of an event is never hidden, so the name of the home, or of the city visited, goes to a side without one, and without a track
    /// where there is such a side. It goes back when its usual side is free. True when names of events have to make room for it anew.
    func giveWay(to events: [EventsLayer.Shown], view: Flight.View?, longitude: Double, at time: Double? = nil) -> Bool {
        guard !isHidden, view?.isMoving != true else { return false }
        let first = view == nil ? marks.first?.place.isHome == true ? 0 : nil : visited(view), held = events.filter { $0.markOpacity > 0 }
        let sight = Sight(center: center, radius: radius, longitude: longitude, latitude: view?.latitude(from: look.tilt) ?? Double(look.tilt.latitude), zoom: view?.zoom ?? 1)
        var isNew = false
        for i in marks.indices where i == first || turns[i].at != Stand() || turns[i].next != nil {
            let place = marks[i].place, now = turns[i].next ?? turns[i].at
            guard let (anchor, facing) = sight.see(place.point) else { turns[i] = (Stand(), nil, 1); continue }
            let symbols = i == first ? held.compactMap(\.marks.first) : [], tracks = i == first ? held.flatMap { $0.marks.dropFirst() } : []
            func box(_ stand: Stand) -> CGRect { room(of: place, at: anchor, view, stand).box }
            func gap(_ stand: Stand, _ all: [CGRect]) -> CGFloat { all.map(box(stand).gap).min() ?? .infinity }
            /// As near the middle of the globe as its usual place, and with that much room.
            func has(_ stand: Stand, _ room: CGFloat, _ all: [CGRect]) -> Bool { gap(stand, all) >= room && strength(of: box(stand), facing) >= min(strength(of: box(Stand()), facing), 1) }
            let every = symbols + tracks, all = [0, 8, 16].flatMap { off in (0...3).map { Stand(side: $0, off: off) } }
            let to = has(Stand(), now == Stand() ? 1 : 8, every) ? Stand() : has(now, 1, every) ? now
                : all.first { has($0, 5, every) } ?? (has(now, 1, symbols) ? now : all.first { has($0, 3, symbols) } ?? now)
            guard to != now else { continue }
            isNew = true
            turns[i] = time == nil || last == nil || fades[i].value == 0 ? (to, nil, 1) : to == turns[i].at ? (to, nil, turns[i].value) : (turns[i].at, to, turns[i].value)
        }
        return isNew
    }

    /// Every strength follows from where the globe is, so names fade as they meet and never blink. Home comes first, then events, then cities, and what is clear is for satellites.
    /// Only a crowded list needs the time. Without one, as in a still, its names are there at once.
    /// During a visit names take turns as in a crowded list, and the city visited comes first.
    func update(longitude: Double, view: Flight.View? = nil, events: [EventsLayer.Shown] = [], clear: [CGRect] = [], at time: Double? = nil) {
        guard !isHidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let sight = Sight(center: center, radius: radius, longitude: longitude, latitude: view?.latitude(from: look.tilt) ?? Double(look.tilt.latitude), zoom: view?.zoom ?? 1)
        // An event's name, its mark and its track each need their own room, and more than a city does, or its name and a city's read as one.
        var held = events.flatMap { event in (event.opacity > 0 ? [(box: event.box, strength: event.opacity)] : []) + event.marks.map { (box: $0, strength: event.markOpacity) } }
            .map { (box: $0.box.insetBy(dx: -Self.apart, dy: -Self.apart), strength: $0.strength) }
        shown.removeAll(keepingCapacity: true)
        let passed = time.flatMap { now in last.map { now - $0 } } ?? .infinity, step = passed < 0 || passed > 1 ? 1 : passed / Self.fadeTime
        last = time
        settling = view != nil ? 1 : max(settling - passed, 0)
        let takesTurns = isCrowded || view != nil, first = visited(view)
        if takesTurns { held += clear.map { ($0, 1) } }
        for n in marks.indices {
            let i = first.map { n == 0 ? $0 : n <= $0 ? n - 1 : n } ?? n, (place, dot, text) = marks[i]
            guard let (anchor, facing) = sight.see(place.point) else {
                (dot.isHidden, text.isHidden, fades[i]) = (true, true, (0, false, .null))
                if place.isHome { noteLayer.isHidden = true }
                continue
            }
            let art = place.isHome ? homeArt : art, named = art.width(place.name)
            if let to = turns[i].next {
                turns[i].value -= step
                if turns[i].value <= 0 { turns[i] = (to, nil, step < 1 ? 0 : 1) }
            }
            let stand = turns[i].at, (box, whole, hasNote) = room(of: place, at: anchor, view, stand), note = hasNote ? note : nil
            // Names of events make room for it first.
            if turns[i].next == nil, turns[i].value < 1, !events.contains(where: { $0.opacity > 0 && $0.box.intersects(whole) }) { turns[i].value = min(turns[i].value + step, 1) }
            if place.isHome, note == nil { noteLayer.isHidden = true }
            let along = (anchor.x - center.x) / radius
            var strength = strength(of: box, facing)
            // Events have made room for the home, which is the first of the marks. On a visit they make room for the city visited instead, which is then the first.
            let before = place.isHome && view == nil || i == first && n == 0 ? [] : held
            let most = strength
            if takesTurns {
                // A name needs more room to come than to stay, so it does not come and go at the edge of another.
                let room: CGFloat = fades[i].isOn ? 6 : 12
                fades[i].isOn = strength > 0 && (view?.isMoving != true || i == first && view!.showsPlace) && !before.contains { $0.strength > 0 && whole.insetBy(dx: -room, dy: -room).intersects($0.box) }
                fades[i].box = whole
                // It waits for a name that is leaving the same spot.
                let waits = step < 1 && fades[i].value < 1 && fades.indices.contains { $0 != i && fades[$0].value > 0 && fades[$0].box.intersects(whole) }
                fades[i].value = !fades[i].isOn ? max(fades[i].value - step, 0) : waits ? fades[i].value : min(fades[i].value + step, 1)
                if fades[i].isOn { held.append((whole, 1)) }
                strength = min(strength, fades[i].value)
            } else { for other in before where strength > 0 {
                let gap = whole.gap(to: other.box)
                strength = min(strength, max((gap - 4) / 5, 1 - other.strength * 10))
            } }
            if !takesTurns {
                // Never more than it has near the edge of the globe.
                if settling > 0 { strength = min(max(strength, fades[i].value - step), fades[i].value + step, most) }
                fades[i] = (max(strength, 0), strength > 0, whole)
                clearances[i].step(whole, from: clear, by: step)
                strength = min(strength, clearances[i].value)
            }
            let hidden = strength <= 0
            if dot.isHidden != hidden { (dot.isHidden, text.isHidden) = (hidden, hidden) }
            if note != nil, noteLayer.isHidden != hidden { noteLayer.isHidden = hidden }
            guard !hidden else { continue }
            // Drawn when it first shows, because most of a long list is on the far side or gives way.
            if text.contents == nil, let picture = art.name(place.name) {
                text.contents = picture
                text.bounds = CGRect(x: 0, y: 0, width: CGFloat(picture.width) / pixelsPerPoint, height: CGFloat(picture.height) / pixelsPerPoint)
            }
            if !takesTurns { held.append((whole, strength)) }
            let said = strength * turns[i].value
            shown.append(.init(name: place.name, anchor: anchor, box: box, opacity: said))
            (dot.opacity, text.opacity) = (Float(strength), Float(said))
            dot.position = anchor
            guard let note else { text.position = CGPoint(x: box.midX, y: box.midY); continue }
            // Each line slides across its dot as one alone would, or begins or ends beside it.
            func middle(_ line: CGFloat) -> CGFloat { stand.side == 2 ? box.minX + line / 2 : stand.side == 3 ? box.maxX - line / 2 : anchor.x - line * (along + 1) / 2 + line / 2 }
            text.position = CGPoint(x: middle(named), y: box.maxY - art.height / 2)
            if noteText != note.text || noteLayer.contents == nil, let picture = noteArt.name(note.text) {
                noteText = note.text
                noteLayer.contents = picture
                noteLayer.bounds = CGRect(x: 0, y: 0, width: CGFloat(picture.width) / pixelsPerPoint, height: CGFloat(picture.height) / pixelsPerPoint)
            }
            noteLayer.opacity = Float(said * note.strength)
            noteLayer.position = CGPoint(x: middle(noteArt.width(note.text)), y: box.minY + noteArt.height / 2)
        }
    }
}

/// Pictures of words for the globe. Each is drawn once, and then only moved.
final class NameArt {
    static let halo: CGFloat = 2
    let theme: Theme, pixelsPerPoint: CGFloat, font: NSFont, height: CGFloat, ink: CGColor, dotRadius: CGFloat, spacing: CGFloat
    /// The strokes of the rim, the widest first. Words in a color have a softer one, which weighs less around small letters.
    let rims: [(width: CGFloat, alpha: CGFloat)]
    private var widths: [String: CGFloat] = [:]

    init(theme: Theme, pixelsPerPoint: CGFloat, font: NSFont, ink: CGColor? = nil, dotRadius: CGFloat = 2.5, spacing: CGFloat = 0, isSoft: Bool = false) {
        rims = isSoft ? [(Self.halo, 0.3), (1.5, 0.35), (1, 0.65)] : [(Self.halo, 0.8)]
        (self.theme, self.pixelsPerPoint, self.font, self.ink, self.dotRadius, self.spacing) = (theme, pixelsPerPoint, font, ink ?? theme.ink(1), dotRadius, spacing)
        height = ceil(font.ascender - font.descender)
    }

    private func line(_ name: String) -> CTLine {
        var look: [NSAttributedString.Key: Any] = [.font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]
        if spacing != 0 { look[.kern] = spacing }
        return CTLineCreateWithAttributedString(NSAttributedString(string: name, attributes: look))
    }

    func width(_ name: String) -> CGFloat {
        if let known = widths[name] { return known }
        let width = ceil(CTLineGetTypographicBounds(line(name), nil, nil, nil))
        widths[name] = width
        return width
    }

    func picture(_ size: CGSize, _ body: (CGContext) -> Void) -> CGImage? {
        let context = CGContext(data: nil, width: Int(ceil(size.width * pixelsPerPoint)), height: Int(ceil(size.height * pixelsPerPoint)), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.scaleBy(x: pixelsPerPoint, y: pixelsPerPoint)
        context.map(body)
        return context?.makeImage()
    }

    /// A rim in the color of the page keeps the ink readable over any field, without a box that hides it.
    func name(_ name: String) -> CGImage? {
        let line = line(name), halo = Self.halo
        return picture(CGSize(width: width(name) + 2 * halo, height: height + 2 * halo)) { c in
            let start = CGPoint(x: halo, y: halo - font.descender)
            c.setLineJoin(.round)
            c.setTextDrawingMode(.stroke)
            for rim in rims {
                c.setLineWidth(2 * rim.width)
                c.setStrokeColor(theme.pageColor.copy(alpha: rim.alpha)!)
                c.textPosition = start
                CTLineDraw(line, c)
            }
            c.setFillColor(ink)
            c.setTextDrawingMode(.fill)
            c.textPosition = start
            CTLineDraw(line, c)
        }
    }

    func dot() -> CGImage? {
        let side = 2 * (dotRadius + Self.halo)
        return picture(CGSize(width: side, height: side)) { c in
            let box = CGRect(x: 0, y: 0, width: side, height: side)
            c.setFillColor(theme.pageColor.copy(alpha: 0.8)!)
            c.fillEllipse(in: box.insetBy(dx: 0.5, dy: 0.5))
            c.setFillColor(ink)
            c.fillEllipse(in: box.insetBy(dx: Self.halo, dy: Self.halo))
        }
    }
}
