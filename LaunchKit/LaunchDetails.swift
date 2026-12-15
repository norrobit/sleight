import Foundation

// LaunchKit: the few things both Sleight and a game's launcher need to agree on. Compiled into
// the app, the tests and the launcher (Launcher/), so the two sides can't drift apart.

/// How to start one game in CrossOver (decision N2): learned from the game's first normal run,
/// saved in the profile's `launcher` block in config.json (readable, fixable by hand), and
/// written into the launcher's Info.plist so the launcher works without Sleight or config.json.
///
///     "launcher": { "bottle": "Steam CS",
///                   "exe": "C:\\Program Files (x86)\\Steam\\steamapps\\common\\…\\cs2.exe",
///                   "arguments": ["-steam", "-nojoy", "-novid", "-high"],
///                   "workingFolder": "C:\\Program Files (x86)\\Steam\\steamapps\\common\\Counter-Strike Global Offensive",
///                   "steamAppID": "730" }
struct LaunchDetails: Codable, Equatable, Sendable {
    /// The CrossOver bottle's name, as `wine --bottle` takes it.
    var bottle: String
    /// The game's Windows path, as the game itself reports it (`argv[0]`).
    var exe: String
    /// What the game was started with, e.g. Steam's launch options.
    var arguments: [String] = []
    /// The folder the game was started in (Windows path). Steam starts CS2 in the game's root.
    var workingFolder: String?
    /// Set for a Steam game, so it attaches to the running Steam instead of asking Steam to
    /// start it again (which would start it without the launcher). Nil for other games.
    var steamAppID: String?

    /// A Steam game waits for Steam to be ready before it starts (decision VV).
    var isSteamGame: Bool {
        steamAppID != nil || exe.lowercased().contains(#"\steamapps\"#)
    }

    /// The Steam folder (Windows path) this game's library belongs to: the part before
    /// `\steamapps\`. For a game in a second library this is that library, not Steam itself;
    /// the launcher then falls back to Steam's usual folder.
    var steamFolder: String? {
        guard let range = exe.range(of: #"\steamapps\"#, options: .caseInsensitive) else { return nil }
        return String(exe[..<range.lowerBound])
    }
}

/// Why a launcher couldn't do its job. The raw values are saved (status file, launcher reports),
/// so they never change.
enum LauncherProblem: String, Codable, Sendable, CaseIterable {
    case crossOverMissing
    case bottleMissing
    case gameMissing
    /// CrossOver didn't give the bottle's settings the way the launcher expects.
    case crossOverChanged
    /// No CrossOver shortcut for Steam in the game's bottle, so Steam can't be opened (TT1).
    case steamShortcutMissing
    case steamNotReady
    /// Everything was found, but starting the game itself failed.
    case gameDidNotStart
    /// The game ran from the launcher, fullscreen and in front, and macOS didn't turn on Game Mode.
    case noGameMode
}

/// What a launcher leaves for Sleight when it can't start its game (2d architecture point 3):
/// one small file per launcher, plus a distributed notification so a running Sleight reacts at
/// once. The file covers a Sleight that starts later (the launcher starts Sleight if needed).
struct LauncherReport: Codable, Equatable, Sendable {
    var launcherBundleID: String
    var time: Date
    var problem: LauncherProblem
    /// The bottle's name, for "the bottle “…” can't be found".
    var bottle: String

    /// Posted (with no payload: distributed notifications don't carry data reliably to every
    /// app) after a report file is written. Sleight then reads the folder.
    static let notificationName = Notification.Name("com.eyeofgrimm.sleight.launcherReport")

    /// `~/Library/Application Support/Sleight/Launcher Reports/`
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sleight/Launcher Reports", isDirectory: true)
    }

    static func fileURL(for launcherBundleID: String) -> URL {
        folder.appendingPathComponent("\(launcherBundleID).json")
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

/// The keys Sleight writes into a launcher's Info.plist, besides Apple's own.
enum LauncherInfoKeys {
    /// The game's LaunchDetails, as a dictionary.
    static let launch = "SleightLaunch"
    /// Sleight's bundle ID, so the launcher can start Sleight if it isn't running.
    static let sleightBundleID = "SleightBundleID"
    /// Which build of the launcher executable the bundle holds, so a newer Sleight rewrites it.
    static let helperFingerprint = "SleightLauncherBuild"
}

/// CrossOver's own bundle ID: how both sides find CrossOver wherever it's installed.
enum CrossOver {
    static let bundleID = "com.codeweavers.CrossOver"

    /// `wine` inside CrossOver's app bundle.
    static func wine(inApp app: URL) -> URL {
        app.appendingPathComponent("Contents/SharedSupport/CrossOver/bin/wine")
    }

    /// Where CrossOver keeps bottles unless the user moved them.
    static var defaultBottlesFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CrossOver/Bottles", isDirectory: true)
    }

    /// The lines of `wine --bottle X --ux-app /usr/bin/env` as a dictionary. CrossOver writes
    /// Windows line ends in places, so lines are split on any newline, never on "\n" alone.
    static func parseEnvironment(_ output: String) -> [String: String] {
        var env: [String: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            guard let eq = line.firstIndex(of: "=") else { continue }
            env[String(line[..<eq])] = String(line[line.index(after: eq)...])
        }
        return env
    }

    /// Checked on Grimm's Mac (CrossOver 26.3, docs/decisions.md 2026-12-15): asking for a bottle
    /// that doesn't exist exits with 1 and prints "bottle '…' not found", creating nothing.
    static func saysBottleNotFound(_ output: String) -> Bool {
        output.contains("not found in")
    }
}
