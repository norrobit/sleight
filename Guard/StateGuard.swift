import Foundation

/// How StateGuard reads and sets acceleration. The live version talks to the system; tests pass
/// in a fake, so the guard's rules can be checked without touching the Mac's settings.
struct AccelerationIO {
    var read: () -> Acceleration?
    var write: (Acceleration) -> Bool

    static var live: AccelerationIO {
        AccelerationIO(read: PointerAcceleration.read, write: PointerAcceleration.write)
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

    private let file: JournalFile
    private let acceleration: AccelerationIO
    private let pid: Int32
    private var suddenTerminationDisabled = false

    init(file: JournalFile = JournalFile(), acceleration: AccelerationIO = .live, pid: Int32 = getpid()) {
        self.file = file
        self.acceleration = acceleration
        self.pid = pid
    }

    // MARK: - Pointer acceleration

    /// Acceleration as the user has it set, ignoring Sleight's hold: the journaled original while
    /// Sleight holds it, otherwise the live value. Nil if it can't be read.
    func systemAcceleration() -> Acceleration? {
        guard let live = acceleration.read() else { return nil }
        if let hold = file.read().pointerAcceleration, live == hold.applied {
            return hold.original
        }
        return live
    }

    func holdAcceleration(_ wanted: Acceleration) -> HoldResult {
        guard let live = acceleration.read() else { return .unavailable }
        let existing = file.read().pointerAcceleration
        // If the live value is no longer what we applied, the user changed it: that's the
        // system's own value now, and the old entry no longer counts.
        let systemValue: Acceleration
        if let existing, live == existing.applied {
            systemValue = existing.original
        } else {
            systemValue = live
        }

        if wanted == systemValue {
            releaseAcceleration()
            return .matchesSystem
        }
        if live == wanted, existing?.applied == wanted {
            return .held   // already holding it
        }

        // 1. Journal first. If that fails, change nothing.
        let journaled = file.update { journal -> Bool in
            journal.pointerAcceleration = Hold(original: systemValue, applied: wanted, since: Date())
            journal.ownerPID = pid
            return true
        }
        guard journaled == true else { return .unavailable }

        // 2. Then apply. If that fails, take the entry back out.
        guard acceleration.write(wanted) else {
            GuardLog.logger.error("Could not set pointer acceleration \(wanted.rawValue, privacy: .public)")
            file.update { $0.pointerAcceleration = nil }
            updateSuddenTermination()
            return .unavailable
        }
        GuardLog.logger.notice("Holding pointer acceleration \(wanted.rawValue, privacy: .public) (system value \(systemValue.rawValue, privacy: .public))")
        updateSuddenTermination()
        return .held
    }

    /// Puts acceleration back to the user's value, if Sleight holds it.
    func releaseAcceleration() {
        file.update { restoreAcceleration(in: &$0) }
        updateSuddenTermination()
    }

    /// Checks whether someone else changed acceleration while Sleight held it. If so, drops the
    /// hold (their change wins) and returns true.
    func dropAccelerationIfChangedElsewhere() -> Bool {
        let dropped = file.update { journal -> Bool in
            guard let hold = journal.pointerAcceleration,
                  RestoreDecision.decide(hold: hold, live: acceleration.read()) == .leaveChangedElsewhere
            else { return false }
            GuardLog.logger.notice("Pointer acceleration was changed outside Sleight; dropping the hold")
            journal.pointerAcceleration = nil
            return true
        } ?? false
        updateSuddenTermination()
        return dropped
    }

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
            restoreAcceleration(in: &journal)
            // 2c: restoreGameMode(in: &journal)
            if journal.isEmpty { journal.ownerPID = nil }
        }
        updateSuddenTermination()
    }

    /// The journal as it is on disk now (for the launch check and for tests).
    func currentJournal() -> StateJournal {
        file.read()
    }

    // MARK: - Private

    private func restoreAcceleration(in journal: inout StateJournal) {
        guard let hold = journal.pointerAcceleration else { return }
        switch RestoreDecision.decide(hold: hold, live: acceleration.read()) {
        case .restore:
            if acceleration.write(hold.original) {
                GuardLog.logger.notice("Restored pointer acceleration \(hold.original.rawValue, privacy: .public)")
                journal.pointerAcceleration = nil
            } else {
                GuardLog.logger.error("Could not restore pointer acceleration; keeping the entry")
            }
        case .leaveChangedElsewhere:
            GuardLog.logger.notice("Pointer acceleration was changed outside Sleight; leaving it")
            journal.pointerAcceleration = nil
        case .keepUnreadable:
            GuardLog.logger.error("Pointer acceleration unreadable; keeping the entry for later")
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
