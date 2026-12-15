// Spike (Phase 2e, hard rule 8): a probe that watches while Grimm starts CS2 three ways.
// Throwaway. Never imported by the app.
//
// It answers, from a separate app with no special permissions (like Sleight):
//   1. What NSWorkspace reports for the launcher's process after it execs into the game:
//      the launcher bundle, or cs2.exe? (Decides whether matching by exe name still works,
//      for acceleration and scroll too.)
//   2. Can Sleight read a running Wine game's arguments, environment and working folder?
//      (Decision N2: learn the launch details from the game's first normal run.)
//   3. Can Sleight tell "front and fullscreen" without Screen Recording permission?
//      (Window bounds from CGWindowList compared with the display's bounds.)
//   6. Does a notification banner show over a fullscreen game in Game Mode, or is it withdrawn
//      like Apple's own Game Mode notification was in Phase 0?
// Spike 4 (launcher with Steam not running) is the Phase 0 launcher's own log; this probe
// records what happens around it.
//
// Everything goes to ~/Library/Logs/sleight-spike-probe.log. Quit from its menu bar item.
// Build: ./build.sh  →  build/Sleight Probe.app   Run: open "build/Sleight Probe.app"
// `open … --args --no-notify` skips the notification part (no permission prompt).

import AppKit
import UserNotifications
import notify

// MARK: - Settings

/// The game this session is about. Full dumps (arguments, environment) are made for it and for
/// the spike launchers; other .exe processes (Steam's helpers) get one line each.
let focusExeName = "cs2.exe"
let launcherBundlePrefix = "local.sleight.spike.cs2-launcher"
/// Environment keys printed with their values. Everything else is listed by name only.
let interestingEnvKeys = ["WINEPREFIX", "WINELOADER", "SteamAppId", "SteamGameId", "WINEDLLPATH",
                          "CX_BOTTLE", "CX_ROOT", "WINEDEBUG", "PWD"]
let notifyEnabled = !CommandLine.arguments.contains("--no-notify")

// MARK: - Log

let logURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/sleight-spike-probe.log")

func log(_ message: String) {
    let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"
    let line = "\(f.string(from: Date())) \(message)\n"
    if let handle = try? FileHandle(forWritingTo: logURL) {
        handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close()
    } else {
        try? line.write(to: logURL, atomically: true, encoding: .utf8)
    }
}

// MARK: - Spike 2: reading another process (same user, no special permission)

struct ProcArgs {
    var execPath: String
    var argv: [String]
    var env: [String]
}

/// KERN_PROCARGS2: the exec path, argv and environment as they sit in the process's memory.
/// Layout: argc (Int32), exec path, NUL padding, argv strings, env strings, each NUL-ended.
func procArgs(_ pid: pid_t) -> ProcArgs? {
    var mib: [Int32] = [CTL_KERN, KERN_ARGMAX]
    var argmax: Int32 = 0
    var size = MemoryLayout<Int32>.size
    guard sysctl(&mib, 2, &argmax, &size, nil, 0) == 0 else { return nil }
    var buf = [UInt8](repeating: 0, count: Int(argmax))
    mib = [CTL_KERN, KERN_PROCARGS2, pid]
    size = Int(argmax)
    guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else {
        log("    procargs: sysctl failed, errno \(errno)")
        return nil
    }
    let argc = Int(buf.withUnsafeBytes { $0.load(as: Int32.self) })
    var i = 4
    func nextString() -> String {
        let start = i
        while i < size, buf[i] != 0 { i += 1 }
        let s = String(decoding: buf[start..<i], as: UTF8.self)
        i += 1
        return s
    }
    let exec = nextString()
    while i < size, buf[i] == 0 { i += 1 }
    var argv: [String] = []
    for _ in 0..<argc where i < size { argv.append(nextString()) }
    var env: [String] = []
    while i < size, buf[i] != 0 { env.append(nextString()) }
    return ProcArgs(execPath: exec, argv: argv, env: env)
}

func currentDirectory(_ pid: pid_t) -> String? {
    var info = proc_vnodepathinfo()
    let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
    return withUnsafePointer(to: &info.pvi_cdir.vip_path) {
        $0.withMemoryRebound(to: CChar.self, capacity: 1024) { String(cString: $0) }
    }
}

func executablePath(_ pid: pid_t) -> String? {
    var buf = [CChar](repeating: 0, count: 4096)
    guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return nil }
    return String(cString: buf)
}

func describe(_ app: NSRunningApplication) -> String {
    "pid=\(app.processIdentifier) name=\(app.localizedName ?? "nil") bundleID=\(app.bundleIdentifier ?? "nil") "
        + "exe=\(app.executableURL?.lastPathComponent ?? "nil") bundleURL=\(app.bundleURL?.path ?? "nil") "
        + "policy=\(app.activationPolicy.rawValue)"
}

/// Full dump: what NSWorkspace says, what the kernel says, and the process's own memory.
func dump(_ pid: pid_t, reason: String) {
    log("DUMP \(reason) pid=\(pid)")
    if let fresh = NSRunningApplication(processIdentifier: pid) {
        log("    NSRunningApplication(pid:): \(describe(fresh))")
    } else {
        log("    NSRunningApplication(pid:): nil")
    }
    if let listed = NSWorkspace.shared.runningApplications.first(where: { $0.processIdentifier == pid }) {
        log("    runningApplications entry:  \(describe(listed))")
    } else {
        log("    runningApplications entry:  none")
    }
    log("    proc_pidpath: \(executablePath(pid) ?? "nil")")
    log("    cwd:          \(currentDirectory(pid) ?? "nil")")
    guard let args = procArgs(pid) else { return }
    log("    exec path:    \(args.execPath)")
    for (n, a) in args.argv.enumerated() { log("    argv[\(n)]: \(a)") }
    var keys: [String] = []
    for entry in args.env {
        let key = String(entry.prefix { $0 != "=" })
        keys.append(key)
        if interestingEnvKeys.contains(key) { log("    env \(entry)") }
    }
    log("    env: \(args.env.count) entries; keys: \(keys.sorted().joined(separator: " "))")
}

// MARK: - Watching processes (KVO, as Sleight's RunningAppsWatcher does)

func isFocus(_ app: NSRunningApplication) -> Bool {
    app.executableURL?.lastPathComponent.lowercased() == focusExeName
        || app.bundleIdentifier?.hasPrefix(launcherBundlePrefix) == true
}

func isWine(_ app: NSRunningApplication) -> Bool {
    app.executableURL?.lastPathComponent.lowercased().hasSuffix(".exe") == true
}

let workspace = NSWorkspace.shared
let runningObservation = workspace.observe(\.runningApplications, options: [.old, .new]) { _, change in
    for app in change.newValue ?? [] {
        if isFocus(app) {
            log("ADDED (focus) \(describe(app))")
            let pid = app.processIdentifier
            dump(pid, reason: "at add")
            // Spike 1: the launcher execs into the game; look again after it has.
            for delay in [3.0, 15.0, 45.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { dump(pid, reason: "+\(Int(delay)) s after add") }
            }
        } else if isWine(app) {
            log("added \(describe(app))")
        }
    }
    for app in change.oldValue ?? [] where isFocus(app) || isWine(app) {
        log("REMOVED \(describe(app))")
    }
}

// MARK: - Spike 3: front and fullscreen, without Screen Recording

/// Darwin notification states gamepolicyd keeps (1 while on; read without any permission).
final class NotifyState {
    private var token: Int32 = 0
    let name: String
    init(_ name: String) {
        self.name = name
        notify_register_check(name, &token)
    }
    var value: UInt64 {
        var state: UInt64 = 0
        notify_get_state(token, &state)
        return state
    }
}

let consoleMode = NotifyState("com.apple.system.console_mode_changed")
let gamingSession = NotifyState("com.apple.system.fullscreen_gaming_session_changed")

func displayBounds() -> [CGRect] {
    var count: UInt32 = 0
    CGGetActiveDisplayList(0, nil, &count)
    var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
    CGGetActiveDisplayList(count, &ids, &count)
    return ids.map { CGDisplayBounds($0) }
}

/// What a fullscreen window's bounds can be, per display, in window-server coordinates (top-left
/// origin): the whole display, or the display below the camera notch (macOS places fullscreen
/// windows there on notched screens unless the app asks otherwise).
func fullscreenRects() -> [CGRect] {
    var rects = displayBounds()
    for screen in NSScreen.screens {
        guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { continue }
        let full = CGDisplayBounds(id)
        let top = screen.safeAreaInsets.top
        if top > 0 {
            rects.append(CGRect(x: full.minX, y: full.minY + top, width: full.width, height: full.height - top))
        }
    }
    return rects
}

/// Tolerant rule (self-test on a notched screen: a native fullscreen window sat at y=33, h=923,
/// one point off the 32 pt safe area): full display width, down to the bottom edge, and a top
/// edge no lower than the notch strip + 2 pt. Covers native fullscreen and borderless
/// "fullscreen windowed" games alike.
func coversADisplay(_ r: CGRect) -> Bool {
    for screen in NSScreen.screens {
        guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { continue }
        let d = CGDisplayBounds(id)
        if abs(r.minX - d.minX) < 1, abs(r.width - d.width) < 1, abs(r.maxY - d.maxY) < 1,
           r.minY - d.minY <= screen.safeAreaInsets.top + 2 { return true }
    }
    return false
}

/// Every on-screen window above the normal layer (menu bar, Dock, status items…): owner and layer
/// only. Used to find a fullscreen signal that doesn't depend on window size.
func logLayers(_ label: String) {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    var seen: [String: Int] = [:]
    for w in list {
        let layer = w[kCGWindowLayer as String] as? Int ?? -999
        guard layer != 0 else { continue }
        let owner = w[kCGWindowOwnerName as String] as? String ?? "?"
        let b = (w[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? .zero
        seen["layer \(layer) \(owner) \(Int(b.width))x\(Int(b.height))@\(Int(b.minX)),\(Int(b.minY))", default: 0] += 1
    }
    log("\(label): \(seen.keys.sorted().map { "\($0)\(seen[$0]! > 1 ? " ×\(seen[$0]!)" : "")" }.joined(separator: "; "))")
}

/// The front app's normal-layer windows on screen, from the window server. Without Screen
/// Recording, window titles are missing, but owner, layer and bounds should still be there.
func frontWindows(pid: pid_t) -> [(bounds: CGRect, hasTitle: Bool, layer: Int)] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
    return list.compactMap { w in
        guard (w[kCGWindowOwnerPID as String] as? pid_t) == pid,
              // Any layer from normal up: CS2's fullscreen window (Wine's Mac driver) sits on
              // layer 26, above the menu bar (CS2 session, 2026-12-15).
              let layer = w[kCGWindowLayer as String] as? Int, layer >= 0, layer < 1000,
              let b = w[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: b) else { return nil }
        return (rect, w[kCGWindowName as String] != nil, layer)
    }
}

var lastState = ""
var fullscreenGameSince: Date?
var notifiedPIDs = Set<pid_t>()

func sample() {
    guard let front = workspace.frontmostApplication else { return }
    let pid = front.processIdentifier
    let windows = frontWindows(pid: pid)
    let fullscreen = windows.contains { w in coversADisplay(w.bounds) }
    // Exact: the window is the whole display (borderless "fullscreen windowed", or notch used).
    let exact = windows.contains { w in displayBounds().contains { $0 == w.bounds } }
    let biggest = windows.max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
    let state = "front pid=\(pid) name=\(front.localizedName ?? "nil") exe=\(front.executableURL?.lastPathComponent ?? "nil") "
        + "bundleID=\(front.bundleIdentifier ?? "nil") | windows=\(windows.count) biggest=\(biggest.map { "\($0.bounds) layer \($0.layer)" } ?? "none") "
        + "titlesVisible=\(windows.contains { $0.hasTitle }) | fullscreen rects=\(fullscreenRects()) | FULLSCREEN tolerant=\(fullscreen) exact=\(exact) "
        + "| console_mode=\(consoleMode.value) gaming_session=\(gamingSession.value)"
    if state != lastState {
        log("STATE \(state)")
        logLayers("      layers")
        lastState = state
    }

    // Spike 6: a banner ~10 s after the game is front, fullscreen and in Game Mode.
    let gameInGameMode = isFocus(front) || front.bundleIdentifier?.hasPrefix(launcherBundlePrefix) == true
    if notifyEnabled, gameInGameMode, fullscreen, consoleMode.value == 1, !notifiedPIDs.contains(pid) {
        if let since = fullscreenGameSince {   // tolerant rule: may also fire for a maximised window
            if Date().timeIntervalSince(since) >= 10 {
                notifiedPIDs.insert(pid)
                postTestBanner(pid: pid)
            }
        } else {
            fullscreenGameSince = Date()
        }
    } else if !(gameInGameMode && fullscreen) {
        fullscreenGameSince = nil
    }
}

// MARK: - Spike 6: notification banner over the game

func postTestBanner(pid: pid_t) {
    let content = UNMutableNotificationContent()
    content.title = "Sleight probe"
    content.body = "Test banner over the game (pid \(pid)). Did you see this?"
    content.sound = .default
    let request = UNNotificationRequest(identifier: "probe-\(pid)", content: content, trigger: nil)
    UNUserNotificationCenter.current().add(request) { error in
        log("NOTIFY posted for pid \(pid), error \(String(describing: error))")
    }
    for delay in [2.0, 6.0, 15.0] {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            UNUserNotificationCenter.current().getDeliveredNotifications { delivered in
                log("NOTIFY +\(Int(delay)) s: \(delivered.count) delivered still listed")
            }
        }
    }
}

// MARK: - App

@MainActor final class ProbeDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem?.button?.title = "Probe"
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Quit Probe", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem?.menu = menu

        log("==== probe start pid=\(getpid()) macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        log("Screen Recording preflight (expect false, like Sleight): \(CGPreflightScreenCaptureAccess())")
        log("console_mode=\(consoleMode.value) gaming_session=\(gamingSession.value)")
        if notifyEnabled {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
                log("notification permission: granted=\(granted) error=\(String(describing: error))")
            }
        } else {
            log("notifications off (--no-notify)")
        }
        // Dry run: `--dump <pid>` reads any process once (e.g. Sleight, which has hardened runtime).
        if let i = CommandLine.arguments.firstIndex(of: "--dump"), i + 1 < CommandLine.arguments.count,
           let pid = pid_t(CommandLine.arguments[i + 1]) {
            dump(pid, reason: "--dump")
        }
        for app in workspace.runningApplications where isFocus(app) {
            log("already running (focus) \(describe(app))")
            dump(app.processIdentifier, reason: "at probe start")
        }
        logLayers("LAYERS at start")
        if CommandLine.arguments.contains("--selftest-fullscreen") { selfTestFullscreen() }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { sample() }
        }
        sample()
    }

    /// Puts a blank window of the probe's own into native fullscreen for a few seconds, so the
    /// log shows what bounds a fullscreen window really has on this display (notch or not).
    var testWindow: NSWindow?
    func selfTestFullscreen() {
        NSApp.setActivationPolicy(.regular)
        let w = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 400, height: 300),
                         styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        w.collectionBehavior = [.fullScreenPrimary]
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        testWindow = w
        log("SELFTEST notch safe-area top: \(NSScreen.main?.safeAreaInsets.top ?? -1)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { w.toggleFullScreen(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
            let pid = getpid()
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
            for x in list where (x[kCGWindowOwnerPID as String] as? pid_t) == pid {
                log("SELFTEST own window layer=\(x[kCGWindowLayer as String] ?? "?") bounds=\(x[kCGWindowBounds as String] ?? "?")")
            }
            logLayers("SELFTEST in fullscreen")
            log("SELFTEST NSWindow.frame=\(w.frame) screen.frame=\(w.screen?.frame ?? .zero)")
            w.toggleFullScreen(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.5) { w.close(); NSApp.setActivationPolicy(.accessory) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        log("==== probe quit")
    }
}

_ = runningObservation
let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { ProbeDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
