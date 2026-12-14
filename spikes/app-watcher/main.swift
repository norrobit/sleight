// Phase 0 spike: app watcher. Throwaway. Never imported by the app.
//
// Question it answers (PLAN §5.5, Phase 0 step 3): how does macOS report a Windows game
// running under CrossOver? Does it produce launch / quit / activate notifications, and with
// what name, bundle ID and executable path? That decides how profiles match a game.
//
// It logs, with timestamps:
//   LAUNCH / QUIT     NSWorkspace did(Launch|Terminate)Application
//   FRONT             NSWorkspace didActivateApplication (the "while in front" trigger)
//   EXE+ / EXE-       any process whose name ends in .exe appearing / disappearing,
//                     found by polling every 2 s (the fallback if notifications don't fire)
//
// Build: swiftc -O main.swift -o app-watcher
// Run:   ./app-watcher       Ctrl-C to stop.

import AppKit

setvbuf(stdout, nil, _IOLBF, 0)

let timeFormat: DateFormatter = {
    let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f
}()

func log(_ tag: String, _ text: String) {
    print("\(timeFormat.string(from: Date()))  \(tag.padding(toLength: 6, withPad: " ", startingAt: 0)) \(text)")
}

func describe(_ app: NSRunningApplication) -> String {
    let name = app.localizedName ?? "?"
    let bundle = app.bundleIdentifier ?? "(no bundle id)"
    let exe = app.executableURL?.path ?? "(no executable url)"
    return "pid=\(app.processIdentifier) name=\"\(name)\" bundle=\(bundle) policy=\(app.activationPolicy.rawValue) exe=\(exe)"
}

// MARK: - NSWorkspace notifications

let center = NSWorkspace.shared.notificationCenter
let events: [(NSNotification.Name, String)] = [
    (NSWorkspace.didLaunchApplicationNotification, "LAUNCH"),
    (NSWorkspace.didTerminateApplicationNotification, "QUIT"),
    (NSWorkspace.didActivateApplicationNotification, "FRONT"),
]
for (name, tag) in events {
    center.addObserver(forName: name, object: nil, queue: .main) { note in
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        log(tag, describe(app))
    }
}

// MARK: - Process poll for *.exe (fallback path)

/// pid -> full path of every running process whose executable name ends in ".exe".
func exeProcesses() -> [Int32: String] {
    let ps = Process()
    ps.executableURL = URL(fileURLWithPath: "/bin/ps")
    ps.arguments = ["-axo", "pid=,comm="]   // comm = full executable path on macOS
    let pipe = Pipe()
    ps.standardOutput = pipe
    try? ps.run()
    let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    ps.waitUntilExit()
    var result: [Int32: String] = [:]
    for line in out.split(separator: "\n") {
        let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
        guard parts.count == 2, let pid = Int32(parts[0]) else { continue }
        let path = String(parts[1])
        if path.lowercased().hasSuffix(".exe") { result[pid] = path }
    }
    return result
}

var known = exeProcesses()
for (pid, path) in known.sorted(by: { $0.key < $1.key }) { log("EXE", "already running pid=\(pid) \(path)") }

Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
    let now = exeProcesses()
    for (pid, path) in now where known[pid] == nil { log("EXE+", "pid=\(pid) \(path)") }
    for (pid, path) in known where now[pid] == nil { log("EXE-", "pid=\(pid) \(path)") }
    known = now
}

log("READY", "watching. Ctrl-C to stop.")
RunLoop.main.run()
