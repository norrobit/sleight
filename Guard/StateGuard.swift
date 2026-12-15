import Foundation

/// How StateGuard reads and sets one system setting. The live versions talk to the system; tests
/// pass in fakes, so the guard's rules can be checked without touching the Mac's settings.
struct SettingIO<Value> {
    var read: () -> Value?
    var write: (Value) -> Bool
}

typealias AccelerationIO = SettingIO<Acceleration>
typealias GameModeIO = SettingIO<GameModePolicy>

extension SettingIO where Value == Acceleration {
    static var live: AccelerationIO {
        AccelerationIO(read: PointerAcceleration.read, write: PointerAcceleration.write)
    }
}

extension SettingIO where Value == GameModePolicy {
    static var live: GameModeIO {
        GameModeIO(read: GameModeTool.read, write: GameModeTool.write)
    }
}

/// What to do with one held setting when it's time to put it back.
enum RestoreDecision: Equatable {
    /// The live value is still what Sleight applied: put the original back.
    case restore
    /// Someone else changed it since (the user, in System Settings). Their change wins:
    /// leave it and forget the entry.
    case leaveChangedElsewhere
    /// The live value can't be read right now. Keep the entry and try again later.
    case keepUnreadable

    static func decide<V: Equatable>(hold: Hold<V>, live: V?) -> RestoreDecision {
        guard let live else { return .keepUnreadable }
        return live == hold.applied ? .restore : .leaveChangedElsewhere
    }
}

/// The only way Sleight changes a system-wide setting (hard rule 1, PLAN §5.6).
///
/// The order is always: write the original to the journal, then change the setting. Undoing is the
/// reverse: put the original back, then remove the entry. So at every moment the journal on disk
/// covers whatever is actually changed, whether Sleight quits, crashes or is killed.
///
/// Two settings, one set of rules: pointer acceleration (2a) and Game Mode (2c) each have a
/// `Slot` (where its entry lives in the journal, how to read and set it), and every rule below
/// is written once for any slot.
///
/// Used by the app (holds and releases) and by the watchdog (restores after the app died).
final class StateGuard {
    enum HoldResult: Equatable {
        /// Sleight now holds the setting at the wanted value.
        case held
        /// The wanted value is the system's own value, so nothing is held (any earlier hold was undone).
        case matchesSystem
        /// The setting can't be read, set or journaled. Nothing was changed.
        case unavailable
    }

    /// One setting StateGuard can hold.
    private struct Slot<Value: Codable & Equatable & Sendable> {
        /// For the log, e.g. "pointer acceleration".
        let name: String
        let entry: WritableKeyPath<StateJournal, Hold<Value>?>
        let io: SettingIO<Value>
    }

    private let file: JournalFile
    private let accelerationSlot: Slot<Acceleration>
    private let gameModeSlot: Slot<GameModePolicy>
    private let pid: Int32
    private var suddenTerminationDisabled = false

    init(file: JournalFile = JournalFile(), acceleration: AccelerationIO = .live,
         gameMode: GameModeIO = .live, pid: Int32 = getpid()) {
        self.file = file
        accelerationSlot = Slot(name: "pointer acceleration", entry: \.pointerAcceleration, io: acceleration)
        gameModeSlot = Slot(name: "Game Mode", entry: \.gameMode, io: gameMode)
        self.pid = pid
    }

    // MARK: - Pointer acceleration

    /// Acceleration as the user has it set, ignoring Sleight's hold: the journaled original while
    /// Sleight holds it, otherwise the live value. Nil if it can't be read.
    func systemAcceleration() -> Acceleration? { systemValue(accelerationSlot) }

    func holdAcceleration(_ wanted: Acceleration) -> HoldResult { hold(wanted, accelerationSlot) }

    /// Puts acceleration back to the user's value, if Sleight holds it.
    func releaseAcceleration() { release(accelerationSlot) }

    /// Checks whether someone else changed acceleration while Sleight held it. If so, drops the
    /// hold (their change wins) and returns true.
    func dropAccelerationIfChangedElsewhere() -> Bool { dropIfChangedElsewhere(accelerationSlot) }

    // MARK: - Game Mode

    func holdGameMode(_ wanted: GameModePolicy) -> HoldResult { hold(wanted, gameModeSlot) }

    /// Puts Game Mode back to the policy it had before (normally automatic, hard rule 2).
    func releaseGameMode() { release(gameModeSlot) }

    func dropGameModeIfChangedElsewhere() -> Bool { dropIfChangedElsewhere(gameModeSlot) }

    // MARK: - Everything

    /// Restores every held setting, if `ownerAllowed` accepts the journal's owner PID.
    /// - At quit: only our own entries.
    /// - In the watchdog: only its parent's entries, so it never undoes a newer Sleight's changes.
    /// - At launch: anything left by a Sleight that is no longer running.
    func restoreAll(ifOwner ownerAllowed: (Int32?) -> Bool = { _ in true }) {
        file.update { journal in
            guard !journal.isEmpty else { return }
            let owner = journal.ownerPID
            guard ownerAllowed(owner) else {
                GuardLog.logger.notice("Journal belongs to PID \(owner ?? -1); not restoring it")
                return
            }
            restore(accelerationSlot, in: &journal)
            restore(gameModeSlot, in: &journal)
            if journal.isEmpty { journal.ownerPID = nil }
        }
        updateSuddenTermination()
    }

    /// The journal as it is on disk now (for the launch check and for tests).
    func currentJournal() -> StateJournal {
        file.read()
    }

    // MARK: - The rules, for any setting

    private func systemValue<V>(_ slot: Slot<V>) -> V? {
        guard let live = slot.io.read() else { return nil }
        if let hold = file.read()[keyPath: slot.entry], live == hold.applied {
            return hold.original
        }
        return live
    }

    private func hold<V>(_ wanted: V, _ slot: Slot<V>) -> HoldResult {
        guard let live = slot.io.read() else { return .unavailable }
        let existing = file.read()[keyPath: slot.entry]
        // If the live value is no longer what we applied, the user changed it: that's the
        // system's own value now, and the old entry no longer counts.
        let systemValue: V
        if let existing, live == existing.applied {
            systemValue = existing.original
        } else {
            systemValue = live
        }

        if wanted == systemValue {
            release(slot)
            return .matchesSystem
        }
        if live == wanted, existing?.applied == wanted {
            return .held   // already holding it
        }

        // 1. Journal first. If that fails, change nothing.
        let journaled = file.update { journal -> Bool in
            journal[keyPath: slot.entry] = Hold(original: systemValue, applied: wanted, since: Date())
            journal.ownerPID = pid
            return true
        }
        guard journaled == true else { return .unavailable }

        // 2. Then apply. If that fails, take the entry back out.
        guard slot.io.write(wanted) else {
            GuardLog.logger.error("Could not set \(slot.name, privacy: .public) to \(String(describing: wanted), privacy: .public)")
            file.update { $0[keyPath: slot.entry] = nil }
            updateSuddenTermination()
            return .unavailable
        }
        GuardLog.logger.notice("Holding \(slot.name, privacy: .public) \(String(describing: wanted), privacy: .public) (system value \(String(describing: systemValue), privacy: .public))")
        updateSuddenTermination()
        return .held
    }

    private func release<V>(_ slot: Slot<V>) {
        file.update { restore(slot, in: &$0) }
        updateSuddenTermination()
    }

    private func dropIfChangedElsewhere<V>(_ slot: Slot<V>) -> Bool {
        let dropped = file.update { journal -> Bool in
            guard let hold = journal[keyPath: slot.entry],
                  RestoreDecision.decide(hold: hold, live: slot.io.read()) == .leaveChangedElsewhere
            else { return false }
            GuardLog.logger.notice("\(slot.name, privacy: .public) was changed outside Sleight; dropping the hold")
            journal[keyPath: slot.entry] = nil
            return true
        } ?? false
        updateSuddenTermination()
        return dropped
    }

    private func restore<V>(_ slot: Slot<V>, in journal: inout StateJournal) {
        guard let hold = journal[keyPath: slot.entry] else { return }
        switch RestoreDecision.decide(hold: hold, live: slot.io.read()) {
        case .restore:
            if slot.io.write(hold.original) {
                GuardLog.logger.notice("Restored \(slot.name, privacy: .public) \(String(describing: hold.original), privacy: .public)")
                journal[keyPath: slot.entry] = nil
            } else {
                GuardLog.logger.error("Could not restore \(slot.name, privacy: .public); keeping the entry")
            }
        case .leaveChangedElsewhere:
            GuardLog.logger.notice("\(slot.name, privacy: .public) was changed outside Sleight; leaving it")
            journal[keyPath: slot.entry] = nil
        case .keepUnreadable:
            GuardLog.logger.error("\(slot.name, privacy: .public) unreadable; keeping the entry for later")
        }
    }

    /// While Sleight holds anything, macOS must not kill it without notice at log-out
    /// ("sudden termination"), or the restore at quit wouldn't run. The watchdog would still
    /// catch it, but the normal path is better.
    private func updateSuddenTermination() {
        let holding = !file.read().isEmpty
        if holding, !suddenTerminationDisabled {
            ProcessInfo.processInfo.disableSuddenTermination()
            suddenTerminationDisabled = true
        } else if !holding, suddenTerminationDisabled {
            ProcessInfo.processInfo.enableSuddenTermination()
            suddenTerminationDisabled = false
        }
    }
}
