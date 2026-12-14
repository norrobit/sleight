import os

/// Hands the current scroll settings from the main thread (UI, config) to the tap thread.
///
/// The tap reads it once per scroll event, so it must be cheap and safe across threads.
/// An unfair lock around a small struct is both: no allocation, and the lock is held only
/// for a copy.
final class ScrollSettingsBox: Sendable {
    private let state: OSAllocatedUnfairLock<ScrollSettings>

    init(_ initial: ScrollSettings) {
        state = OSAllocatedUnfairLock(initialState: initial)
    }

    var current: ScrollSettings {
        state.withLock { $0 }
    }

    func update(_ settings: ScrollSettings) {
        state.withLock { $0 = settings }
    }
}
