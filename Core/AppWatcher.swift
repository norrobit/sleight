import AppKit

/// The app in front, as profiles need it: bundle ID (if any) and executable name.
struct FrontApp: Equatable, Sendable {
    var bundleID: String?
    /// The executable's file name, e.g. `cs2.exe` for a Windows game under CrossOver, which has
    /// no bundle ID and runs from a per-session temp folder (docs/decisions.md 2026-12-14).
    var executableName: String?

    init(bundleID: String?, executableName: String?) {
        self.bundleID = bundleID
        self.executableName = executableName
    }

    init(_ app: NSRunningApplication) {
        bundleID = app.bundleIdentifier
        executableName = app.executableURL?.lastPathComponent
    }
}

/// Watches which app is in front (PLAN §5.5, "while in front" trigger) and reports each change.
///
/// macOS's activation notification is the signal: Phase 0 confirmed it fires for CrossOver games
/// too (`cs2.exe`), on every switch in and out. Watching which processes *run* (for Game Mode,
/// which has no reliable launch notification under Wine) comes in step 2c.
@MainActor
final class AppWatcher {
    private(set) var front: FrontApp?
    private let onChange: (FrontApp?) -> Void
    private var observer: NSObjectProtocol?

    init(onChange: @escaping (FrontApp?) -> Void) {
        self.onChange = onChange
    }

    func start() {
        front = NSWorkspace.shared.frontmostApplication.map(FrontApp.init)
        let center = NSWorkspace.shared.notificationCenter
        observer = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                      object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let front = app.map(FrontApp.init)
            MainActor.assumeIsolated { self?.update(front) }
        }
    }

    func stop() {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
    }

    private func update(_ new: FrontApp?) {
        guard new != front else { return }
        front = new
        onChange(new)
    }
}
