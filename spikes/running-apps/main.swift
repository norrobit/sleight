// Spike (Phase 2c, hard rule 8): does NSWorkspace.runningApplications include Wine games
// (cs2.exe), both by a 2 s poll and by KVO? And do terminate notifications arrive for them?
// Logs to stdout with timestamps. Never imported by the app.
import AppKit

func stamp() -> String {
    let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return f.string(from: Date())
}
func describe(_ app: NSRunningApplication) -> String {
    "\(app.executableURL?.lastPathComponent ?? "?") pid=\(app.processIdentifier) bundle=\(app.bundleIdentifier ?? "none")"
}
func isWine(_ app: NSRunningApplication) -> Bool {
    app.executableURL?.lastPathComponent.lowercased().hasSuffix(".exe") == true
}

let ws = NSWorkspace.shared
var seen = Set<pid_t>()

// 1. KVO on runningApplications.
let observation = ws.observe(\.runningApplications, options: [.old, .new]) { _, change in
    for app in change.newValue ?? [] where isWine(app) { print("\(stamp()) KVO added    \(describe(app))") }
    for app in change.oldValue ?? [] where isWine(app) { print("\(stamp()) KVO removed  \(describe(app))") }
}

// 2. Notifications.
let nc = ws.notificationCenter
for (name, label) in [(NSWorkspace.didLaunchApplicationNotification, "LAUNCH"),
                      (NSWorkspace.didTerminateApplicationNotification, "TERMINATE"),
                      (NSWorkspace.didActivateApplicationNotification, "ACTIVATE")] {
    nc.addObserver(forName: name, object: nil, queue: .main) { note in
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, isWine(app) else { return }
        print("\(stamp()) \(label.padding(toLength: 10, withPad: " ", startingAt: 0)) \(describe(app))")
    }
}

// 3. Poll every 2 s.
Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
    let now = ws.runningApplications.filter(isWine)
    let pids = Set(now.map(\.processIdentifier))
    for app in now where !seen.contains(app.processIdentifier) { print("\(stamp()) POLL new     \(describe(app))") }
    for pid in seen.subtracting(pids) { print("\(stamp()) POLL gone    pid=\(pid)") }
    seen = pids
}
print("\(stamp()) watching (KVO + notifications + 2 s poll) for *.exe")
setvbuf(stdout, nil, _IOLBF, 0)
_ = observation
RunLoop.main.run()
