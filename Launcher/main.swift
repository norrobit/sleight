// SleightLauncher: the program inside every game's Game Mode launcher (2e).
//
// Sleight writes a copy of this executable into a bundle per game ("Counter-Strike 2 (Game
// Mode).app") whose Info.plist marks it as a game and holds the game's launch details. macOS
// gives a recognised game full Game Mode, so this program becomes the game in its own process:
//
//   1. make sure Sleight runs (it checks Game Mode and posts the notices; 2d decision);
//   2. pre-flight: CrossOver found, the bottle's settings given, the game's exe there (WW2);
//   3. for a Steam game: open Steam through CrossOver's own shortcut if it isn't running (TT1),
//      and wait up to 2 minutes for Steam's "ready" line in its log (spike 4, VV);
//   4. execve Wine's loader on the game's exe, in this same process (Phase 0 spike, variant B):
//      the process macOS recognised as a game *is* the game.
//
// Any failed step stops the launch (WW2): the game isn't started, a report is left for Sleight,
// and Sleight marks the launcher broken and posts the notice. The launcher itself shows nothing
// and never plays without Game Mode by surprise.
//
// Log: `log stream --predicate 'subsystem == "com.eyeofgrimm.sleight" && category == "launcher"'`

import AppKit
import os

let log = Logger(subsystem: "com.eyeofgrimm.sleight", category: "launcher")

// MARK: - Reading the bundle

let launcherBundleID = Bundle.main.bundleIdentifier ?? "unknown"
let sleightBundleID = Bundle.main.object(forInfoDictionaryKey: LauncherInfoKeys.sleightBundleID) as? String

func readDetails() -> LaunchDetails? {
    guard let raw = Bundle.main.object(forInfoDictionaryKey: LauncherInfoKeys.launch),
          let data = try? PropertyListSerialization.data(fromPropertyList: raw, format: .binary, options: 0)
    else { return nil }
    return try? PropertyListDecoder().decode(LaunchDetails.self, from: data)
}

// MARK: - Helpers

/// Runs a command as a child and returns its exit status and output (stdout and stderr together).
/// Used only for quick checks, never for the game or for Steam (those must not be our children).
func run(_ path: String, _ arguments: [String]) -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do { try process.run() } catch {
        log.error("Couldn't run \(path, privacy: .public): \(error.localizedDescription, privacy: .public)")
        return (-1, "")
    }
    let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    return (process.terminationStatus, output)
}

/// Wine names each process after its Windows path, so `ps` shows `C:\…\steam.exe`.
func isRunning(windowsExeEndingWith suffix: String) -> Bool {
    run("/bin/ps", ["-axo", "comm="]).output
        .split(whereSeparator: \.isNewline)
        .contains { $0.lowercased().hasSuffix(suffix.lowercased()) }
}

/// Stops here: leaves a report for Sleight, tells it, and exits without starting the game.
func fail(_ problem: LauncherProblem, bottle: String) -> Never {
    log.error("Launch stopped: \(problem.rawValue, privacy: .public)")
    let report = LauncherReport(launcherBundleID: launcherBundleID, time: Date(), problem: problem, bottle: bottle)
    do {
        try FileManager.default.createDirectory(at: LauncherReport.folder, withIntermediateDirectories: true)
        try LauncherReport.encoder.encode(report).write(to: LauncherReport.fileURL(for: launcherBundleID), options: .atomic)
    } catch {
        log.error("Couldn't write the report: \(error.localizedDescription, privacy: .public)")
    }
    DistributedNotificationCenter.default().postNotificationName(
        LauncherReport.notificationName, object: nil, userInfo: nil, deliverImmediately: true)
    exit(1)
}

// MARK: - 1. Sleight

/// Starts Sleight in the background if it isn't running, so the Game Mode check and any notice
/// happen. Checked first: `open` on a running app would send it a "reopen".
func ensureSleightRunning() {
    guard let sleightBundleID else { return }
    if !NSRunningApplication.runningApplications(withBundleIdentifier: sleightBundleID).isEmpty { return }
    log.notice("Sleight isn't running; starting it")
    _ = run("/usr/bin/open", ["-g", "-b", sleightBundleID])
}

// MARK: - 2. Pre-flight

struct Bottle {
    var wineLoader: String
    var prefix: String
    var environment: [String: String]
}

func preflight(_ details: LaunchDetails) -> Bottle {
    guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: CrossOver.bundleID) else {
        fail(.crossOverMissing, bottle: details.bottle)
    }
    let wine = CrossOver.wine(inApp: app).path
    guard FileManager.default.isExecutableFile(atPath: wine) else { fail(.crossOverChanged, bottle: details.bottle) }

    // The environment CrossOver itself would give the game, asked from CrossOver (Phase 0
    // spike). `--no-update` keeps CrossOver from checking for updates on the way.
    let (status, output) = run(wine, ["--bottle", details.bottle, "--no-update", "--ux-app", "/usr/bin/env"])
    if status != 0, CrossOver.saysBottleNotFound(output) { fail(.bottleMissing, bottle: details.bottle) }
    let env = CrossOver.parseEnvironment(output)
    guard status == 0, let loader = env["WINELOADER"], let prefix = env["WINEPREFIX"],
          FileManager.default.isExecutableFile(atPath: loader) else {
        fail(.crossOverChanged, bottle: details.bottle)
    }
    guard FileManager.default.fileExists(atPath: prefix) else { fail(.bottleMissing, bottle: details.bottle) }
    guard let exe = WindowsPath.macPath(for: details.exe, prefix: prefix),
          FileManager.default.fileExists(atPath: exe) else {
        fail(.gameMissing, bottle: details.bottle)
    }
    return Bottle(wineLoader: loader, prefix: prefix, environment: env)
}

// MARK: - 3. Steam

/// How long Steam gets to be ready (decision VV).
let steamTimeLimit: TimeInterval = 120

func ensureSteamReady(_ details: LaunchDetails, bottle: Bottle) {
    // Steam's own folder: where this game's library is, if Steam lives there; else Steam's usual one.
    let usual = #"C:\Program Files (x86)\Steam"#
    let candidates = [details.steamFolder, usual].compactMap { $0 }
    let steamFolder = candidates.first { folder in
        WindowsPath.macPath(for: folder + #"\steam.exe"#, prefix: bottle.prefix)
            .map(FileManager.default.fileExists(atPath:)) ?? false
    } ?? usual
    let logPath = WindowsPath.macPath(for: steamFolder + #"\logs\console_log.txt"#, prefix: bottle.prefix) ?? ""

    var openedAt: Date?
    if isRunning(windowsExeEndingWith: #"\steam.exe"#) {
        log.notice("Steam is running; checking it's ready")
    } else {
        // Through CrossOver's own shortcut, by LaunchServices: Steam then belongs to CrossOver,
        // not to this process, and its window shows as usual (TT1).
        guard let shortcut = CrossOverShortcut.steam(forBottle: details.bottle, in: CrossOverShortcut.all()) else {
            fail(.steamShortcutMissing, bottle: details.bottle)
        }
        log.notice("Opening Steam: \(shortcut.url.lastPathComponent, privacy: .public)")
        openedAt = Date()
        _ = run("/usr/bin/open", ["-g", shortcut.url.path])
    }

    let start = Date()
    while Date().timeIntervalSince(start) < steamTimeLimit {
        let text = (try? String(contentsOfFile: logPath, encoding: .utf8)) ?? ""
        if isRunning(windowsExeEndingWith: #"\steam.exe"#), SteamLog.isReady(log: text, notBefore: openedAt) {
            log.notice("Steam ready after \(Int(Date().timeIntervalSince(start))) s")
            return
        }
        Thread.sleep(forTimeInterval: 1)
    }
    fail(.steamNotReady, bottle: details.bottle)
}

// MARK: - 4. Become the game

func becomeTheGame(_ details: LaunchDetails, bottle: Bottle) -> Never {
    var env = ProcessInfo.processInfo.environment
    env.merge(bottle.environment) { _, crossOver in crossOver }
    if let id = details.steamAppID {
        // Lets the game attach to the running Steam instead of asking Steam to start it again.
        env["SteamAppId"] = id
        env["SteamGameId"] = id
    }
    let folder = details.workingFolder ?? WindowsPath.folder(details.exe)
    if let macFolder = WindowsPath.macPath(for: folder, prefix: bottle.prefix) {
        FileManager.default.changeCurrentDirectoryPath(macFolder)
    }

    log.notice("Starting \(details.exe, privacy: .public)")
    let argv = ([bottle.wineLoader, details.exe] + details.arguments).map { strdup($0) } + [nil]
    let envp = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
    execve(bottle.wineLoader, argv, envp)
    // Only reached if the exec failed.
    log.error("execve failed: errno \(errno)")
    fail(.gameDidNotStart, bottle: details.bottle)
}

// MARK: - Main

guard let details = readDetails() else {
    log.error("No launch details in \(Bundle.main.bundlePath, privacy: .public)")
    fail(.crossOverChanged, bottle: "")
}
log.notice("Launcher started: \(launcherBundleID, privacy: .public)")
ensureSleightRunning()
let bottle = preflight(details)
if details.isSteamGame { ensureSteamReady(details, bottle: bottle) }
becomeTheGame(details, bottle: bottle)
