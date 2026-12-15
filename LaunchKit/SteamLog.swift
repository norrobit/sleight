import Foundation

/// Whether CrossOver's Steam has finished starting, read from Steam's own `logs/console_log.txt`
/// in the bottle (spike 4, decision VV).
///
/// What the spike found: the registry's `ActiveUser` came far too early (left from the previous
/// session); the console log's "System startup time" line came when Steam was really ready, and
/// the game started cleanly after it. Each Steam session starts with a "Client version" line, so
/// "ready" means: the newest startup line comes after the newest session start. Undocumented, so
/// the launcher gives up after 2 minutes rather than waiting forever (VV).
enum SteamLog {
    static let sessionStartMarker = "Client version:"
    static let readyMarker = "System startup time"

    /// - Parameter notBefore: when the launcher opened Steam itself; the ready line must be no
    ///   older than this (minus a little slack for the log's whole-second stamps). Nil when
    ///   Steam was already running.
    static func isReady(log: String, notBefore: Date?, timeZone: TimeZone = .current) -> Bool {
        var lastSession: Int?
        var lastReady: (index: Int, line: Substring)?
        // CrossOver and Steam write "\r\n": split on any newline, never on "\n" alone.
        for (index, line) in log.split(whereSeparator: \.isNewline).enumerated() {
            if line.contains(sessionStartMarker) { lastSession = index }
            if line.contains(readyMarker) { lastReady = (index, line) }
        }
        guard let lastReady else { return false }
        if let lastSession, lastSession > lastReady.index { return false }   // a newer start, not ready yet
        guard let notBefore else { return true }
        guard let stamp = timestamp(of: lastReady.line, timeZone: timeZone) else { return false }
        return stamp >= notBefore.addingTimeInterval(-2)
    }

    /// The "[2026-12-15 16:04:47]" stamp at the start of a log line. Steam writes local time.
    static func timestamp(of line: Substring, timeZone: TimeZone = .current) -> Date? {
        guard line.hasPrefix("["), let close = line.firstIndex(of: "]") else { return nil }
        let text = line[line.index(after: line.startIndex)..<close]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: String(text))
    }
}
