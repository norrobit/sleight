import Foundation

/// Names and places for a game's Game Mode launcher. Pure, unit-tested.
enum LauncherIdentity {
    /// Every launcher's bundle ID starts with this, so Sleight can tell its launchers from any
    /// other app (and never touches a bundle without it).
    static let bundleIDPrefix = "com.eyeofgrimm.sleight.launcher."

    /// Built from the exe name the profile matches (2d architecture point 2), not the profile's
    /// name: renaming a profile mustn't make macOS see a new game. `cs2.exe` → `…launcher.cs2-exe`.
    static func bundleID(forExe exe: String) -> String {
        let slug = exe.lowercased().unicodeScalars.map { scalar -> String in
            CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789").contains(scalar) ? String(scalar) : "-"
        }.joined()
        return bundleIDPrefix + slug
    }

    static func isLauncher(bundleID: String?) -> Bool {
        bundleID?.lowercased().hasPrefix(bundleIDPrefix) ?? false
    }

    /// "Counter-Strike 2 (Game Mode)" (decision L1).
    static func displayName(profileName: String) -> String {
        "\(profileName) (Game Mode)"
    }

    /// The bundle's file name. A profile name may hold characters a file name can't ("/", ":").
    static func fileName(profileName: String) -> String {
        let safe = displayName(profileName: profileName)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        return "\(safe).app"
    }

    /// `~/Applications/Sleight/`, beside CrossOver's own folder (decision L1).
    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Sleight", isDirectory: true)
    }

    static func url(profileName: String, in folder: URL = folder) -> URL {
        folder.appendingPathComponent(fileName(profileName: profileName), isDirectory: true)
    }

    /// The executable's name inside the bundle.
    static let executableName = "SleightLauncher"
}
