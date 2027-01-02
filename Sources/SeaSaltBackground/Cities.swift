import AppKit
import CoreLocation

/// Cities a person adds to those on the globe.
extension Place {
    private static let key = "ownCities"

    static func own(in settings: UserDefaults) -> [Place] {
        var hasHome = false
        return (settings.array(forKey: key) as? [[String: Any]] ?? []).compactMap { saved in
            guard let name = saved["name"] as? String, let latitude = saved["latitude"] as? Double, let longitude = saved["longitude"] as? Double,
                  !name.isEmpty, abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
            let isHome = !hasHome && saved["home"] as? Bool ?? false
            hasHome = hasHome || isHome
            return Place(name, latitude, longitude, isHome: isHome)
        }
    }

    static func save(_ places: [Place], in settings: UserDefaults) {
        settings.set(places.map { ["name": $0.name, "latitude": $0.latitude, "longitude": $0.longitude, "home": $0.isHome] as [String: Any] }, forKey: key)
    }

    /// One more city, in place of another of the same name. A new home takes over from the old one, which stays as a city.
    static func adding(_ place: Place, to own: [Place]) -> [Place] {
        let isHome = place.isHome || own.contains { $0.name == place.name && $0.isHome }
        return own.filter { $0.name != place.name }.map { Place($0.name, $0.latitude, $0.longitude, isHome: $0.isHome && !isHome) } + [Place(place.name, place.latitude, place.longitude, isHome: isHome)]
    }
    /// The city there becomes the home, or stops being it.
    static func changingHome(_ i: Int, in own: [Place]) -> [Place] {
        own.enumerated().map { Place($1.name, $1.latitude, $1.longitude, isHome: $0 == i && !$1.isHome) }
    }

    /// A latitude and longitude as people write them: 40.69, -111.88 or 40.69° N, 111.88° W or 40°41′ N 111°53′ W. Nil for anything else.
    static func coordinates(_ text: String) -> (latitude: Double, longitude: Double)? {
        var words = text.uppercased()
        for (way, letter) in [("NORTH", "N"), ("SOUTH", "S"), ("EAST", "E"), ("WEST", "W")] { words = words.replacing(way, with: letter) }
        for (mark, plain) in [("−", "-"), ("–", "-"), ("—", "-"), ("º", "°"), ("’", "′"), ("'", "′"), ("”", "″"), ("\"", "″"), ("(", " "), (")", " "), ("[", " "), ("]", " ")] {
            words = words.replacing(mark, with: plain)
        }
        /// An angle at the start of what is left, with its letter before or after it.
        func angle(_ rest: inout Substring) -> (value: Double, way: Character?)? {
            guard let m = rest.prefixMatch(of: /\s*([NSEW])?\s*([+-])?(\d+(?:\.\d+)?)(?:\s*°)?(?:\s*(\d+(?:\.\d+)?)\s*′(?:\s*(\d+(?:\.\d+)?)\s*″)?)?/) else { return nil }
            rest = rest[m.range.upperBound...]
            var way = m.1?.first
            if way == nil, let after = rest.prefixMatch(of: /\s*([NSEW])/) { (way, rest) = (after.1.first, rest[after.range.upperBound...]) }
            guard let degrees = Double(m.3), let minutes = Double(m.4 ?? "0"), let seconds = Double(m.5 ?? "0"), minutes < 60, seconds < 60, way == nil || m.2 == nil else { return nil }
            let size = degrees + minutes / 60 + seconds / 3600
            return (m.2 == "-" || way == "S" || way == "W" ? -size : size, way)
        }
        var rest = words[...]
        guard let first = angle(&rest), let gap = rest.prefixMatch(of: /\s*[,;\/]\s*|\s+/) else { return nil }
        rest = rest[gap.range.upperBound...]
        guard let second = angle(&rest), rest.allSatisfy(\.isWhitespace), (first.way == nil) == (second.way == nil) else { return nil }
        let isTurned = first.way == "E" || first.way == "W"
        if let way = second.way, (way == "N" || way == "S") != isTurned { return nil }
        let (latitude, longitude) = isTurned ? (second.value, first.value) : (first.value, second.value)
        return abs(latitude) <= 90 && abs(longitude) <= 180 ? (latitude, longitude) : nil
    }

    /// Whether a text may go to the map service. Anything that could be someone's position, even one that cannot be read, stays here.
    static func isName(_ text: String) -> Bool {
        // Letters and an even count of digits are a grid reference, with any words around it. A postal code after a state has five.
        if text.contains(/(?i)(?:^|[^A-Z])[A-Z]{1,3}[^A-Z0-9]*(?:[0-9]{2}){1,5}(?:$|[^0-9])/) { return false }
        // So are a zone and square with no digits after them, such as 12TVK, and a three-word address.
        if text.contains(/(?i)(?:^|[^A-Z0-9])[0-9]{1,2}[^A-Z0-9]*[C-X][^A-Z0-9]*[A-Z]{2}(?:$|[^A-Z])/) || text.contains(/\/\/|\p{L}{2,}\.\p{L}{2,}\.\p{L}{2,}/) { return false }
        // A name has one number at most, as a postal code. Grid references and plus codes are positions too.
        if text.contains(/[°º′″]|\d[.,]\d|\+|[0-9]{6}/) || text.matches(of: /\d+/).count > 1 || text.unicodeScalars.contains(where: { !$0.isASCII && [.decimalNumber, .letterNumber, .otherNumber].contains($0.properties.generalCategory) }) { return false }
        let directions: Set = ["N", "S", "E", "W", "NORTH", "SOUTH", "EAST", "WEST", "LAT", "LATITUDE", "LON", "LONG", "LONGITUDE", "DEG", "DEGREES", "MIN", "MINUTES", "SEC", "SECONDS", "AND", "GRID", "REF", "REFERENCE", "GPS", "UTM", "MGRS", "USNG", "COORDINATES"]
        let words = text.uppercased().split { !$0.isLetter }.map(String.init)
        return text.contains(/[0-9]/) ? words.contains { $0.count > 2 && !directions.contains($0) } : !words.isEmpty
    }

    var position: String { String(format: "%.2f° %@, %.2f° %@", abs(latitude), latitude < 0 ? "S" : "N", abs(longitude), longitude < 0 ? "W" : "E") }
}

/// Asks for a city, finds it and asks again before it goes on the globe.
@MainActor
enum CityDialog {
    /// The questions hold up whatever started them, so none is asked from a task: the rest of the app's tasks would wait for the answer.
    static func run(isHome: Bool, view: Tilt, _ done: @escaping @MainActor (Place) -> Void) {
        let add: @MainActor (Place) -> Void = { done(Place($0.name, $0.latitude, $0.longitude, isHome: isHome)) }
        /// Said before it is added, because a city near the top or bottom of the globe hardly shows.
        func advice(_ place: Place) -> String {
            let better = view.showing(latitude: place.latitude)
            return better == view ? "" : isHome ? "\nThe view changes to \(better.name), so that it shows." : "\nIt hardly shows in the view \(view.name). \(better.name), under Appearance, shows it."
        }
        guard let text = ask(isHome ? "Set your home city" : "Add a city", "Type a city, such as Millcreek, Utah, or a latitude and longitude, such as 40.69, -111.88. Apple's map service looks up the name.", button: "Find"), !text.isEmpty else { return }
        if let at = Place.coordinates(text) { return confirm(Place("", at.latitude, at.longitude), "", advice, add) }
        guard Place.isName(text) else {
            return tell("“\(text)” could not be read", "Type a latitude and longitude like 40.69, -111.88 or 40.69° N, 111.88° W, or the name of a city. Nothing was sent.")
        }
        Task {
            let city = try? await CLGeocoder().geocodeAddressString(text).first
            let found = city?.location.map { Place(city?.locality ?? city?.name ?? text, $0.coordinate.latitude, $0.coordinate.longitude) }
            let words = [city?.locality ?? city?.name, city?.administrativeArea, city?.country].compactMap { $0 }.joined(separator: ", ")
            RunLoop.main.perform {
                MainActor.assumeIsolated {
                    if let found { return confirm(found, words + "\n", advice, add) }
                    tell("No place was found for “\(text)”", "Check the spelling and the internet connection, or type its latitude and longitude.")
                }
            }
        }
    }

    private static func confirm(_ place: Place, _ words: String, _ view: (Place) -> String, _ add: @MainActor (Place) -> Void) {
        guard let name = ask("Add this city?", words + place.position + view(place) + "\n\nName on the globe:", button: "Add", text: place.name) else { return }
        add(Place(name.isEmpty ? place.position : String(name.prefix(40)), place.latitude, place.longitude))
    }

    private static func tell(_ title: String, _ words: String) {
        let alert = NSAlert()
        (alert.messageText, alert.informativeText) = (title, words)
        NSApp.activate()
        alert.runModal()
    }

    /// Nil if it was canceled.
    private static func ask(_ title: String, _ words: String, button: String, text: String = "") -> String? {
        let alert = NSAlert(), field = NSTextField(string: text)
        field.frame = NSRect(x: 0, y: 0, width: 230, height: 24)
        field.setAccessibilityLabel(title)
        alert.messageText = title
        alert.informativeText = words
        alert.accessoryView = field
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
