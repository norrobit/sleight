import AppKit

/// Which apps are running (PLAN §5.5, "while running" trigger, 2c), reported on every change.
///
/// Signals (2c spike, docs/decisions.md 2026-12-15):
/// - **KVO on `NSWorkspace.runningApplications`** sees Wine games (`cs2.exe`) start and stop at
///   once, although they send no launch notification. No polling.
/// - **A process-exit watch on chosen PIDs** (the games that want Game Mode), so a crash or a
///   `kill -9` is caught even if the list were to update late. An exited PID is left out of
///   `running` from that moment.
@MainActor
final class RunningAppsWatcher {
    struct RunningApp: Equatable {
        var pid: pid_t
        var app: FrontApp
    }

    private(set) var running: [RunningApp] = []
    private let onChange: () -> Void
    private var observation: NSKeyValueObservation?
    private var exitWatches: [pid_t: DispatchSourceProcess] = [:]
    private var exited = Set<pid_t>()

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
    }

    func start() {
        observation = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            // KVO may call from any thread; everything here lives on the main one.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.reload() } }
        }
        reload()
    }

    func stop() {
        observation?.invalidate()
        observation = nil
        exitWatches.values.forEach { $0.cancel() }
        exitWatches = [:]
    }

    /// Watches these PIDs for exit, and stops watching any others.
    func watchExit(of pids: Set<pid_t>) {
        for (pid, source) in exitWatches where !pids.contains(pid) {
            source.cancel()
            exitWatches[pid] = nil
        }
        for pid in pids where exitWatches[pid] == nil {
            let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.processExited(pid) }
            }
            source.resume()
            exitWatches[pid] = source
        }
    }

    // MARK: - Private

    private func processExited(_ pid: pid_t) {
        exitWatches[pid]?.cancel()
        exitWatches[pid] = nil
        exited.insert(pid)
        reload()
    }

    private func reload() {
        let apps = NSWorkspace.shared.runningApplications
        let pids = Set(apps.map(\.processIdentifier))
        exited.formIntersection(pids)   // forget exits the list has caught up with (PIDs get reused)
        let new = apps
            .filter { !$0.isTerminated && !exited.contains($0.processIdentifier) }
            .map { RunningApp(pid: $0.processIdentifier, app: FrontApp($0)) }
        guard new != running else { return }
        running = new
        onChange()
    }
}
