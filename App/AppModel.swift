import AppKit
import Observation

/// The app's state, shared by the menu and the windows. Owns the config, the tap and its supervisor,
/// and everything that changes system settings (StateGuard, its watchdog, PointerController).
///
/// Every settings change goes through here, so the three copies of a setting can't drift apart:
/// the config in memory, the file on disk, and the snapshot the tap thread reads.
@MainActor
@Observable
final class AppModel {
    private(set) var config: SleightConfig

    @ObservationIgnored private let store: ConfigStore
    @ObservationIgnored private let scrollSettings: ScrollSettingsBox
    let supervisor: TapSupervisor
    let launchAtLogin = LaunchAtLogin()
    let pointer: PointerController
    @ObservationIgnored private let stateGuard: StateGuard
    @ObservationIgnored private let watchdog: WatchdogLauncher

    init(store: ConfigStore = ConfigStore(), journal: JournalFile = JournalFile()) {
        self.store = store
        let (config, outcome) = store.load()
        Log.config.notice("Config load: \(String(describing: outcome), privacy: .public)")
        self.config = config
        scrollSettings = ScrollSettingsBox(config.scrollSettings)
        supervisor = TapSupervisor(tap: ScrollTap(settings: scrollSettings))
        stateGuard = StateGuard(file: journal)
        watchdog = WatchdogLauncher(journalURL: journal.url)
        pointer = PointerController(stateGuard: stateGuard)
    }

    /// Order matters (hard rule 1):
    /// 1. undo anything an earlier run left changed (crash, or the watchdog was killed too);
    /// 2. start the watchdog, before Sleight changes anything;
    /// 3. only then apply settings that change the system.
    func start() {
        restoreLeftovers()
        watchdog.start()
        pointer.onChangedElsewhere = { [weak self] in
            // The user changed it in System Settings: their choice wins, Sleight lets go.
            self?.update { $0.global.pointer.acceleration = .system }
        }
        let applied = pointer.apply(config.global.pointer.acceleration)
        update { $0.global.pointer.acceleration = applied }
        supervisor.start()
    }

    /// Called at quit. Puts back everything Sleight changed before the process ends.
    func stop() {
        supervisor.stop()
        stateGuard.restoreAll(ifOwner: { $0 == nil || $0 == getpid() })
        watchdog.stop()
    }

    private func restoreLeftovers() {
        let journal = stateGuard.currentJournal()
        guard !journal.isEmpty else { return }
        if let owner = journal.ownerPID, owner != getpid(), Self.isSleight(pid: owner) {
            // Another Sleight is running and owns these changes. Not ours to undo.
            Log.app.error("Journal belongs to a running Sleight (PID \(owner)); leaving it")
            return
        }
        Log.app.notice("Restoring settings an earlier run left changed")
        stateGuard.restoreAll()
    }

    private static func isSleight(pid: Int32) -> Bool {
        NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    // MARK: - Settings

    var reverseWheel: Bool {
        get { config.global.scroll.reverseWheel }
        set { update { $0.global.scroll.reverseWheel = newValue } }
    }

    /// The live value for the menu's checkmark; nil if acceleration is unavailable.
    var pointerAcceleration: Acceleration? { pointer.live }

    /// The menu toggle: flips what the user feels now, and saves it as Sleight's setting.
    func togglePointerAcceleration() {
        guard let wanted = pointer.settingForToggle() else { return }
        let applied = pointer.apply(wanted)
        update { $0.global.pointer.acceleration = applied }
    }

    private func update(_ change: (inout SleightConfig) -> Void) {
        var new = config
        change(&new)
        guard new != config else { return }
        config = new
        scrollSettings.update(new.scrollSettings)   // the tap sees it on the next scroll
        do {
            try store.save(new)
        } catch {
            Log.config.error("Could not save config: \(error.localizedDescription, privacy: .public)")
        }
    }
}
