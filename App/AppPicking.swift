import AppKit
import UniformTypeIdentifiers

/// Helpers for the Profiles window's + popover (decisions X1, MM) and its icons.

/// The apps running now that a profile can be made for: regular apps (those with a Dock icon or
/// a window, which is what CrossOver's Windows programs are), sorted by name, without Sleight.
/// Steam's own helpers (`steamwebhelper.exe` and others) show up too; a hand-made list to filter
/// them would go stale (decided 2026-12-15).
@MainActor
enum RunningAppChoices {
    struct Item {
        var choice: AppChoice
        var icon: NSImage?
    }

    static func current() -> [Item] {
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .compactMap { app -> Item? in
                let exe = app.executableURL?.lastPathComponent
                guard let name = app.localizedName ?? exe else { return nil }
                let choice = AppChoice(name: name, bundleID: app.bundleIdentifier, executableName: exe)
                // One item per app, though an app may run more than once (several Wine processes).
                guard seen.insert((choice.bundleID ?? choice.executableName ?? name).lowercased()).inserted else { return nil }
                return Item(choice: choice, icon: app.icon)
            }
            .sorted { $0.choice.name.localizedCaseInsensitiveCompare($1.choice.name) == .orderedAscending }
    }
}

enum AppChoices {
    /// An app bundle picked with "Choose…".
    static func forBundle(at url: URL) -> AppChoice? {
        guard let bundle = Bundle(url: url) else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "", options: [.anchored, .backwards])
        return AppChoice(name: name, bundleID: bundle.bundleIdentifier,
                         executableName: bundle.executableURL?.lastPathComponent)
    }
}

/// Icons for the sidebar. Not saved anywhere: looked up each time the list draws, which is cheap
/// (macOS caches app icons).
@MainActor
enum AppIcons {
    static func icon(for profile: Profile) -> NSImage {
        if let bundleID = profile.match.bundleID,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        // A Windows game has no app of its own to take an icon from; while it runs, its process
        // has one. Otherwise the plain app icon. (2e gives each launcher the game's icon, O1.)
        if let exe = profile.match.executableName,
           let running = NSWorkspace.shared.runningApplications.first(where: {
               $0.executableURL?.lastPathComponent.caseInsensitiveCompare(exe) == .orderedSame
           }), let icon = running.icon {
            return icon
        }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }

    /// The installed app's own name for a bundle ID ("TextEdit"), or nil if it isn't installed.
    static func installedAppName(bundleID: String?) -> String? {
        guard let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "", options: [.anchored, .backwards])
    }

    /// The app's own name for the editor's App row, e.g. "Safari" for `com.apple.Safari`.
    static func appName(for profile: Profile) -> String {
        if let bundleID = profile.match.bundleID {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                return FileManager.default.displayName(atPath: url.path)
                    .replacingOccurrences(of: ".app", with: "", options: [.anchored, .backwards])
            }
            return bundleID
        }
        let exe = profile.match.executableName ?? ""
        return profile.isCrossOverGame ? "\(exe) (CrossOver)" : exe
    }
}
