import Foundation

/// A name for settings of a test's own. It is a path in the temporary folder, so the file is written there and nothing is left in ~/Library/Preferences.
func settingsName() -> String {
    FileManager.default.temporaryDirectory.appendingPathComponent("sea-salt-test-" + UUID().uuidString).path
}
