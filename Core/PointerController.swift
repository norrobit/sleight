import Foundation
import Observation

/// Pointer acceleration as the app sees it (PLAN §5.3): applies the setting through StateGuard,
/// reports the live value for the menu, and notices when someone else changes it.
///
/// Rule (decision A1, 2026-12-15): Sleight's setting only means something while it *differs*
/// from the user's own value. Asking for the user's own value releases the hold, and the setting
/// goes back to `.system`, so no journal entry is ever kept for a no-op.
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

    /// How often to look for an outside change while holding. One cheap HID read each time.
    private static let watchInterval: TimeInterval = 5

    init(stateGuard: StateGuard) {
        self.stateGuard = stateGuard
        live = PointerAcceleration.read()
    }

    var isAvailable: Bool { live != nil }

    /// Applies `setting` and returns it as it actually ended up: `.system` if the wanted value is
    /// the user's own. If acceleration is unavailable the setting is kept as asked (it may work
    /// later), but nothing changes.
    func apply(_ setting: AccelerationSetting) -> AccelerationSetting {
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
        if stateGuard.dropAccelerationIfChangedElsewhere() {
            onChangedElsewhere?()
        }
        let value = PointerAcceleration.read()
        if live != value { live = value }
        updateWatchTimer()
    }

    // MARK: - Private

    /// The timer only runs while Sleight holds acceleration: nothing to watch otherwise.
    private func updateWatchTimer() {
        let holding = stateGuard.currentJournal().pointerAcceleration != nil
        if holding, watchTimer == nil {
            watchTimer = Timer.scheduledTimer(withTimeInterval: Self.watchInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        } else if !holding, let timer = watchTimer {
            timer.invalidate()
            watchTimer = nil
        }
    }
}
