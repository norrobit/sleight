import Foundation
import Observation

/// Pointer acceleration as the app sees it (PLAN §5.3): applies the setting through StateGuard,
/// reports the live value for the menu, and notices when someone else changes it.
///
/// Rule (decision A1, 2026-12-15): Sleight's setting only means something while it *differs*
/// from the user's own value. Asking for the user's own value releases the hold, and the setting
/// goes back to `.system`, so no journal entry is ever kept for a no-op.
///
/// Enforce (decision G1, 2b): while a profile enforces a value, an outside change is put back
/// within a second instead of winning. Whatever the system had then becomes the value restored
/// when the profile ends.
@MainActor
@Observable
final class PointerController {
    /// The live value, or nil if acceleration can't be read (feature unavailable, hard rule 7).
    private(set) var live: Acceleration?

    /// Called when the user changed acceleration outside Sleight while Sleight held it.
    /// The hold is already dropped; the app sets its setting back to `.system`.
    @ObservationIgnored var onChangedElsewhere: (() -> Void)?

    @ObservationIgnored private let stateGuard: StateGuard
    @ObservationIgnored private var watchTimer: Timer?
    @ObservationIgnored private var watchInterval: TimeInterval = 0
    /// The value being enforced, or nil when nothing is.
    @ObservationIgnored private var enforced: Acceleration?

    /// How often to look for an outside change. One cheap HID read each time.
    private static let holdingInterval: TimeInterval = 5
    private static let enforcingInterval: TimeInterval = 1

    init(stateGuard: StateGuard) {
        self.stateGuard = stateGuard
        live = PointerAcceleration.read()
    }

    var isAvailable: Bool { live != nil }

    /// Applies `setting` and returns it as it actually ended up: `.system` if the wanted value is
    /// the user's own. If acceleration is unavailable the setting is kept as asked (it may work
    /// later), but nothing changes.
    func apply(_ setting: AccelerationSetting, enforce: Bool = false) -> AccelerationSetting {
        enforced = enforce ? setting.held : nil
        defer { refresh() }
        guard let wanted = setting.held else {
            stateGuard.releaseAcceleration()
            return .system
        }
        switch stateGuard.holdAcceleration(wanted) {
        case .held: return setting
        case .matchesSystem: return .system
        case .unavailable: return setting
        }
    }

    /// The setting that flips what the user feels now (for the menu toggle).
    /// Nil if acceleration can't be read.
    func settingForToggle() -> AccelerationSetting? {
        refresh()
        guard let live else { return nil }
        return AccelerationSetting(live.toggled)
    }

    /// Puts the user's value back (quit). Safe to call when nothing is held.
    func release() {
        stateGuard.releaseAcceleration()
        refresh()
    }

    /// Re-reads the live value and checks for an outside change. Called when the menu opens and
    /// by the watch timer.
    func refresh() {
        if let wanted = enforced {
            enforceIfChanged(wanted)
        } else if stateGuard.dropAccelerationIfChangedElsewhere() {
            onChangedElsewhere?()
        }
        let value = PointerAcceleration.read()
        if live != value { live = value }
        updateWatchTimer()
    }

    // MARK: - Private

    /// Something changed acceleration while a profile enforces a value: set it again.
    private func enforceIfChanged(_ wanted: Acceleration) {
        guard let live = PointerAcceleration.read(), live != wanted else { return }
        // Forget the old entry (its "applied" no longer matches), then hold again: the value
        // just found becomes the one restored when the profile ends.
        _ = stateGuard.dropAccelerationIfChangedElsewhere()
        let result = stateGuard.holdAcceleration(wanted)
        Log.app.notice("Enforce: pointer acceleration was changed to \(live.rawValue, privacy: .public); set back to \(wanted.rawValue, privacy: .public) (\(String(describing: result), privacy: .public))")
    }

    /// The timer runs every second while enforcing, every 5 s while merely holding, and not at
    /// all otherwise: nothing to watch.
    private func updateWatchTimer() {
        let holding = stateGuard.currentJournal().pointerAcceleration != nil
        let interval: TimeInterval? = enforced != nil ? Self.enforcingInterval
            : holding ? Self.holdingInterval : nil

        let current: TimeInterval? = watchTimer == nil ? nil : watchInterval
        guard interval != current else { return }   // already running at the right pace
        watchTimer?.invalidate()
        watchTimer = nil
        guard let interval else { return }
        watchInterval = interval
        watchTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }
}
