import AppKit

/// Wires the pieces together at launch and tears the tap down at quit.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var statusMenu: StatusMenuController?
    private var settingsWindow: SettingsWindowController?
    private var profilesWindow: ProfilesWindowController?
    private var onboardingWindow: OnboardingWindowController?
    private let aboutWindow = AboutWindowController()
    private var notices: LauncherNotices?
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        installQuitSignals()
        let model = AppModel()
        let settingsWindow = SettingsWindowController(model: model)
        let profilesWindow = ProfilesWindowController(model: model, notifications: NotificationPermission())
        let onboardingWindow = OnboardingWindowController(model: model)
        // A game's profile, opened from its menu line or a notice (2e, A2 and N1).
        let openProfile: (String) -> Void = { [weak model] exe in
            guard let model else { return }
            if let row = model.rowID(forExe: exe) {
                profilesWindow.show(selecting: row)
            } else {
                profilesWindow.show()
            }
        }
        let notices = LauncherNotices(openProfile: openProfile)
        model.launchers.onNotice = { notices.post($0) }
        statusMenu = StatusMenuController(
            model: model,
            openSettings: { settingsWindow.show() },
            openProfiles: { profilesWindow.show() },
            openOnboarding: { onboardingWindow.show() },
            openAbout: { [aboutWindow] in aboutWindow.show() },
            openProfile: openProfile
        )
        self.notices = notices
        self.model = model
        self.settingsWindow = settingsWindow
        self.profilesWindow = profilesWindow
        self.onboardingWindow = onboardingWindow

        model.start()

        // Decided 2026-12-14: whenever the permission is missing at launch, show the onboarding window.
        if model.supervisor.health == .needsPermission {
            onboardingWindow.show()
        }
    }

    /// A main menu that is never shown, only there for its keyboard shortcut.
    ///
    /// An app without a Dock icon has no menu bar, but while it's active its main menu still
    /// handles key equivalents. Without one, ⌘W did nothing in Sleight's windows (found by Grimm
    /// 2026-12-15). Only Close: no ⌘Q here, so closing a window can never quit Sleight by accident.
    private func installMainMenu() {
        let mainMenu = NSMenu()

        // AppKit treats the first item as the app menu; it must exist, even empty.
        let appMenuItem = NSMenuItem()
        appMenuItem.submenu = NSMenu()
        mainMenu.addItem(appMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        // nil target: goes to the key window (responder chain), which closes itself.
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    /// Turns the polite "please exit" signals into a normal quit, so the restore in
    /// `applicationWillTerminate` runs (hard rule 1). By default each of these would end the
    /// process on the spot:
    /// - SIGTERM: `kill <pid>`, `killall Sleight`, Activity Monitor's Quit.
    /// - SIGINT: Ctrl-C when started from a terminal.
    /// - SIGHUP: that terminal closing.
    /// SIGKILL (Force Quit, `kill -9`) and crashes can't be caught: the watchdog covers those.
    private func installQuitSignals() {
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)   // stop the default "end now", so the source below gets it
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {
                Log.app.notice("Signal \(number) received; quitting normally")
                MainActor.assumeIsolated { NSApp.terminate(nil) }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.stop()
    }
}
