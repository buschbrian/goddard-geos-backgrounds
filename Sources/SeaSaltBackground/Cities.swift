import AppKit
import CoreLocation

/// Cities a person adds to those on the globe.
extension Place {
    private static let key = "ownCities"

    static func own(in settings: UserDefaults) -> [Place] {
        (settings.array(forKey: key) as? [[String: Any]] ?? []).compactMap { saved in
            guard let name = saved["name"] as? String, let latitude = saved["latitude"] as? Double, let longitude = saved["longitude"] as? Double,
                  !name.isEmpty, abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
            return Place(name, latitude, longitude)
        }
    }

    static func save(_ places: [Place], in settings: UserDefaults) {
        settings.set(places.map { ["name": $0.name, "latitude": $0.latitude, "longitude": $0.longitude] as [String: Any] }, forKey: key)
    }

    /// Two numbers, such as 40.69, -111.88. Nil for anything else.
    static func coordinates(_ text: String) -> (latitude: Double, longitude: Double)? {
        guard let m = text.wholeMatch(of: /\s*([-−]?\d+(?:\.\d+)?)°?\s*[,\s]\s*([-−]?\d+(?:\.\d+)?)°?\s*/),
              let latitude = Double(m.1.replacing("−", with: "-")), let longitude = Double(m.2.replacing("−", with: "-")),
              abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
        return (latitude, longitude)
    }

    var position: String { String(format: "%.2f° %@, %.2f° %@", abs(latitude), latitude < 0 ? "S" : "N", abs(longitude), longitude < 0 ? "W" : "E") }
}

/// Asks for a city, finds it and asks again before it goes on the globe.
@MainActor
enum CityDialog {
    static func run() async -> Place? {
        guard let text = ask("Add a city", "Type a city, such as Millcreek, Utah, or a latitude and longitude, such as 40.69, -111.88. Apple's map service looks up the name.", button: "Find") else { return nil }
        var name = "", detail = "", latitude = 0.0, longitude = 0.0
        if let typed = Place.coordinates(text) {
            (latitude, longitude) = typed
        } else {
            let found = try? await CLGeocoder().geocodeAddressString(text)
            guard let city = found?.first, let location = city.location else {
                let alert = NSAlert()
                alert.messageText = "No place was found for “\(text)”"
                alert.informativeText = "Check the spelling and the internet connection, or type its latitude and longitude."
                NSApp.activate()
                alert.runModal()
                return nil
            }
            (latitude, longitude) = (location.coordinate.latitude, location.coordinate.longitude)
            name = city.locality ?? city.name ?? text
            detail = [city.locality ?? city.name, city.administrativeArea, city.country].compactMap { $0 }.joined(separator: ", ") + "\n"
        }
        let place = Place("", latitude, longitude)
        guard let chosen = ask("Add this city?", detail + place.position + "\n\nName on the globe:", button: "Add", text: name) else { return nil }
        return Place(String(chosen.prefix(40)), latitude, longitude)
    }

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
        let answer = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return answer.isEmpty ? nil : answer
    }
}
