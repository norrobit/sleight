import Foundation
import Observation

/// Forced Game Mode while a profile's game runs (PLAN §5.4, step 2c), through StateGuard.
///
/// - Forces `gamepolicyctl game-mode set on` while at least one game that wants it runs, and puts
///   back the policy from before (normally automatic, hard rule 2) the moment the last one quits
///   (decision J1).
/// - If the user changes the policy themselves while Sleight holds it, their change wins
///   (as for acceleration) until every game that wanted Game Mode has quit.
/// - Without Xcode, nothing happens and the menu says so, only while a game wants it (I1).
@MainActor
@Observable
final class GameModeController {
    enum State: Equatable {
        /// No game wants Game Mode, or the user overrode it.
        case idle
        /// Game Mode is forced on for these profiles (or the user already had it forced on).
        case on(for: [String])
        /// These profiles want it, but it can't be set. `needsXcode`: `gamepolicyctl` is missing.
        case unavailable(for: [String], needsXcode: Bool)
    }

    private(set) var state: State = .idle

    @ObservationIgnored private let stateGuard: StateGuard
    @ObservationIgnored private var wantedBy: [String] = []
    /// Set when the user changed the policy while Sleight held it; cleared when no game wants it.
    @ObservationIgnored private var userOverrode = false
    @ObservationIgnored private var watchTimer: Timer?

    /// How often to look for an outside change while holding. One `gamepolicyctl` read (~9 ms).
    private static let watchInterval: TimeInterval = 5

    init(stateGuard: StateGuard) {
        self.stateGuard = stateGuard
    }

    var isOn: Bool {
        if case .on = state { return true }
        return false
    }

    /// Called whenever the list of games that want Game Mode may have changed. Does nothing if it
    /// hasn't, so it's cheap to call on every running-apps change.
    func update(wantedBy names: [String]) {
        guard names != wantedBy else { return }
        let before = wantedBy
        wantedBy = names
        if names.isEmpty {
            userOverrode = false
            stateGuard.releaseGameMode()
            setState(.idle)
        } else if !userOverrode {
            if before.isEmpty { Log.app.notice("Game Mode wanted by: \(names.joined(separator: ", "), privacy: .public)") }
            apply()
        }
        updateWatchTimer()
    }

    // MARK: - Private

    private func apply() {
        switch stateGuard.holdGameMode(.forcedOn) {
        case .held, .matchesSystem:
            setState(.on(for: wantedBy))
        case .unavailable:
            let needsXcode = GameModeTool.locate() == nil
            Log.app.error("Game Mode wanted but unavailable\(needsXcode ? " (gamepolicyctl not found: needs Xcode)" : "", privacy: .public)")
            setState(.unavailable(for: wantedBy, needsXcode: needsXcode))
        }
    }

    /// The user changed the policy while Sleight held it: let go until the games have quit.
    private func checkForOutsideChange() {
        guard stateGuard.dropGameModeIfChangedElsewhere() else { return }
        Log.app.notice("Game Mode changed outside Sleight; letting go until the game quits")
        userOverrode = true
        setState(.idle)
        updateWatchTimer()
    }

    private func setState(_ new: State) {
        guard new != state else { return }
        state = new
    }

    /// Runs only while Sleight actually holds Game Mode.
    private func updateWatchTimer() {
        let holding = stateGuard.currentJournal().gameMode != nil
        if holding, watchTimer == nil {
            watchTimer = Timer.scheduledTimer(withTimeInterval: Self.watchInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkForOutsideChange() }
            }
        } else if !holding {
            watchTimer?.invalidate()
            watchTimer = nil
        }
    }
}
