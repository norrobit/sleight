import os

/// Sleight's log channels. Read them live in Console.app (filter: subsystem com.eyeofgrimm.sleight)
/// or with `log stream --predicate 'subsystem == "com.eyeofgrimm.sleight"'`.
enum Log {
    static let tap = Logger(subsystem: "com.eyeofgrimm.sleight", category: "tap")
    static let config = Logger(subsystem: "com.eyeofgrimm.sleight", category: "config")
    static let app = Logger(subsystem: "com.eyeofgrimm.sleight", category: "app")
    /// Game Mode launchers: learning, making, checking (2e).
    static let launcher = Logger(subsystem: "com.eyeofgrimm.sleight", category: "launcher")
}
