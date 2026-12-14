import Observation
import ServiceManagement

/// "Launch at login", through the system's login-item API (`SMAppService.mainApp`).
///
/// macOS is the only source of truth: nothing is stored in Sleight's config, and the state is
/// re-read whenever the settings window opens. The user can also switch it off in
/// System Settings → General → Login Items, and Sleight then shows that.
@MainActor
@Observable
final class LaunchAtLogin {
    private(set) var isEnabled = false
    /// Registered, but the user has to allow it in System Settings → General → Login Items.
    private(set) var needsApproval = false

    init() {
        refresh()
    }

    func refresh() {
        let status = SMAppService.mainApp.status
        isEnabled = status == .enabled
        needsApproval = status == .requiresApproval
    }

    func set(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Fails soft: the switch simply shows the real state again after refresh().
            Log.app.error("Launch at login change failed: \(error.localizedDescription, privacy: .public)")
        }
        refresh()
    }
}
