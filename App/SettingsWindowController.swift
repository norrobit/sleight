import AppKit
import SwiftUI

/// The settings window: an AppKit window that hosts the SwiftUI view.
///
/// Why not SwiftUI's own `Settings` scene: the menu is AppKit (`NSStatusItem`), and that scene can
/// only be opened from inside SwiftUI views. In an app without a Dock icon it also tends to open
/// behind other apps. Owning the window avoids both (docs/decisions.md, Phase 1).
@MainActor
final class SettingsWindowController {
    private let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) {
        self.model = model
    }

    func show() {
        model.launchAtLogin.refresh()   // the user may have changed it in System Settings
        let window = self.window ?? makeWindow()
        self.window = window
        WindowPresenter.bringToFront(window)
    }

    private func makeWindow() -> NSWindow {
        let hosting = NSHostingController(rootView: SettingsView(model: model))
        hosting.sizingOptions = .preferredContentSize   // the window follows the view's size
        let window = NSWindow(contentViewController: hosting)
        window.title = "Sleight Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false   // reopened from the menu, so keep it
        window.center()
        return window
    }
}
