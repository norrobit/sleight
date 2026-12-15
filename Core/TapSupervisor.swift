import AppKit
import Observation

/// Keeps the scroll tap alive and reports its health to the UI.
///
/// The tap can stop working in a few ways, and each has a check here:
/// - macOS disables it for being slow, or on user input: the tap re-enables itself in its callback,
///   and the periodic check below catches anything that slipped through.
/// - after sleep or a user-session switch the tap may be off or its port dead: checked on wake.
/// - the Accessibility permission is missing or revoked: the tap is removed and rebuilt once it's back.
@MainActor
@Observable
final class TapSupervisor {
    enum Health: Equatable {
        /// The tap is installed and switched on.
        case running
        /// No Accessibility permission. Scrolls pass through untouched.
        case needsPermission
        /// Permission is there but macOS refused the tap. Retried on every check.
        case tapUnavailable
    }

    private(set) var health: Health = .needsPermission

    @ObservationIgnored let tap: ScrollTap
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var timerInterval: TimeInterval = 0
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// Observers on the app's own notification center (screen changes), not NSWorkspace's.
    @ObservationIgnored private var appObservers: [NSObjectProtocol] = []

    /// Check often while waiting for the permission, so the onboarding window reacts quickly;
    /// rarely once everything works, where the check is only a safety net.
    private static let waitingInterval: TimeInterval = 1
    private static let runningInterval: TimeInterval = 5

    init(tap: ScrollTap) {
        self.tap = tap
    }

    func start() {
        observeWakeAndSessionChanges()
        observeSleepAndScreens()
        check()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach(center.removeObserver)
        observers.removeAll()
        appObservers.forEach(NotificationCenter.default.removeObserver)
        appObservers.removeAll()
        tap.stop()
    }

    /// One health check. Cheap: a permission query and, at most, a tap re-enable.
    func check() {
        guard AccessibilityPermission.isGranted else {
            if tap.isInstalled {
                Log.tap.notice("Accessibility permission gone; removing the tap")
                tap.stop()
            }
            setHealth(.needsPermission)
            return
        }

        switch tap.ensureRunning() {
        case .alreadyRunning:
            setHealth(.running)
        case .reenabled:
            Log.tap.notice("Tap was switched off; re-enabled")
            setHealth(.running)
        case .created:
            Log.tap.notice("Tap created")
            setHealth(.running)
        case .failed:
            Log.tap.error("Permission granted but the tap could not be created")
            setHealth(.tapUnavailable)
        }
    }

    // MARK: - Private

    private func setHealth(_ new: Health) {
        if health != new { health = new }
        schedule(interval: new == .running ? Self.runningInterval : Self.waitingInterval)
    }

    private func schedule(interval: TimeInterval) {
        guard timer == nil || timerInterval != interval else { return }
        timer?.invalidate()
        timerInterval = interval
        // The timer runs on the main run loop, so its block is on the main thread.
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    /// The Smoother (Phase 3): a glide in progress is closed before sleep, so no app wakes up
    /// mid-scroll; and its display links follow the screens (one per screen, for its refresh rate).
    private func observeSleepAndScreens() {
        let sleep = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.tap.endGlide() }
        }
        observers.append(sleep)

        let screens = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                Log.tap.notice("Screens changed: display links rebuilt")
                self?.tap.screensChanged()
            }
        }
        appObservers.append(screens)
    }

    private func observeWakeAndSessionChanges() {
        let center = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification,
        ]
        for name in names {
            // The name is captured as a plain String: the Notification object itself isn't
            // Sendable, so Swift 6 won't let it cross into the main-actor block.
            let label = name.rawValue
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    Log.tap.notice("\(label, privacy: .public): checking the tap")
                    self?.check()
                }
            }
            observers.append(token)
        }
    }
}
