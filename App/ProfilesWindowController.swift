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
        WindowPresenter.bringToFront(window)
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
        window.setContentSize(NSSize(width: 760, height: 720))
        window.contentMinSize = NSSize(width: 640, height: 420)
        window.center()
        window.setFrameAutosaveName("Profiles")   // reopens where the user left it
        return window
    }
}

/// A request from outside the window to select a profile.
@MainActor
@Observable
final class ProfilesNavigator {
    var requested: String?
}
