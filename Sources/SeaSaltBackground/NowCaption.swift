import AppKit

extension Theme {
    /// What follows the real clock, and the words that say so, have a color of their own.
    var now: CGColor { self == .day ? CGColor(srgbRed: 0.36, green: 0.10, blue: 0.50, alpha: 1) : CGColor(srgbRed: 0.80, green: 1, blue: 0.55, alpha: 1) }
}

/// Under the globe: what is drawn as it is at this moment, the date and time of that, and the date the rest of the globe is from.
/// Covers the screen in text points, like the other text.
final class NowCaption: CALayer {
    private let title: TextLine, note: TextLine
    private struct Words: Equatable { let things: [String], credits: [String], minute: Int, day: String? }
    private var written: Words?

    init(pixelsPerPoint: CGFloat, look: Style = Style()) {
        title = TextLine(size: 17, weight: .semibold, alpha: 1, scale: pixelsPerPoint, theme: look.theme)
        note = TextLine(size: Layout.text, scale: pixelsPerPoint, theme: look.theme)
        super.init()
        title.foregroundColor = look.theme.now
        for line in [title, note] { addSublayer(line) }
        isHidden = true
    }
    override init(layer: Any) {
        let other = layer as! NowCaption
        (title, note) = (TextLine(layer: other.title), TextLine(layer: other.note))
        super.init(layer: layer)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func place(_ layout: Layout) {
        guard let r = layout.now else { return }
        title.put(x: r.midX, baseline: r.minY + 21, edge: .center)
        note.put(x: r.midX, baseline: r.minY + 2, edge: .center)
    }

    /// Where its words are. Empty while there are none.
    var words: [CGRect] { isHidden ? [] : [title.frame, note.frame] }

    /// Whether anything that is turned on is shown as it is now, and so needs the room under the globe.
    static func isWanted(_ settings: UserDefaults) -> Bool { settings.bool(forKey: "showSatellites") }

    /// "Satellites and daylight now". Each thing is named as it would be alone.
    static func title(_ things: [String], at now: Date) -> String {
        let names = things.enumerated().map { $0.offset == 0 ? $0.element : $0.element.lowercased() }
        let list = names.count < 3 ? names.joined(separator: " and ") : names.dropLast().joined(separator: ", ") + " and " + names.last!
        return "\(list) now, \(timeFormat.string(from: now))"
    }
    private static let timeFormat = ModelStep.format("d MMM yyyy, HH:mm 'UTC'")

    /// Things are what is shown as it is now, and nothing is said without any. The day is that of the globe's field.
    func update(_ things: [String], credits: [String] = [], at now: Date, day: String?) {
        if isHidden != things.isEmpty { isHidden = things.isEmpty }
        let words = Words(things: things, credits: credits, minute: Int((now.timeIntervalSince1970 / 60).rounded(.down)), day: day)
        guard !isHidden, words != written else { return }
        written = words
        title.say(Self.title(things, at: now))
        note.say(((day.map { ["The globe shows \($0)"] } ?? []) + credits).joined(separator: ". "))
    }
}

extension Engine.Moment {
    /// The day of the field that the date beside the globe names.
    var globeDay: String? { label.map { $0.components(separatedBy: "  ")[0] } }
}
