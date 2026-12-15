import CoreGraphics
import Foundation
import notify

/// Whether macOS has Game Mode on for a game, read from a darwin notification's state: no
/// permission, no Xcode (2e spikes, docs/decisions.md 2026-12-15).
///
/// `com.apple.system.fullscreen_gaming_session_changed` is 1 the whole time a recognised game
/// runs (front or not) and 0 once it quits. A CS2 started from Steam's Play button kept it at 0;
/// started from the launcher it went to 1 about 2 s after the launcher became the game. So while
/// a launcher's game runs, 1 means macOS gave it Game Mode. Undocumented: if it ever stops
/// working the launcher reads as "not checked", never as working by mistake.
@MainActor
final class GameModeSignal {
    static let name = "com.apple.system.fullscreen_gaming_session_changed"

    private(set) var isOn = false
    private let onChange: () -> Void
    private var token: Int32 = NOTIFY_TOKEN_INVALID

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
    }

    func start() {
        guard token == NOTIFY_TOKEN_INVALID else { return }
        let status = notify_register_dispatch(Self.name, &token, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.read() }
        }
        if status != NOTIFY_STATUS_OK {
            Log.launcher.error("Couldn't watch the Game Mode signal (\(status))")
            token = NOTIFY_TOKEN_INVALID
        }
        read()
    }

    func stop() {
        if token != NOTIFY_TOKEN_INVALID { notify_cancel(token) }
        token = NOTIFY_TOKEN_INVALID
    }

    /// Reads the state now. Also called by the check, in case a change was missed.
    func read() {
        guard token != NOTIFY_TOKEN_INVALID else { return }
        var state: UInt64 = 0
        guard notify_get_state(token, &state) == NOTIFY_STATUS_OK else { return }
        let on = state != 0
        guard on != isOn else { return }
        isOn = on
        Log.launcher.notice("Game Mode signal: \(on ? "on" : "off", privacy: .public)")
        onChange()
    }
}

/// "Is this app in front and fullscreen?" without Screen Recording permission (spike 3).
///
/// Window titles need that permission; owner, layer and bounds don't. CS2 in fullscreen has one
/// window exactly the display's size (notch area included) on layer 26; an ordinary maximised
/// window sits under the menu bar on layer 0, so it's never the display's exact size. Measured
/// for CS2 at Grimm's settings only (docs/decisions.md 2026-12-15); a letterboxed game would read
/// as "not fullscreen", which leaves the launcher unjudged rather than wrongly broken.
enum FullscreenCheck {
    struct Window: Equatable {
        var ownerPID: pid_t
        var layer: Int
        var bounds: CGRect
    }

    /// Pure, unit-tested: the app has a window exactly a display's size, on a normal or raised
    /// layer (0 up to, not including, the screen saver's).
    static func isFullscreen(pid: pid_t, windows: [Window], displays: [CGRect]) -> Bool {
        windows.contains { window in
            window.ownerPID == pid && (0..<1000).contains(window.layer)
                && displays.contains { $0.integral == window.bounds.integral }
        }
    }

    /// The live answer, displays read now (a game's display-mode change is followed).
    static func isFullscreen(pid: pid_t) -> Bool {
        isFullscreen(pid: pid, windows: currentWindows(), displays: currentDisplays())
    }

    static func currentWindows() -> [Window] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return list.compactMap { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? Int32,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  let raw = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw) else { return nil }
            return Window(ownerPID: pid, layer: layer, bounds: bounds)
        }
    }

    /// Each display's frame in the same top-left coordinates CGWindowList uses.
    static func currentDisplays() -> [CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { CGDisplayBounds($0) }
    }
}
