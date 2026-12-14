import AppKit

/// Brings one of Sleight's windows in front of every other app.
///
/// Why this needs care: Sleight has no Dock icon, so it's never the active app on its own.
/// Since macOS 14, `NSApp.activate()` is only a request, and macOS often ignores it, especially
/// while a menu bar menu is still closing. The window then opened behind the app in front
/// (found by Grimm 2026-12-15, reproduced: first open behind Claude, reopen behind Finder).
@MainActor
enum WindowPresenter {
    static func bringToFront(_ window: NSWindow) {
        // Wait one run-loop turn, so the status menu has fully closed before we ask to activate.
        DispatchQueue.main.async {
            NSApp.activate()                  // when macOS agrees, typing goes to the window
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()     // raises it above other apps even if it doesn't
        }
    }
}
