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
    static let textSize: CGFloat = 13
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
    private static let fadeTime = 0.35
    /// Seconds after a visit in which names still take their time.
    private var settling = 0.0

    /// A person's own cities come first, so a name too close to one gives way.
    init(pixelsPerPoint: CGFloat, look: Style = Style(), own: [Place] = [], cities: CityDensity = .standard) {
        (self.look, self.pixelsPerPoint) = (look, pixelsPerPoint)
        let art = NameArt(theme: look.theme, pixelsPerPoint: pixelsPerPoint, font: .systemFont(ofSize: Self.textSize, weight: .medium))
        self.art = art
        homeArt = NameArt(theme: look.theme, pixelsPerPoint: pixelsPerPoint, font: .systemFont(ofSize: Self.textSize + 2, weight: .semibold), ink: look.theme.home, dotRadius: 4)
        noteArt = NameArt(theme: look.theme, pixelsPerPoint: pixelsPerPoint, font: .monospacedDigitSystemFont(ofSize: Self.textSize, weight: .medium), ink: look.theme.home)
        let own = own.filter(\.isHome) + own.filter { !$0.isHome }
        marks = (own + cities.places.filter { place in !own.contains { $0.name == place.name } }).map { ($0, CALayer(), CALayer()) }
        (isCrowded, fades, clearances) = (cities.isCrowded, Array(repeating: (0, false, .null), count: marks.count), Array(repeating: Clearance(), count: marks.count))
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
        (art, homeArt, noteArt, look, marks, pixelsPerPoint, isCrowded, fades, clearances) = (other.art, other.homeArt, other.noteArt, other.look, [], other.pixelsPerPoint, other.isCrowded, [], [])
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

    private func visited(_ view: Flight.View?) -> Int? { view.flatMap { view in view.isLeaving ? nil : marks.firstIndex { $0.place.isSame(view.place) } } }

    /// Where the city visited has its name, in the middle of the globe, from shortly before it gets there.
    func kept(for view: Flight.View?) -> CGRect? {
        guard !isHidden, let view, view.showsPlace, let i = visited(view) else { return nil }
        let place = marks[i].place, art = place.isHome ? homeArt : art, reach = art.dotRadius + 3, (width, height, _) = box(of: place, view)
        return CGRect(x: center.x - width / 2, y: place.isSouth ? center.y - reach - height : center.y - 8, width: width, height: reach + height + 8)
    }

    /// Every strength follows from where the globe is, so names fade as they meet and never blink. Events come first, and what is clear is for satellites.
    /// Only a crowded list needs the time. Without one, as in a still, its names are there at once.
    /// During a visit names take turns as in a crowded list, and the city visited comes first.
    func update(longitude: Double, view: Flight.View? = nil, events: [EventsLayer.Shown] = [], clear: [CGRect] = [], at time: Double? = nil) {
        guard !isHidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let sight = Sight(center: center, radius: radius, longitude: longitude, latitude: view?.latitude(from: look.tilt) ?? Double(look.tilt.latitude), zoom: view?.zoom ?? 1)
        var held = events.map { (box: $0.box.union(CGRect(x: $0.anchor.x - 8, y: $0.anchor.y - 8, width: 16, height: 16)), strength: $0.opacity) }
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
            let art = place.isHome ? homeArt : art, named = art.width(place.name), reach = art.dotRadius + 3
            let (width, height, hasNote) = box(of: place, view), note = hasNote ? note : nil
            if place.isHome, note == nil { noteLayer.isHidden = true }
            // The name slides from the right of its dot to the left as the globe turns, so it needs no jump to stay inside.
            let along = (anchor.x - center.x) / radius
            let box = CGRect(x: anchor.x - width * (along + 1) / 2, y: place.isSouth ? anchor.y - reach - height : anchor.y + reach, width: width, height: height)
            let x = max(abs(box.minX - center.x), abs(box.maxX - center.x)), y = max(abs(box.minY - center.y), abs(box.maxY - center.y))
            let whole = box.union(CGRect(x: anchor.x - 4, y: anchor.y - 4, width: 8, height: 8))
            var strength = min((radius - 10 - hypot(x, y)) / 10, (facing - 0.2) / 0.06, 1)
            let most = strength
            if takesTurns {
                // A name needs more room to come than to stay, so it does not come and go at the edge of another.
                let room: CGFloat = fades[i].isOn ? 6 : 12
                fades[i].isOn = strength > 0 && (view?.isMoving != true || i == first && view!.showsPlace) && !held.contains { $0.strength > 0 && whole.insetBy(dx: -room, dy: -room).intersects($0.box) }
                fades[i].box = whole
                // It waits for a name that is leaving the same spot.
                let waits = step < 1 && fades[i].value < 1 && fades.indices.contains { $0 != i && fades[$0].value > 0 && fades[$0].box.intersects(whole) }
                fades[i].value = !fades[i].isOn ? max(fades[i].value - step, 0) : waits ? fades[i].value : min(fades[i].value + step, 1)
                if fades[i].isOn { held.append((whole, 1)) }
                strength = min(strength, fades[i].value)
            } else { for other in held where strength > 0 {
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
            shown.append(.init(name: place.name, anchor: anchor, box: box, opacity: strength))
            (dot.opacity, text.opacity) = (Float(strength), Float(strength))
            dot.position = anchor
            guard let note else { text.position = CGPoint(x: box.midX, y: box.midY); continue }
            // Each line slides across its dot as one alone would.
            func middle(_ line: CGFloat) -> CGFloat { anchor.x - line * (along + 1) / 2 + line / 2 }
            text.position = CGPoint(x: middle(named), y: box.maxY - art.height / 2)
            if noteText != note.text || noteLayer.contents == nil, let picture = noteArt.name(note.text) {
                noteText = note.text
                noteLayer.contents = picture
                noteLayer.bounds = CGRect(x: 0, y: 0, width: CGFloat(picture.width) / pixelsPerPoint, height: CGFloat(picture.height) / pixelsPerPoint)
            }
            noteLayer.opacity = Float(strength * note.strength)
            noteLayer.position = CGPoint(x: middle(noteArt.width(note.text)), y: box.minY + noteArt.height / 2)
        }
    }
}

/// Pictures of words for the globe. Each is drawn once, and then only moved.
final class NameArt {
    static let halo: CGFloat = 2
    let theme: Theme, pixelsPerPoint: CGFloat, font: NSFont, height: CGFloat, ink: CGColor, dotRadius: CGFloat
    private var widths: [String: CGFloat] = [:]

    init(theme: Theme, pixelsPerPoint: CGFloat, font: NSFont, ink: CGColor? = nil, dotRadius: CGFloat = 2.5) {
        (self.theme, self.pixelsPerPoint, self.font, self.ink, self.dotRadius) = (theme, pixelsPerPoint, font, ink ?? theme.ink(1), dotRadius)
        height = ceil(font.ascender - font.descender)
    }

    private func line(_ name: String) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: name, attributes: [
            .font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]))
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
            c.setLineWidth(2 * halo)
            c.setStrokeColor(theme.pageColor.copy(alpha: 0.8)!)
            c.setTextDrawingMode(.stroke)
            c.textPosition = start
            CTLineDraw(line, c)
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
