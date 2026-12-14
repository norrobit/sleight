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

// MARK: - 1. Make sure CrossOver's Steam is running

func ensureSteam() {
    if countProcesses(endingWith: #"\steam.exe"#) > 0 {
        log("Steam already running")
        return
    }
    log("Steam not running: starting it quietly")
    run(crossOverWine, ["--bottle", bottle, "--no-wait", steamExe, "-silent"], wait: false)
    // "Ready" heuristic for the spike: Steam's web helpers are up, then a short grace period.
    let deadline = Date().addingTimeInterval(120)
    while Date() < deadline, countProcesses(endingWith: "steamwebhelper.exe") < 2 {
        Thread.sleep(forTimeInterval: 1)
    }
    Thread.sleep(forTimeInterval: 8)
    log("Steam assumed ready (web helpers: \(countProcesses(endingWith: "steamwebhelper.exe")))")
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
ensureSteam()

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
