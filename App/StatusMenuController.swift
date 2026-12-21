import AppKit

/// The menu bar icon and its menu (decided 2026-12-14, changed 2026-12-15):
///   [status line, only when something's wrong]
///   [Update Available: ‹version›…, while a new version is waiting (U4)]
///   [Game Mode On / Not Working / Off: ‹profile›, with a second line, while a Game Mode game runs (2e, A2, M3)]
///   [Profile: ‹name›, only while a profile is in control (2b, decision E1), and no Game Mode
///    line names it already (4A-7)]
///   Profiles…                (2d)
///   Settings…
///   [Debug builds: Kill Tap, Stall Next Scroll]
///   About Sleight            (4b, decision 4B-1)
///   Quit Sleight
///
/// Reverse Mouse Wheel and Pointer Acceleration left the menu (Grimm, 2026-12-15): settings live
/// in Settings and the profiles, and the menu shows state. The menu is rebuilt each time it opens
/// (`menuNeedsUpdate`), so it always shows the current state without having to observe anything.
/// The icon is filled while a launcher-started game has Game Mode on (HH2), and has a red dot
/// while an update is waiting (U4).
@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let updates: Updates
    private let openSettings: () -> Void
    private let openProfiles: () -> Void
    private let openOnboarding: () -> Void
    private let openAbout: () -> Void
    private let openProfile: (String) -> Void
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private var updateDot: UpdateDotView?
    /// The Game Mode lines in the open menu, kept to recolour them on highlight.
    private var gameItems: [(item: NSMenuItem, line: LauncherSupervisor.MenuLine)] = []

    init(model: AppModel, updates: Updates, openSettings: @escaping () -> Void, openProfiles: @escaping () -> Void,
         openOnboarding: @escaping () -> Void, openAbout: @escaping () -> Void,
         openProfile: @escaping (_ exe: String) -> Void) {
        self.model = model
        self.updates = updates
        self.openSettings = openSettings
        self.openProfiles = openProfiles
        self.openOnboarding = openOnboarding
        self.openAbout = openAbout
        self.openProfile = openProfile
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        setIcon()
        model.launchers.onIconChange = { [weak self] in self?.setIcon() }
        updates.onChange = { [weak self] in self?.setIcon() }
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let gameLines = gameModeLines()
        let topLines = [statusLine(), updateLine()].compactMap { $0 } + gameLines + [profileLine()].compactMap { $0 }
        topLines.forEach(menu.addItem)
        if !topLines.isEmpty { menu.addItem(.separator()) }

        menu.addItem(item("Profiles…", #selector(showProfiles)))
        menu.addItem(item("Settings…", #selector(showSettings), key: ","))

        #if DEBUG
        menu.addItem(.separator())
        menu.addItem(item("Debug: Kill Tap", #selector(debugKillTap)))
        menu.addItem(item("Debug: Stall Next Scroll (3 s)", #selector(debugStallNextScroll)))
        #endif

        menu.addItem(.separator())
        menu.addItem(item("About Sleight", #selector(showAbout)))
        menu.addItem(item("Quit Sleight", #selector(quit), key: "q"))
    }

    // MARK: - Items

    /// The line at the top, shown only when Sleight isn't working.
    private func statusLine() -> NSMenuItem? {
        switch model.supervisor.health {
        case .running:
            return nil
        case .needsPermission:
            // Clicking it reopens the onboarding window.
            return item(PermissionName.current.menuNeeded, #selector(showOnboarding))
        case .tapUnavailable:
            // Nothing to click: Sleight retries on its own every few seconds.
            let line = NSMenuItem(title: "Scroll Handling Unavailable", action: nil, keyEquivalent: "")
            line.isEnabled = false
            return line
        }
    }

    /// Clicking it opens Sparkle's update window (U4).
    private func updateLine() -> NSMenuItem? {
        updates.availableVersion.map { item(UpdateText.menuTitle(version: $0), #selector(showUpdate)) }
    }

    /// Decision A2: while a Game Mode game runs, a clickable line names its state, with a short
    /// second line; clicking opens its profile. Decision M3 colours the second line: green when
    /// Game Mode is on, red when it isn't working, grey when the game was started without its
    /// launcher. The two lines are one styled title rather than `subtitle`, because a subtitle
    /// can't be coloured (and it needs macOS 14.4).
    private func gameModeLines() -> [NSMenuItem] {
        gameItems = model.launchers.menuLines.map { line in
            let item = item(LauncherText.menuTitle(line.state, profile: line.profileName), #selector(showGameProfile(_:)))
            item.representedObject = line.exe
            item.attributedTitle = gameModeTitle(line, highlighted: false)
            return (item, line)
        }
        return gameItems.map(\.item)
    }

    /// The two-line title. While the pointer is on the line, both lines turn the menu's
    /// highlighted text colour (white): explicit colours would otherwise stay red or green on
    /// the blue highlight and become hard to read.
    private func gameModeTitle(_ line: LauncherSupervisor.MenuLine, highlighted: Bool) -> NSAttributedString {
        let second: NSColor = switch line.state {
        case .on: .systemGreen
        case .notWorking: .systemRed
        case .off: .secondaryLabelColor
        }
        let text = NSMutableAttributedString(
            string: LauncherText.menuTitle(line.state, profile: line.profileName),
            attributes: [.font: NSFont.menuFont(ofSize: 0),
                         .foregroundColor: highlighted ? NSColor.selectedMenuItemTextColor : NSColor.labelColor])
        text.append(NSAttributedString(
            string: "\n" + LauncherText.menuSubtitle(line.state),
            attributes: [.font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
                         .foregroundColor: highlighted ? NSColor.selectedMenuItemTextColor : second]))
        return text
    }

    /// Swaps the Game Mode lines between their colours and white as the highlight moves.
    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        for (gameItem, line) in gameItems {
            gameItem.attributedTitle = gameModeTitle(line, highlighted: gameItem === item)
        }
    }

    /// "Profile: ‹name›", grey and not clickable, while a profile is in control (decision E1).
    /// Call after `gameModeLines()`, which it reads to avoid naming the same profile twice (4A-7).
    private func profileLine() -> NSMenuItem? {
        guard let name = model.effective.profileName,
              LauncherText.menuShowsProfileLine(profile: name, gameModeProfiles: gameItems.map(\.line.profileName))
        else { return nil }
        let line = NSMenuItem(title: "Profile: \(name)", action: nil, keyEquivalent: "")
        line.isEnabled = false
        return line
    }

    // MARK: - Icon

    /// The mouse with its axis (decision 4B-3, MenuBarIcon), filled while a launcher-started game
    /// has Game Mode on (decision HH2), with a red dot while an update is waiting (U4).
    private func setIcon() {
        guard let button = statusItem.button else { return }
        let updateWaiting = updates.availableVersion != nil
        button.image = MenuBarIcon.image(gameModeOn: model.launchers.iconFilled, updateWaiting: updateWaiting)
        if updateWaiting, updateDot == nil {
            let dot = UpdateDotView(in: button)
            button.addSubview(dot)
            updateDot = dot
        } else if !updateWaiting {
            updateDot?.removeFromSuperview()
            updateDot = nil
        }
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    // MARK: - Actions

    @objc private func showGameProfile(_ sender: NSMenuItem) {
        guard let exe = sender.representedObject as? String else { return }
        openProfile(exe)
    }

    @objc private func showUpdate() {
        updates.showUpdate()
    }

    @objc private func showSettings() {
        openSettings()
    }

    @objc private func showProfiles() {
        openProfiles()
    }

    @objc private func showOnboarding() {
        openOnboarding()
    }

    @objc private func showAbout() {
        openAbout()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }

    #if DEBUG
    @objc private func debugKillTap() {
        model.supervisor.tap.debugKill()
        Log.tap.notice("Debug: tap killed from the menu")
    }

    @objc private func debugStallNextScroll() {
        model.supervisor.tap.debugStallNextScroll()
        Log.tap.notice("Debug: next scroll will stall the tap for 3 s")
    }
    #endif
}
