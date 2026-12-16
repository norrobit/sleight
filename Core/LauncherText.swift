import Foundation

/// Every user-facing sentence about launchers, in one place (decisions N1, B1, A2; wording in
/// docs/decisions.md 2026-12-15). Pure, unit-tested.
enum LauncherText {
    // MARK: - Reasons

    /// The reason as a clause, for step 4: "Broken: ‹reason› (15 Dec 2026)."
    static func reason(_ problem: LauncherProblem, bottle: String?) -> String {
        let bottleName = "“\(bottle ?? "")”"
        return switch problem {
        case .crossOverMissing: "CrossOver can't be found"
        case .bottleMissing: "the bottle \(bottleName) can't be found"
        case .gameMissing: "the game can't be found"
        case .crossOverChanged: "CrossOver changed in a way the launcher doesn't understand yet"
        case .steamShortcutMissing: "CrossOver's Steam shortcut for the bottle \(bottleName) can't be found"
        case .steamNotReady: "Steam didn't finish starting within 2 minutes"
        case .gameDidNotStart: "the game didn't start inside the launcher"
        case .noGameMode: "macOS didn't turn on Game Mode"
        }
    }

    /// The same reason after "Its Game Mode launcher …", for the not-started notice.
    static func launcherReason(_ problem: LauncherProblem, bottle: String?) -> String {
        let bottleName = "“\(bottle ?? "")”"
        return switch problem {
        case .crossOverMissing: "can't find CrossOver"
        case .bottleMissing: "can't find the bottle \(bottleName)"
        case .gameMissing: "can't find the game"
        case .crossOverChanged: "doesn't understand this version of CrossOver yet"
        case .steamShortcutMissing: "can't find CrossOver's Steam shortcut for the bottle \(bottleName)"
        case .steamNotReady: "didn't see Steam finish starting within 2 minutes"
        case .gameDidNotStart: "couldn't start the game"
        case .noGameMode: "didn't get Game Mode from macOS"
        }
    }

    /// What to try when the launcher itself may be behind (decision W1). Starting once from Steam
    /// re-learns the launch details, which fixes stale ones; past that, only a newer Sleight
    /// helps: it rewrites its launchers on start (helper fingerprint), and nothing in the
    /// window can update a launcher, so the sentence names Sleight, not the launcher.
    static let tryAgain = "Start it once from Steam, then try the launcher again. If it still fails, Sleight may need an update."

    /// Whether `tryAgain` fits: only where the launcher itself may be behind (CrossOver or macOS
    /// changed under it), not where something it needs is missing.
    static func mayNeedUpdate(_ problem: LauncherProblem) -> Bool {
        [.crossOverChanged, .gameDidNotStart, .noGameMode].contains(problem)
    }

    // MARK: - Notices (N1)

    struct Notice: Equatable, Sendable {
        var title: String
        var body: String
    }

    /// A launch the launcher stopped (WW2). One wording for every game, Steam or not.
    static func notStarted(profile: String, problem: LauncherProblem, bottle: String?) -> Notice {
        Notice(title: "\(profile) wasn't started.",
               body: "Its Game Mode launcher \(launcherReason(problem, bottle: bottle)). You can still start it the usual way, without Game Mode.")
    }

    /// Sent when the game quits, after a session without Game Mode (SS1).
    static func noGameModeAfterPlay(profile: String) -> Notice {
        Notice(title: "\(profile) had no Game Mode.",
               body: "macOS didn't turn it on this time. \(tryAgain)")
    }

    // MARK: - Step 4 (B1)

    static func stepFour(_ health: LauncherHealth, dateText: (Date) -> String) -> String {
        switch health {
        case .waiting:
            return "Waiting…"
        case .working(let date, let crossOver, let macOS):
            let cx = crossOver.map { "CrossOver \($0) and " } ?? ""
            return "Working. Checked \(dateText(date)), with \(cx)macOS \(macOS)."
        case .notChecked(let crossOverNow, let macOSNow, let crossOverChanged, let macOSChanged):
            let what: String
            if crossOverChanged && macOSChanged {
                what = "CrossOver and macOS were updated since."
            } else if crossOverChanged {
                what = "CrossOver was updated to \(crossOverNow ?? "a new version") since."
            } else {
                what = "macOS was updated to \(macOSNow) since."
            }
            return "Not checked: \(what) Start the game from the launcher to check it."
        case .broken(let problem, let bottle, let date):
            let tail = mayNeedUpdate(problem) ? " \(tryAgain)" : ""
            return "Broken: \(reason(problem, bottle: bottle)) (\(dateText(date))).\(tail)"
        }
    }

    // MARK: - Menu (A2)

    enum MenuState: Equatable, Sendable { case on, notWorking, off }

    /// Whether the menu shows "Profile: ‹name›". Not while a Game Mode line already names that
    /// profile: the same name twice in a row says nothing new (decision 4A-7).
    static func menuShowsProfileLine(profile: String?, gameModeProfiles: [String]) -> Bool {
        guard let profile else { return false }
        return !gameModeProfiles.contains(profile)
    }

    static func menuTitle(_ state: MenuState, profile: String) -> String {
        switch state {
        case .on: "Game Mode On: \(profile)"
        case .notWorking: "Game Mode Not Working: \(profile)"
        case .off: "Game Mode Off: \(profile)"
        }
    }

    static func menuSubtitle(_ state: MenuState) -> String {
        switch state {
        case .on: "Started from its launcher."
        case .notWorking: "macOS didn't turn it on. Click for details."
        case .off: "Started without its launcher."
        }
    }

    // MARK: - Alerts (ZZ1)

    static func turnOffTitle(profile: String) -> String { "Turn off Game Mode for \(profile)?" }

    static func launcherToTrash(profile: String) -> String {
        "Its launcher, “\(LauncherIdentity.displayName(profileName: profile))”, will be moved to the Trash."
    }
}
