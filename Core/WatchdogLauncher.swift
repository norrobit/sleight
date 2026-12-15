import Foundation

/// Starts the SleightGuard watchdog (Contents/Helpers/SleightGuard) and starts it again if it dies
/// while Sleight runs (decision C, 2026-12-15).
///
/// Fails soft: if the helper is missing or keeps dying, Sleight logs it and carries on. Changes
/// are still restored at quit, and at the next launch after a crash.
@MainActor
final class WatchdogLauncher {
    private let journalURL: URL
    private var process: Process?
    private var recentStarts: [Date] = []
    private var stopped = false

    /// More than this many starts in a minute means something is wrong; stop trying.
    private static let maxStartsPerMinute = 5

    init(journalURL: URL) {
        self.journalURL = journalURL
    }

    private var helperURL: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/SleightGuard")
    }

    func start() {
        stopped = false
        launch()
    }

    /// Called at quit. The watchdog isn't killed: it sees Sleight exit, finds the journal empty
    /// (Sleight restored everything first) and ends by itself.
    func stop() {
        stopped = true
    }

    private func launch() {
        guard !stopped else { return }
        guard FileManager.default.isExecutableFile(atPath: helperURL.path) else {
            Log.app.error("Watchdog helper missing at \(self.helperURL.path, privacy: .public); running without it")
            return
        }

        let now = Date()
        recentStarts = recentStarts.filter { now.timeIntervalSince($0) < 60 } + [now]
        guard recentStarts.count <= Self.maxStartsPerMinute else {
            Log.app.error("Watchdog keeps exiting; giving up until Sleight is relaunched")
            return
        }

        let process = Process()
        process.executableURL = helperURL
        process.arguments = ["--parent", String(getpid()), "--journal", journalURL.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] ended in
            let status = ended.terminationStatus
            Task { @MainActor in self?.watchdogEnded(status: status) }
        }
        do {
            try process.run()
            self.process = process
            Log.app.notice("Watchdog started (PID \(process.processIdentifier))")
        } catch {
            Log.app.error("Could not start the watchdog: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func watchdogEnded(status: Int32) {
        process = nil
        guard !stopped else { return }
        // It only ends on its own when Sleight is gone, so while Sleight runs this means it was
        // killed. Start a new one after a short pause.
        Log.app.notice("Watchdog exited (status \(status)) while Sleight runs; starting a new one")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated { self?.launch() }
        }
    }
}
