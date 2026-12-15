import os

/// Log channel for the code shared by Sleight and its watchdog (`Guard/`).
/// Same subsystem as the rest of Sleight, so one `log stream` shows both processes.
enum GuardLog {
    static let logger = Logger(subsystem: "com.eyeofgrimm.sleight", category: "guard")
}
