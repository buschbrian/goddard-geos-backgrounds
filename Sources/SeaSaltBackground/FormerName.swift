import AppKit

/// What the app was called before. A copy from then is another app to macOS, with settings of its own.
enum FormerName {
    static let identifier = "io.github.buschbrian.goddard-geos-backgrounds"
    static let now = "io.github.buschbrian.geos-visualization-background"
    static let appName = "Goddard GEOS Backgrounds"
    private static let mark = "tookOverFormerSettings"

    /// Copies the settings of the former name, once, if there are none of the app's under the new one. They stay where they were too.
    static func takeOverSettings(in settings: UserDefaults, named name: String = now, from former: String = identifier) {
        let own = settings.persistentDomain(forName: name) ?? [:]
        // macOS keeps some of its own there, such as where a window was.
        guard !own.keys.contains(where: { !$0.hasPrefix("NS") && !$0.hasPrefix("Apple") }),
              var all = settings.persistentDomain(forName: former), !all.isEmpty else { return }
        all.merge(own) { $1 }
        // Without it, settings that were all put back since would be copied again.
        all[mark] = true
        // In one step, so that it is never half done.
        settings.setPersistentDomain(all, forName: name)
    }

    /// Running copies from then. Only the app itself looks for them, so a test never finds one.
    static func copies() -> [NSRunningApplication] {
        guard Bundle.main.bundleIdentifier == now else { return [] }
        return NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter { !$0.isTerminated }
    }

    /// What to tell a person when a copy from then stays open, as an app opened from Finder that only ends looks broken. Nothing for a job such as --snapshot, or outside the app.
    static func stillOpen(in bundle: String? = Bundle.main.bundleIdentifier, arguments: [String] = Array(CommandLine.arguments.dropFirst())) -> (title: String, text: String)? {
        guard bundle == now, arguments.first?.hasPrefix("--") != true else { return nil }
        return ("\(appName) is still open", "It is the same app under its former name, and the two cannot run together. Quit \(appName) from its menu, then open GEOS Visualization Background again.")
    }
}
