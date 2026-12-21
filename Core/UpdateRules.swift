import Foundation

/// What Sleight says about updates, and when it asks whether it may check for them. Pure and
/// unit-tested; Sparkle does the real work in App/Updates.swift (docs/decisions.md, U1–U5).
enum UpdateStatus: Equatable {
    /// This copy has no update key, or Sparkle couldn't start.
    case unavailable
    case notChecked
    case checking
    case upToDate(checked: Date)
    case available(version: String)
    case skipped(version: String, checked: Date)
    case failed(noConnection: Bool)
}

enum UpdateText {
    /// The line at the top of the menu (U4).
    static func menuTitle(version: String) -> String { "Update Available: \(version)…" }

    /// The grey line under the version number in Settings (U5).
    static func settings(_ status: UpdateStatus, now: Date = Date(), calendar: Calendar = .current,
                         locale: Locale = .current) -> String {
        func checked(_ date: Date) -> String {
            "Checked \(day(date, now: now, calendar: calendar)) at \(time(date, calendar: calendar, locale: locale))."
        }
        return switch status {
        case .unavailable: "This copy can't check for updates."
        case .notChecked: "Not checked yet."
        case .checking: "Checking…"
        case .upToDate(let date): "Up to date. \(checked(date))"
        case .available(let version): "Version \(version) is available."
        case .skipped(let version, let date): "You skipped \(version). \(checked(date))"
        case .failed(noConnection: true): "Couldn't connect. Try again later."
        case .failed(noConnection: false): "Couldn't check for updates. Try again later."
        }
    }

    /// "today", "yesterday" or "12 Dec". Always English, like the rest of Sleight.
    private static func day(_ date: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) { return "yesterday" }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "d MMM"
        return formatter.string(from: date)
    }

    /// The time the way the user's Mac shows it (19:50 or 7:50 PM).
    private static func time(_ date: Date, calendar: Calendar, locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

/// Whether to show "Let Sleight check for updates?" at this launch (U3): once ever, from the second
/// launch on, not while the permission window has the user's attention, and never over a game.
enum UpdateQuestion {
    static func shouldAsk(launches: Int, asked: Bool, permissionGranted: Bool, gameRunning: Bool) -> Bool {
        launches >= 2 && !asked && permissionGranted && !gameRunning
    }
}
