import AppKit
@testable import SeaSaltBackground

/// A name for settings of a test's own. It is a path in the temporary folder, so the file is written there and nothing is left in ~/Library/Preferences.
func settingsName() -> String {
    FileManager.default.temporaryDirectory.appendingPathComponent("sea-salt-test-" + UUID().uuidString).path
}

/// Most tests are of everything the app has, so they have the sources that are switched off for now. UnconfirmedTests has those of the app without them.
extension UserDefaults {
    func offerEverything() { set(true, forKey: "unconfirmedSources") }
}
extension Choice {
    init(_ show: Show, in subject: Subject? = nil, last: [Subject: Show] = [:]) { self.init(show, in: subject, last: last, unconfirmed: .on) }
}
extension About {
    static var text: NSAttributedString { text(.on) }
    static func makeWindow() -> NSWindow { makeWindow(.on) }
}
