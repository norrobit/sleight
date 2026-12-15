// Phase 0 spike: Game Mode launcher for a CrossOver game. Throwaway. Never imported by the app.
//
// Question: can a CrossOver game get *full* Game Mode (per-game grants, not just the
// system-wide half) if it's started by a tiny app bundle that macOS recognises as a game?
//
// The bundle's Info.plist says "game" (LSApplicationCategoryType = games, LSSupportsGameMode).
// When opened, this executable:
//   1. starts CrossOver's Steam in the bottle if it isn't running, and waits for it;
//   2. replaces itself (execve, same PID) with the game launch. Two variants, set per bundle
//      by the Info.plist key SleightVariant:
//        A  CrossOver's supported path: `wine --bottle … cs2.exe`. CrossOver's script execs
//           Wine's loader, which runs winewrapper.exe, which starts cs2.exe as a CHILD process.
//           Tests whether Game Mode recognition passes from a recognised launcher to its child.
//        B  Same process: ask CrossOver for the bottle's environment, then exec Wine's loader
//           directly on cs2.exe, so the game runs in THIS process (the one macOS recognised).
//           Bypasses winewrapper; no CrossOver files are changed.
// Everything is logged to ~/Library/Logs/sleight-spike-launcher.log (PIDs, steps, timings).
//
// Build: ./build.sh   (compiles this once and makes "CS2 Launcher A.app" and "… B.app" in build/)

import Foundation

// MARK: - Settings for this spike (CS2 in Grimm's "Steam CS" bottle)

let crossOverWine = "/Applications/CrossOver.app/Contents/SharedSupport/CrossOver/bin/wine"
let bottle = "Steam CS"
let steamExe = #"C:\Program Files (x86)\Steam\steam.exe"#
let gameExe = #"C:\Program Files (x86)\Steam\steamapps\common\Counter-Strike Global Offensive\game\bin\win64\cs2.exe"#
let gameDirInBottle = "drive_c/Program Files (x86)/Steam/steamapps/common/Counter-Strike Global Offensive/game/bin/win64"
let gameArgs = ["-steam", "-nojoy", "-novid", "-high"]   // as seen on the Steam-launched cs2.exe
let steamAppID = "730"

// MARK: - Logging

let logURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/sleight-spike-launcher.log")

func log(_ message: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) pid=\(getpid()) \(message)\n"
    if let handle = try? FileHandle(forWritingTo: logURL) {
        handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close()
    } else {
        try? line.write(to: logURL, atomically: true, encoding: .utf8)
    }
}

// MARK: - Helpers

/// Runs a command as a child process and returns its stdout. (Child, not exec: used only for
/// checks and for starting Steam, never for the game itself.)
@discardableResult
func run(_ path: String, _ args: [String], wait: Bool = true) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { log("failed to run \(path): \(error)"); return "" }
    guard wait else { return "" }
    let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    p.waitUntilExit()
    return out
}

/// Wine sets each process's name to its Windows path, so `ps` shows e.g. C:\...\steam.exe.
func countProcesses(endingWith suffix: String) -> Int {
    run("/bin/ps", ["-axo", "comm="])
        .split(separator: "\n")
        .filter { $0.lowercased().hasSuffix(suffix.lowercased()) }
        .count
}

/// Replaces this process with `path` (same PID). Only returns if exec failed.
func execReplacing(_ path: String, _ args: [String], env: [String: String]) -> Never {
    log("execve \(path) \(args.joined(separator: " "))")
    let argv = ([path] + args).map { strdup($0) } + [nil]
    let envp = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
    execve(path, argv, envp)
    log("execve FAILED: errno \(errno)")
    exit(1)
}

// MARK: - 1. Make sure CrossOver's Steam is running, and ready

// 2e spike 4 (2026-12-15). First run showed two problems with the Phase 0 version:
//   - Steam started by this launcher became its child: macOS then listed the launcher as
//     "exited-with-subordinates" (still running) after the game quit. So Steam is now opened
//     through CrossOver's own Steam app, by LaunchServices (`open`), outside our process tree.
//   - "Web helpers up + 8 s" was far too early (Steam took ~27 s; CS2 quit at once). So we
//     now wait for two candidate signals and log when each arrives, to learn which to trust:
//       a. HKCU\Software\Valve\Steam\ActiveProcess ActiveUser != 0 (Steam's logged-in user);
//       b. a new "System startup time" line in Steam's console_log.txt.
//     Both are waited for even when Steam is already running (it may still be starting).

let crossOverSteamApp = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Applications/CrossOver/Steam/Steam (Steam CS).app").path
let steamConsoleLog = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/CrossOver/Bottles/\(bottle)/drive_c/Program Files (x86)/Steam/logs/console_log.txt").path

/// ActiveUser from the bottle's live registry, through CrossOver (~0.4 s). Only asked once a
/// steam.exe runs, so this never starts Wine's server itself (which would make it our child).
func steamActiveUser() -> UInt64? {
    let out = run(crossOverWine, ["--bottle", bottle, "--no-update", "reg", "query",
                                  #"HKCU\Software\Valve\Steam\ActiveProcess"#, "/v", "ActiveUser"])
    // CrossOver prints Windows line ends (\r\n), which Swift counts as one character, so split
    // on any whitespace rather than on "\n".
    guard let hex = out.split(whereSeparator: \.isWhitespace).first(where: { $0.hasPrefix("0x") }) else { return nil }
    return UInt64(hex.dropFirst(2), radix: 16)
}

/// Lines in Steam's console log saying startup finished, by their own timestamp text.
func steamStartupLines() -> [String] {
    guard let text = try? String(contentsOfFile: steamConsoleLog, encoding: .utf8) else { return [] }
    return text.split(whereSeparator: \.isNewline).filter { $0.contains("System startup time") }.map(String.init)
}

func ensureSteamReady() {
    let startupLinesBefore = steamStartupLines().count
    let wasRunning = countProcesses(endingWith: #"\steam.exe"#) > 0
    if wasRunning {
        log("Steam already running (still waiting for ready signals)")
    } else {
        log("Steam not running: opening CrossOver's Steam app through LaunchServices")
        run("/usr/bin/open", ["-g", crossOverSteamApp])
    }
    let t0 = Date()
    var activeUserAt: TimeInterval?
    var startupLineAt: TimeInterval?
    while Date().timeIntervalSince(t0) < 180 {
        let elapsed = Date().timeIntervalSince(t0)
        if countProcesses(endingWith: #"\steam.exe"#) > 0 {
            if activeUserAt == nil, let user = steamActiveUser(), user != 0 {
                activeUserAt = elapsed
                log(String(format: "signal a: ActiveUser != 0 after %.1f s", elapsed))
            }
        }
        // If Steam was already up before we came, its startup line is already in the log.
        if startupLineAt == nil, steamStartupLines().count > startupLinesBefore || (wasRunning && startupLinesBefore > 0) {
            startupLineAt = elapsed
            log(String(format: "signal b: startup line after %.1f s: %@", elapsed, steamStartupLines().last ?? "?"))
        }
        if activeUserAt != nil, startupLineAt != nil { break }
        Thread.sleep(forTimeInterval: 1)
    }
    log("ready wait done after \(Int(Date().timeIntervalSince(t0))) s: a=\(activeUserAt.map { "\($0)" } ?? "never") b=\(startupLineAt.map { "\($0)" } ?? "never")")
}

// MARK: - 2. Become the game

/// Environment CrossOver would set for this bottle, asked from CrossOver itself.
func bottleEnvironment() -> [String: String] {
    let out = run(crossOverWine, ["--bottle", bottle, "--no-update", "--ux-app", "/usr/bin/env"])
    var env: [String: String] = [:]
    for line in out.split(separator: "\n") {
        guard let eq = line.firstIndex(of: "=") else { continue }
        env[String(line[..<eq])] = String(line[line.index(after: eq)...])
    }
    return env
}

let variant = Bundle.main.object(forInfoDictionaryKey: "SleightVariant") as? String ?? "A"
log("launcher start, variant \(variant), bundle \(Bundle.main.bundleIdentifier ?? "?")")
ensureSteamReady()

var env = ProcessInfo.processInfo.environment
env["SteamAppId"] = steamAppID    // lets the game attach to the running Steam
env["SteamGameId"] = steamAppID   // instead of asking Steam to relaunch it

if variant == "B" {
    let cx = bottleEnvironment()
    guard let loader = cx["WINELOADER"], let prefix = cx["WINEPREFIX"] else {
        log("could not read bottle environment from CrossOver")
        exit(1)
    }
    env.merge(cx) { _, crossOver in crossOver }
    FileManager.default.changeCurrentDirectoryPath("\(prefix)/\(gameDirInBottle)")
    execReplacing(loader, [gameExe] + gameArgs, env: env)
} else {
    execReplacing(crossOverWine, ["--bottle", bottle, gameExe] + gameArgs, env: env)
}
