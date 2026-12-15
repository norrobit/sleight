import Foundation

/// SleightGuard: the watchdog (decision C, 2026-12-15).
///
/// Sleight starts it at launch: `SleightGuard --parent <pid> --journal <path>`. It does nothing
/// until Sleight exits, for any reason (quit, crash, Force Quit, `kill -9`). Then it restores
/// whatever Sleight's journal still holds, and exits.
///
/// After a normal quit Sleight has already restored everything, so the journal is empty and
/// the watchdog just exits.
@main
enum SleightGuardMain {
    static func main() {
        guard let (parentPID, journalURL) = parseArguments() else {
            FileHandle.standardError.write(Data("usage: SleightGuard --parent <pid> --journal <path>\n".utf8))
            exit(2)
        }

        // Ignore the signals that end a whole process group or session (Ctrl-C in a terminal,
        // a closed terminal, log-out's polite SIGTERM). The watchdog must outlive Sleight, not
        // die with it. It leaves on its own as soon as Sleight is gone.
        signal(SIGINT, SIG_IGN)
        signal(SIGHUP, SIG_IGN)
        signal(SIGTERM, SIG_IGN)

        // Wake up when the parent exits. A kernel event (kqueue), so no polling.
        let exitWatch = DispatchSource.makeProcessSource(identifier: parentPID, eventMask: .exit, queue: .main)
        exitWatch.setEventHandler {
            restoreAndExit(parentPID: parentPID, journalURL: journalURL)
        }
        exitWatch.resume()

        // If the parent died before the watch was set up, the event never comes. A process
        // whose parent died is handed to launchd, so its parent PID changes: check that once.
        if getppid() != parentPID {
            restoreAndExit(parentPID: parentPID, journalURL: journalURL)
        }

        GuardLog.logger.notice("Watchdog started for Sleight PID \(parentPID)")
        dispatchMain()
    }

    private static func restoreAndExit(parentPID: Int32, journalURL: URL) -> Never {
        GuardLog.logger.notice("Sleight (PID \(parentPID)) exited; restoring anything it still held")
        let stateGuard = StateGuard(file: JournalFile(url: journalURL))
        // Only the parent's entries: a Sleight launched after it owns anything newer.
        stateGuard.restoreAll(ifOwner: { owner in owner == nil || owner == parentPID })
        exit(0)
    }

    private static func parseArguments() -> (Int32, URL)? {
        let args = CommandLine.arguments
        func value(after flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        guard let pidText = value(after: "--parent"), let pid = Int32(pidText), pid > 1,
              let path = value(after: "--journal")
        else { return nil }
        return (pid, URL(fileURLWithPath: path))
    }
}
