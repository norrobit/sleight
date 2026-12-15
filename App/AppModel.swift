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
/// Game Mode isn't set by Sleight any more (decision GG1): a game gets it from its launcher (2e),
/// which LauncherSupervisor makes, watches and checks.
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
    /// Game Mode launchers (2e): learning, making, checking.
    let launchers = LauncherSupervisor()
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
        launchers.onLearned = { [weak self] exe, details in self?.learned(exe: exe, details: details) }
        launchers.start()
        launchersFollowConfig()
    }

    /// Called at quit. Puts back everything Sleight changed before the process ends.
    func stop() {
        launchers.stop()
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

    /// The user's own "Smooth scrolling" (Phase 3). A profile can switch it on or off for its app.
    var smoothScrolling: Bool {
        get { config.global.scroll.smooth.enabled }
        set { update { $0.global.scroll.smooth.enabled = newValue } }
    }

    /// Step slider position, 0…9 (decision 3D-d). Saved as pixels; a hand edit between marks
    /// shows at the nearest mark.
    var smoothStepPosition: Int {
        get { SmoothScale.position(of: config.global.scroll.smooth.step, in: SmoothScale.steps) }
        set { update { $0.global.scroll.smooth.step = SmoothScale.steps[newValue.clamped(0, 9)] } }
    }

    /// Speed slider position, 0 (slow) … 9 (fast). Saved as the glide's milliseconds.
    var smoothSpeedPosition: Int {
        get { SmoothScale.position(of: config.global.scroll.smooth.durationMs, in: SmoothScale.durationsMs) }
        set { update { $0.global.scroll.smooth.durationMs = SmoothScale.durationsMs[newValue.clamped(0, 9)] } }
    }

    /// The preset the saved values are, or nil for Custom. Worked out, never saved.
    var smoothPreset: SmoothScale.Preset? {
        let smooth = config.global.scroll.smooth
        return SmoothScale.preset(step: smooth.step, durationMs: smooth.durationMs)
    }

    /// Picking a preset moves both sliders to its values.
    func applySmoothPreset(_ preset: SmoothScale.Preset) {
        update {
            $0.global.scroll.smooth.step = preset.step
            $0.global.scroll.smooth.durationMs = preset.durationMs
        }
    }

    /// macOS's pointer acceleration now, for Settings' read-only line; nil if it can't be read.
    /// Sleight has no setting of its own for it: profiles set it per app (2026-12-15).
    var pointerAcceleration: Acceleration? { pointer.live }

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

    /// The row of the profile for a Windows game, by exe name: for opening it from the menu or
    /// a notice.
    func rowID(forExe exe: String) -> String? {
        config.profileRows.first { row in
            row.entry.profile?.match.executableName?.caseInsensitiveCompare(exe) == .orderedSame
        }?.id
    }

    // MARK: - Launchers (2e)

    /// A game's launch details, learned from its normal run (N2), go into its profile; the
    /// launcher is then made or rewritten (K1).
    private func learned(exe: String, details: LaunchDetails) {
        guard configReadOnly == nil else {
            Log.launcher.error("Learned \(exe, privacy: .public), but config.json can't be written right now")
            return
        }
        guard let id = rowID(forExe: exe) else { return }
        updateProfile(id: id) { $0.launcher = details }
    }

    /// Launchers follow the profiles. None is removed while a profile can't be read: it might
    /// be that profile's.
    private func launchersFollowConfig() {
        launchers.profilesChanged(config.profiles, canRemove: config.skippedProfiles == 0 && configReadOnly == nil)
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

        // The tap sees it on the next scroll. Step and speed are global only (3F); the profile
        // only decides whether smoothing is on.
        let smooth = config.global.scroll.smooth.settings
        scrollSettings.update(ScrollSettings(reverse: new.reverse, smooth: new.smooth ? smooth : nil))

        if new.profileSetsAcceleration {
            guard !userOverrodeProfileAcceleration else { return }
            _ = pointer.apply(new.acceleration, enforce: new.enforceAcceleration)
        } else {
            _ = pointer.apply(.system)   // no profile setting it: macOS's own value, untouched
        }
    }

    private func frontAppChanged() {
        userOverrodeProfileAcceleration = false
        applyEffective()
    }

    /// The user changed acceleration in System Settings while a profile held it (not enforcing).
    private func accelerationChangedElsewhere() {
        guard effective.profileSetsAcceleration else { return }
        Log.app.notice("Acceleration changed outside Sleight; profile lets go until its app leaves the front")
        userOverrodeProfileAcceleration = true
    }

    /// The user saved config.json (decision F1). Keeps the current config if the file can't be read.
    private func configFileChanged() {
        let reloaded = store.reload()
        configReadOnly = store.readOnlyReason
        guard let reloaded, reloaded != config else { return }
        Log.config.notice("Config file changed; reloaded (\(reloaded.profiles.count) profile(s))")
        config = reloaded
        applyEffective()
        launchersFollowConfig()
    }

    private func update(_ change: (inout SleightConfig) -> Void) {
        var new = config
        change(&new)
        guard new != config else { return }
        config = new
        save()
        applyEffective()
        launchersFollowConfig()
    }

    private func save() {
        do {
            try store.save(config)
        } catch {
            Log.config.error("Could not save config: \(error.localizedDescription, privacy: .public)")
        }
    }
}

private extension Int {
    func clamped(_ low: Int, _ high: Int) -> Int { Swift.min(Swift.max(self, low), high) }
}
