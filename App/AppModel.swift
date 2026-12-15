import AppKit
import Observation

/// The app's state, shared by the menu and the windows. Owns the config, the tap and its supervisor,
/// everything that changes system settings (StateGuard, its watchdog, PointerController), and the
/// watchers that decide which profile applies (front app, config file).
///
/// Every change goes through `applyEffective()`: the front app or the config changes, the
/// ProfileEngine works out what applies, and that is handed to the tap and to StateGuard. So the
/// copies of a setting can't drift apart: config in memory, file on disk, the tap's snapshot,
/// and the system's live value.
///
/// Game Mode isn't set by Sleight any more (decision GG1): a game gets it from its launcher (2e).
@MainActor
@Observable
final class AppModel {
    private(set) var config: SleightConfig
    /// What applies right now (front app + config). The menu reads it (decision E1).
    private(set) var effective: ProfileEngine.Effective
    /// Set while Sleight won't write config.json (newer schema, or a hand edit that doesn't read).
    /// The Profiles window then says why and doesn't allow edits.
    private(set) var configReadOnly: ConfigStore.ReadOnlyReason?

    @ObservationIgnored private let store: ConfigStore
    @ObservationIgnored private let scrollSettings: ScrollSettingsBox
    let supervisor: TapSupervisor
    let launchAtLogin = LaunchAtLogin()
    let pointer: PointerController
    @ObservationIgnored private let stateGuard: StateGuard
    @ObservationIgnored private let watchdog: WatchdogLauncher
    // `!` because both call back into this object, and Swift only lets `init` hand out `self`
    // once every other property is set. They're created at the end of `init` and never nil after.
    @ObservationIgnored private var appWatcher: AppWatcher!
    @ObservationIgnored private var configWatcher: ConfigWatcher!
    /// Set when the user changes acceleration in System Settings while a non-enforcing profile
    /// holds it: their change wins until they leave that app (decision G1).
    @ObservationIgnored private var userOverrodeProfileAcceleration = false

    init(store: ConfigStore = ConfigStore(), journal: JournalFile = JournalFile()) {
        self.store = store
        let (config, outcome) = store.load()
        Log.config.notice("Config load: \(String(describing: outcome), privacy: .public)")
        self.config = config
        configReadOnly = store.readOnlyReason
        effective = ProfileEngine.resolve(config, front: nil)
        scrollSettings = ScrollSettingsBox(config.scrollSettings)
        supervisor = TapSupervisor(tap: ScrollTap(settings: scrollSettings))
        stateGuard = StateGuard(file: journal)
        watchdog = WatchdogLauncher(journalURL: journal.url)
        pointer = PointerController(stateGuard: stateGuard)
        appWatcher = AppWatcher { [weak self] _ in self?.frontAppChanged() }
        configWatcher = ConfigWatcher(file: store.fileURL) { [weak self] in
            self?.configFileChanged()
        }
    }

    /// Order matters (hard rule 1):
    /// 1. undo anything an earlier run left changed (crash, or the watchdog was killed too);
    /// 2. start the watchdog, before Sleight changes anything;
    /// 3. only then apply settings that change the system.
    func start() {
        restoreLeftovers()
        watchdog.start()
        pointer.onChangedElsewhere = { [weak self] in self?.accelerationChangedElsewhere() }
        appWatcher.start()
        configWatcher.start()
        applyEffective()
        supervisor.start()
    }

    /// Called at quit. Puts back everything Sleight changed before the process ends.
    func stop() {
        configWatcher.stop()
        appWatcher.stop()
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

    /// The user's own "Reverse mouse wheel" (Settings, and the menu when no profile sets it).
    var reverseWheel: Bool {
        get { config.global.scroll.reverseWheel }
        set { update { $0.global.scroll.reverseWheel = newValue } }
    }

    /// Placeholder until Phase 3: shown greyed out in Settings, never changed from the UI.
    var smoothScrolling: Bool { config.global.scroll.smooth.enabled }

    /// The live value for the menu's checkmark; nil if acceleration is unavailable.
    var pointerAcceleration: Acceleration? { pointer.live }

    /// The menu toggle: flips what the user feels now, and saves it as Sleight's setting.
    /// Only offered while no profile sets acceleration (the menu greys it out otherwise).
    func togglePointerAcceleration() {
        guard !effective.profileSetsAcceleration, let wanted = pointer.settingForToggle() else { return }
        let applied = pointer.apply(wanted)
        saveManualAcceleration(applied)
    }

    // MARK: - Profiles (the Profiles window, 2d)

    /// Adds a profile and applies it at once. Returns its row ID, or nil if a profile for that
    /// app already exists or the file can't be written.
    func addProfile(_ profile: Profile) -> String? {
        guard configReadOnly == nil else { return nil }
        var id: String?
        update { id = $0.addProfile(profile) }
        return id
    }

    /// Changes one profile; it applies and is saved at once (decision Y1).
    func updateProfile(id: String, _ change: (inout Profile) -> Void) {
        guard configReadOnly == nil else { return }
        update { $0.updateProfile(id: id, change) }
    }

    func removeProfile(id: String) {
        guard configReadOnly == nil else { return }
        update { $0.removeProfile(id: id) }
    }

    // MARK: - Applying what's in effect

    /// Works out what applies now and applies it. Safe to call any number of times: only what
    /// differs actually changes anything.
    private func applyEffective() {
        let new = ProfileEngine.resolve(config, front: appWatcher.front)
        if new.profileName != effective.profileName {
            Log.app.notice("Profile now: \(new.profileName ?? "none", privacy: .public)")
        }
        effective = new

        scrollSettings.update(ScrollSettings(reverse: new.reverse))   // the tap sees it on the next scroll

        if new.profileSetsAcceleration {
            // The profile's value is never saved as the user's own setting.
            guard !userOverrodeProfileAcceleration else { return }
            _ = pointer.apply(new.acceleration, enforce: new.enforceAcceleration)
        } else {
            let applied = pointer.apply(new.acceleration)
            saveManualAcceleration(applied)   // e.g. "off" when the system is already off → "system"
        }
    }

    private func frontAppChanged() {
        userOverrodeProfileAcceleration = false
        applyEffective()
    }

    /// The user changed acceleration in System Settings while Sleight held it (not enforcing).
    private func accelerationChangedElsewhere() {
        if effective.profileSetsAcceleration {
            Log.app.notice("Acceleration changed outside Sleight; profile lets go until its app leaves the front")
            userOverrodeProfileAcceleration = true
        } else {
            saveManualAcceleration(.system)
        }
    }

    /// The user saved config.json (decision F1). Keeps the current config if the file can't be read.
    private func configFileChanged() {
        let reloaded = store.reload()
        configReadOnly = store.readOnlyReason
        guard let reloaded, reloaded != config else { return }
        Log.config.notice("Config file changed; reloaded (\(reloaded.profiles.count) profile(s))")
        config = reloaded
        applyEffective()
    }

    /// Saves the manual acceleration setting without re-applying (it's already applied).
    private func saveManualAcceleration(_ setting: AccelerationSetting) {
        guard config.global.pointer.acceleration != setting else { return }
        config.global.pointer.acceleration = setting
        save()
    }

    private func update(_ change: (inout SleightConfig) -> Void) {
        var new = config
        change(&new)
        guard new != config else { return }
        config = new
        save()
        applyEffective()
    }

    private func save() {
        do {
            try store.save(config)
        } catch {
            Log.config.error("Could not save config: \(error.localizedDescription, privacy: .public)")
        }
    }
}
