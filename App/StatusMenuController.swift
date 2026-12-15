import AppKit
import Observation

/// The menu bar icon and its menu (decided 2026-12-14):
///   [status line, only when something's wrong]
///   [Profile: ‹name›, only while a profile is in control (2b, decision E1)]
///   [Game Mode On: ‹profiles›, or Game Mode unavailable: needs Xcode (2c, decisions H2, I1)]
///   Reverse Mouse Wheel ✓
///   Pointer Acceleration ✓   (2a, decision B1: checked = acceleration on, as in System Settings)
///   Settings…
///   [Debug builds: Kill Tap, Stall Next Scroll]
///   Quit Sleight
///
/// The menu is rebuilt each time it opens (`menuNeedsUpdate`), so it always shows the current state
/// without having to observe anything. The icon does observe: it's filled while Game Mode is
/// on (decision H2, option A), so that shows without opening the menu.
@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let openSettings: () -> Void
    private let openOnboarding: () -> Void
    private let statusItem: NSStatusItem
    private let menu = NSMenu()

    init(model: AppModel, openSettings: @escaping () -> Void, openOnboarding: @escaping () -> Void) {
        self.model = model
        self.openSettings = openSettings
        self.openOnboarding = openOnboarding
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        observeIcon()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let topLines = [statusLine(), profileLine(), gameModeLine()].compactMap { $0 }
        topLines.forEach(menu.addItem)
        if !topLines.isEmpty { menu.addItem(.separator()) }

        // Decision E1: an item the active profile sets is greyed out and shows what's in effect.
        let effective = model.effective
        let reverse = item("Reverse Mouse Wheel", #selector(toggleReverse))
        reverse.state = effective.reverse ? .on : .off
        reverse.isEnabled = !effective.profileSetsReverse
        menu.addItem(reverse)

        // Re-read first: the user may have changed it in System Settings since the last look.
        model.pointer.refresh()
        let acceleration = item("Pointer Acceleration", #selector(togglePointerAcceleration))
        if let live = model.pointerAcceleration {
            acceleration.state = live == .on ? .on : .off
            acceleration.isEnabled = !effective.profileSetsAcceleration
        } else {
            // Can't be read on this Mac: shown greyed out, never an error (hard rule 7).
            acceleration.isEnabled = false
        }
        menu.addItem(acceleration)

        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(showSettings), key: ","))

        #if DEBUG
        menu.addItem(.separator())
        menu.addItem(item("Debug: Kill Tap", #selector(debugKillTap)))
        menu.addItem(item("Debug: Stall Next Scroll (3 s)", #selector(debugStallNextScroll)))
        #endif

        menu.addItem(.separator())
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

    /// "Profile: ‹name›", grey and not clickable, while a profile is in control (decision E1).
    private func profileLine() -> NSMenuItem? {
        guard let name = model.effective.profileName else { return nil }
        let line = NSMenuItem(title: "Profile: \(name)", action: nil, keyEquivalent: "")
        line.isEnabled = false
        return line
    }

    /// Game Mode, grey and not clickable, while a game wants it (decisions H2, I1).
    private func gameModeLine() -> NSMenuItem? {
        let title: String
        switch model.gameMode.state {
        case .idle:
            return nil
        case .on(let names):
            title = "Game Mode On: \(names.joined(separator: ", "))"
        case .unavailable(_, let needsXcode):
            title = needsXcode ? "Game Mode unavailable: needs Xcode" : "Game Mode unavailable"
        }
        let line = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        line.isEnabled = false
        return line
    }

    // MARK: - Icon

    /// Placeholder mouse until the Phase 4 design pass: outline normally, filled while Game Mode
    /// is on (decision H2, option A). Template image: macOS tints it for any menu bar.
    private func observeIcon() {
        let on = withObservationTracking {
            model.gameMode.isOn
        } onChange: { [weak self] in
            // Called just before the change lands; look again once it has.
            Task { @MainActor in self?.observeIcon() }
        }
        let image = NSImage(systemSymbolName: on ? "computermouse.fill" : "computermouse",
                            accessibilityDescription: on ? "Sleight, Game Mode on" : "Sleight")
        image?.isTemplate = true
        statusItem.button?.image = image
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    // MARK: - Actions

    @objc private func toggleReverse() {
        model.reverseWheel.toggle()
    }

    @objc private func togglePointerAcceleration() {
        model.togglePointerAcceleration()
    }

    @objc private func showSettings() {
        openSettings()
    }

    @objc private func showOnboarding() {
        openOnboarding()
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
