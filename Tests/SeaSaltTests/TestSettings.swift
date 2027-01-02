import AppKit
@testable import SeaSaltBackground

/// A name for settings of a test's own. It is a path in the temporary folder, so the file is written there and nothing is left in ~/Library/Preferences.
func settingsName() -> String {
    FileManager.default.temporaryDirectory.appendingPathComponent("sea-salt-test-" + UUID().uuidString).path
}

/// Most tests are of everything the app has, so they have the sources and layers that are switched off for now. UnconfirmedTests and UncheckedTests have those of the app without them.
extension UserDefaults {
    func offerEverything() { for key in ["unconfirmedSources", "uncheckedLayers"] { set(true, forKey: key) } }
}
extension Choice {
    init(_ show: Show, in subject: Subject? = nil, last: [Subject: Show] = [:], unconfirmed: Unconfirmed = .on, unchecked: Unchecked = .on) {
        self.init(show, in: subject, last: last, offer: Offer(unconfirmed: unconfirmed, unchecked: unchecked))
    }
}
extension About {
    static var text: NSAttributedString { text(.on) }
    static func text(_ unconfirmed: Unconfirmed, unchecked: Unchecked = .on) -> NSAttributedString { text(Offer(unconfirmed: unconfirmed, unchecked: unchecked)) }
    static func makeWindow() -> NSWindow { makeWindow(Offer(unconfirmed: .on, unchecked: .on)) }
}
