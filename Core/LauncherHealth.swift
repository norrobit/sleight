import AppKit

/// What Sleight last found out about one launcher, kept in
/// `~/Library/Application Support/Sleight/launchers.json` (2d decision M1: "the full record goes
/// in a status file"). Keyed by the launcher's bundle ID, so it survives a profile rename.
struct LauncherRecord: Codable, Equatable, Sendable {
    enum Result: String, Codable, Sendable { case working, broken }

    var result: Result
    /// Set when broken.
    var problem: LauncherProblem?
    /// The bottle's name when the problem was found, for "the bottle “…” can't be found".
    var bottle: String?
    var date: Date
    /// The versions it was found with: a change to either means it hasn't been checked since.
    var crossOverVersion: String?
    var macOSVersion: String
}

/// The launcher's state, as step 4 of a game's Game Mode steps shows it (decision B1).
enum LauncherHealth: Equatable, Sendable {
    /// Never started from the launcher yet (or nothing recorded): "Waiting…".
    case waiting
    case working(date: Date, crossOver: String?, macOS: String)
    /// Checked once, but CrossOver or macOS changed since.
    case notChecked(crossOverNow: String?, macOSNow: String, crossOverChanged: Bool, macOSChanged: Bool)
    case broken(problem: LauncherProblem, bottle: String?, date: Date)

    /// Pure, unit-tested. A record made with other versions than today's counts as "not checked",
    /// whether it was working or broken: an update may have fixed or broken it.
    static func from(_ record: LauncherRecord?, crossOverNow: String?, macOSNow: String) -> LauncherHealth {
        guard let record else { return .waiting }
        // A launcher that couldn't even find CrossOver has no CrossOver version to compare.
        let crossOverChanged = record.crossOverVersion != nil && crossOverNow != nil && record.crossOverVersion != crossOverNow
        let macOSChanged = record.macOSVersion != macOSNow
        if crossOverChanged || macOSChanged {
            return .notChecked(crossOverNow: crossOverNow, macOSNow: macOSNow,
                               crossOverChanged: crossOverChanged, macOSChanged: macOSChanged)
        }
        switch record.result {
        case .working:
            return .working(date: record.date, crossOver: record.crossOverVersion, macOS: record.macOSVersion)
        case .broken:
            return .broken(problem: record.problem ?? .noGameMode, bottle: record.bottle, date: record.date)
        }
    }
}

/// Whether a game's Game Mode setup is finished, so the Profiles window can show it as one line
/// instead of the four steps (decision 4A-5). Finished means all four steps are green: notifications
/// allowed, launch details learned, launcher made, launcher working. Anything grey or red brings the
/// steps back, including notifications the user said no to (step 1 stays grey).
enum GameModeSetup {
    static func isFinished(notificationsAllowed: Bool, learned: Bool, launcherMade: Bool,
                           health: LauncherHealth) -> Bool {
        guard notificationsAllowed, learned, launcherMade, case .working = health else { return false }
        return true
    }
}

/// Reads and writes `launchers.json`. Small and rarely written (once per game session), so it's
/// read whole and written whole, atomically.
struct LauncherRecordStore {
    let url: URL

    init(url: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sleight/launchers.json")) {
        self.url = url
    }

    func load() -> [String: LauncherRecord] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        return (try? LauncherReport.decoder.decode([String: LauncherRecord].self, from: data)) ?? [:]
    }

    func save(_ records: [String: LauncherRecord]) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try LauncherReport.encoder.encode(records).write(to: url, options: .atomic)
        } catch {
            Log.launcher.error("Could not save launchers.json: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// The versions a check is stamped with.
enum Versions {
    /// "27.2.1".
    static var macOS: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return v.patchVersion == 0 ? "\(v.majorVersion).\(v.minorVersion)" : "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    /// CrossOver's own version ("26.3"), or nil if CrossOver isn't installed.
    @MainActor static var crossOver: String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: CrossOver.bundleID),
              let bundle = Bundle(url: url) else { return nil }
        return bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }
}
