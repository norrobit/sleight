import Observation

/// The app's state, shared by the menu and the windows. Owns the config, the tap and its supervisor.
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

    init(store: ConfigStore = ConfigStore()) {
        self.store = store
        let (config, outcome) = store.load()
        Log.config.notice("Config load: \(String(describing: outcome), privacy: .public)")
        self.config = config
        scrollSettings = ScrollSettingsBox(config.scrollSettings)
        supervisor = TapSupervisor(tap: ScrollTap(settings: scrollSettings))
    }

    func start() {
        supervisor.start()
    }

    func stop() {
        supervisor.stop()
    }

    // MARK: - Settings

    var reverseWheel: Bool {
        get { config.global.scroll.reverseWheel }
        set { update { $0.global.scroll.reverseWheel = newValue } }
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
