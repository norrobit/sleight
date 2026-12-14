import ApplicationServices
import AppKit

/// The Accessibility permission. A modifying event tap only works with it.
///
/// macOS ties the permission to the app's code signature: after a rebuild with a different
/// signature, the switch in System Settings can still show "on" while the permission no longer
/// applies. That's why dev builds use a fixed certificate (docs/decisions.md, Phase 1 · Signing).
enum AccessibilityPermission {
    static var isGranted: Bool {
        AXIsProcessTrusted()
    }

    /// Asks macOS to show its own permission prompt. Its side effect matters most: it adds Sleight
    /// to the Accessibility list, so the user doesn't have to find the app with the + button.
    /// macOS shows the prompt only the first time; later calls just return.
    static func requestPrompt() {
        // The key's value is "AXTrustedCheckOptionPrompt". The constant `kAXTrustedCheckOptionPrompt`
        // is a C global that Swift 6 treats as not concurrency-safe, so the string is used directly.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Opens System Settings → Privacy & Security → Accessibility.
    @MainActor
    static func openSystemSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }
}
