import AppKit
import SwiftUI

/// The Profiles window (2d, decided 2026-12-15): every profile in a sidebar, the selected one's
/// editor beside it (decision W1). Opened from the menu's "Profiles…".
///
/// An AppKit window hosting SwiftUI, for the same reasons as the Settings window (it opens in
/// front, from an AppKit menu). The window is resizable, unlike Settings: a profile's editor with
/// its Game Mode steps is taller than a small screen may allow.
@MainActor
final class ProfilesWindowController {
    private let model: AppModel
    private let notifications: NotificationPermission
    /// Lets the menu and notices open the window on one profile (2e, A2 and N1).
    private let navigator = ProfilesNavigator()
    private var window: NSWindow?

    init(model: AppModel, notifications: NotificationPermission) {
        self.model = model
        self.notifications = notifications
    }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        let opening = !window.isVisible
        WindowPresenter.bringToFront(window)
        if opening { clearFocus(in: window) }
    }

    /// Nothing focused when the window opens (decision 4A-4). Left alone, AppKit puts the focus
    /// in the first text field, the profile's name, with its text selected, so a stray key
    /// renamed the profile. Done after the window is in front (WindowPresenter waits one turn
    /// too), and once more a moment later, because SwiftUI can move the focus in on its first
    /// layout pass.
    private func clearFocus(in window: NSWindow) {
        DispatchQueue.main.async {
            window.makeFirstResponder(nil)
            DispatchQueue.main.async { window.makeFirstResponder(nil) }
        }
    }

    /// Opens the window with this profile selected.
    func show(selecting rowID: String) {
        navigator.requested = rowID
        show()
    }

    private func makeWindow() -> NSWindow {
        let view = ProfilesView(model: model, notifications: notifications, navigator: navigator)
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = "Profiles"
        // Full-size content: the sidebar runs up under the title bar, as in System Settings.
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.isReleasedWhenClosed = false   // reopened from the menu, so keep it
        window.contentMinSize = NSSize(width: 640, height: 420)
        window.setContentSize(NSSize(width: 760, height: Self.firstHeight(minimum: window.contentMinSize.height)))
        window.center()
        window.setFrameAutosaveName("Profiles")   // reopens where the user left it
        return window
    }

    /// 820 pt where the screen has room, so a game's four Game Mode steps fit without scrolling
    /// (decision 4A-6); less on a small screen. Only the first open: after that the saved frame wins.
    private static func firstHeight(minimum: CGFloat) -> CGFloat {
        let room = (NSScreen.main?.visibleFrame.height ?? 820) - 80   // title bar and some margin
        return max(minimum, min(820, room))
    }
}

/// A request from outside the window to select a profile.
@MainActor
@Observable
final class ProfilesNavigator {
    var requested: String?
}
