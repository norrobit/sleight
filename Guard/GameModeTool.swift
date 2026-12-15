import Foundation

/// Game Mode's enablement policy, as `gamepolicyctl` sets it.
enum GameModePolicy: String, Codable, Equatable, Sendable {
    /// macOS decides: on for a recognised game in front and full screen. The normal setting.
    case automatic
    case forcedOn
    case forcedOff

    /// The word `gamepolicyctl game-mode set` takes.
    var argument: String {
        switch self {
        case .automatic: "auto"
        case .forcedOn: "on"
        case .forcedOff: "off"
        }
    }
}

/// Reads and sets Game Mode through Xcode's `gamepolicyctl` (PLAN §5.4, docs/decisions.md
/// 2026-12-14 and 2026-12-15). Apple has no public API for it; this tool is the only lever.
///
/// - Runs as the user, no admin needed. A read takes about 9 ms.
/// - Found through `xcode-select -p`, never `xcrun`: on a Mac without developer tools `xcrun`
///   opens an install dialog, which would break hard rule 7.
/// - Every function returns nil/false on any failure (no Xcode, odd output, a timeout); the
///   caller then shows Game Mode as unavailable.
enum GameModeTool {
    /// Where `gamepolicyctl` is, or nil if Xcode isn't installed.
    static func locate() -> URL? {
        var developerFolders: [String] = []
        if let selected = run("/usr/bin/xcode-select", ["-p"]), selected.status == 0 {
            developerFolders.append(selected.output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        // If the selected tools are the Command Line Tools (no gamepolicyctl), Xcode may still
        // be installed in the usual place.
        developerFolders.append("/Applications/Xcode.app/Contents/Developer")

        for folder in developerFolders where !folder.isEmpty {
            let path = folder + "/usr/bin/gamepolicyctl"
            if FileManager.default.isExecutableFile(atPath: path) { return URL(fileURLWithPath: path) }
        }
        return nil
    }

    static func read() -> GameModePolicy? {
        guard let tool = locate(),
              let result = run(tool.path, ["game-mode", "status"]), result.status == 0
        else { return nil }
        return parsePolicy(result.output)
    }

    static func write(_ policy: GameModePolicy) -> Bool {
        guard let tool = locate(),
              let result = run(tool.path, ["game-mode", "set", policy.argument])
        else { return false }
        return result.status == 0
    }

    /// Reads the policy from `game-mode status` output. The tool has no machine-readable mode, so
    /// this matches key words in the policy line, after taking out the colour codes. Anything
    /// else is nil: better unavailable than a guess (decision 2026-12-14).
    ///
    ///     Game mode is on.
    ///     Game mode enablement policy is currently disabled. Game mode is forced always on.
    static func parsePolicy(_ output: String) -> GameModePolicy? {
        let plain = output.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
        guard let line = plain.split(separator: "\n").first(where: { $0.contains("enablement policy") })?
            .lowercased()
        else { return nil }
        if line.contains("forced always on") { return .forcedOn }
        if line.contains("forced always off") { return .forcedOff }
        if line.contains("currently automatic") { return .automatic }
        return nil
    }

    // MARK: - Private

    /// Runs a tool and waits at most `timeout` for it, so a hung tool can never hang Sleight
    /// (or the watchdog). Nil if it couldn't start or didn't finish in time.
    private static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 5) -> (status: Int32, output: String)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            return nil
        }
        guard finished.wait(timeout: .now() + timeout) == .success else {
            process.terminate()
            GuardLog.logger.error("\(path, privacy: .public) didn't finish in \(timeout) s; stopped it")
            return nil
        }
        // A couple of short lines: they fit in the pipe's buffer, so reading after exit is safe.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
