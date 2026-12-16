import AppKit
import SwiftUI

/// One profile's editor (2d): all its settings, and for a CrossOver game, Game Mode with its
/// setup steps (decisions P2 as amended, Z1, AA3; wording as in the approved mockup).
/// Every change is saved and applied at once (decision Y1).
struct ProfileEditorView: View {
    let model: AppModel
    let notifications: NotificationPermission
    let rowID: String
    let profile: Profile
    let isShadowed: Bool
    let readOnly: ConfigStore.ReadOnlyReason?

    /// The name being typed. Saved on Return or when the field loses focus, not per keystroke.
    @State private var name = ""
    @FocusState private var nameFocused: Bool
    /// Set while the "Turn off Game Mode?" alert is up (ZZ1).
    @State private var confirmingGameModeOff = false

    var body: some View {
        Form {
            if let readOnly {
                Section { Text(Self.readOnlyText(readOnly)).foregroundStyle(.secondary) }
            }
            if isShadowed {
                Section {
                    Text("Not used: another profile for this app comes first.")
                        .foregroundStyle(.secondary)
                }
            }

            // Decisions EE1, FF-a: the on/off switch first, with a caption that says what it does.
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Use this profile", isOn: enabled)
                    Text(Self.onOffCaption(profile, hasLauncher: hasLauncher))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section {
                TextField("Name", text: $name)
                    .focused($nameFocused)
                    .onSubmit(saveName)
                    .onChange(of: nameFocused) { _, focused in if !focused { saveName() } }
                LabeledContent("App", value: AppIcons.appName(for: profile))
            }

            Section("While in front") {
                // No Sleight-wide acceleration setting any more: leaving it out means macOS's own.
                Picker("Pointer acceleration", selection: choice(\.whileFront.pointer.acceleration)) {
                    choices(followLabel: "Same as macOS")
                }
                if profile.whileFront.pointer.acceleration != nil {
                    VStack(alignment: .leading, spacing: 2) {
                        Toggle("Enforce", isOn: enforce)
                        Text("Puts it back if anything changes it while the game is in front.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                Picker("Reverse mouse wheel", selection: choice(\.whileFront.scroll.reverse)) {
                    choices()
                }
                // Only on / off / Sleight's: step and speed are Sleight-wide (decision 3F).
                Picker("Smooth scrolling", selection: choice(\.whileFront.scroll.smooth)) {
                    choices()
                }
            }

            // Decision AA3: Game Mode only for CrossOver games, for now.
            if profile.isCrossOverGame {
                Section("While running") {
                    Toggle("Game Mode", isOn: gameMode)
                    if profile.whileRunning.gameMode == true {
                        GameModeSteps(profile: profile, launchers: model.launchers, notifications: notifications)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .disabled(readOnly != nil)
        .alert(LauncherText.turnOffTitle(profile: profile.displayName), isPresented: $confirmingGameModeOff) {
            Button("Turn Off", role: .destructive) { setGameMode(false) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(LauncherText.launcherToTrash(profile: profile.displayName))
        }
        .onAppear { name = profile.name ?? "" }
        // A hand edit of config.json renamed it: show the new name, unless the user is typing.
        .onChange(of: profile.name) { _, new in if !nameFocused { name = new ?? "" } }
    }

    // MARK: - Bindings

    @ViewBuilder private func choices(followLabel: String = "Same as Sleight") -> some View {
        Text(followLabel).tag(SettingChoice.sameAsSleight)
        Text("On").tag(SettingChoice.on)
        Text("Off").tag(SettingChoice.off)
    }

    private func choice(_ path: WritableKeyPath<Profile, Bool?>) -> Binding<SettingChoice> {
        Binding(get: { SettingChoice(profile[keyPath: path]) },
                set: { new in model.updateProfile(id: rowID) { $0[keyPath: path] = new.bool } })
    }

    private func choice(_ path: WritableKeyPath<Profile, Acceleration?>) -> Binding<SettingChoice> {
        Binding(get: { SettingChoice(profile[keyPath: path]) },
                set: { new in model.updateProfile(id: rowID) { $0[keyPath: path] = new.acceleration } })
    }

    /// On is the default, so "on" is saved as leaving the key out (decision EE1).
    private var enabled: Binding<Bool> {
        Binding(get: { profile.isEnabled },
                set: { on in model.updateProfile(id: rowID) { $0.enabled = on ? nil : false } })
    }

    /// Whether this game has a launcher in `~/Applications/Sleight/` right now.
    private var hasLauncher: Bool {
        profile.match.executableName.map { model.launchers.launcherURL(forExe: $0) != nil } ?? false
    }

    /// The caption under the on/off switch (decision FF-a).
    static func onOffCaption(_ profile: Profile, hasLauncher: Bool) -> String {
        if profile.isEnabled { return "Sleight applies these settings while the app is in front." }
        if hasLauncher {
            return "Off: Sleight doesn't apply these settings. The launcher still starts \(profile.displayName) with Game Mode."
        }
        return "Off: Sleight doesn't apply these settings."
    }

    /// Enforce is on by default (decision G1), so "on" is saved as leaving the key out.
    private var enforce: Binding<Bool> {
        Binding(get: { profile.whileFront.pointer.enforce ?? true },
                set: { on in model.updateProfile(id: rowID) { $0.whileFront.pointer.enforce = on ? nil : false } })
    }

    /// Turning it off while a launcher exists asks first, since the launcher goes to the Trash
    /// (ZZ1; the launcher is removed when the profiles change).
    private var gameMode: Binding<Bool> {
        Binding(get: { profile.whileRunning.gameMode == true },
                set: { on in
                    if !on && hasLauncher {
                        confirmingGameModeOff = true
                    } else {
                        setGameMode(on)
                    }
                })
    }

    /// Off is saved as leaving the key out, so the file stays as short as the user would write it.
    /// The learned launch details stay: turning it back on makes the launcher again at once.
    private func setGameMode(_ on: Bool) {
        model.updateProfile(id: rowID) { $0.whileRunning.gameMode = on ? true : nil }
    }

    /// An empty name falls back to the app's own name, shown in the field too (decision KK1).
    private func saveName() {
        var new = name.trimmingCharacters(in: .whitespaces)
        if new.isEmpty {
            new = profile.defaultName(appName: AppIcons.installedAppName(bundleID: profile.match.bundleID))
            name = new
        }
        guard new != profile.name else { return }
        model.updateProfile(id: rowID) { $0.name = new }
    }

    private static func readOnlyText(_ reason: ConfigStore.ReadOnlyReason) -> String {
        switch reason {
        case .newerSchema: "config.json is from a newer version of Sleight. Profiles can't be changed here."
        case .unreadable(let line?): "config.json can't be read right now (around line \(line)). Changes are paused until it's fixed."
        case .unreadable(nil): "config.json can't be read right now. Changes are paused until it's fixed."
        }
    }
}

// MARK: - Game Mode steps

/// The setup steps for a game's Game Mode launcher (decisions P2 amended, U1, step colours, B1).
/// Numbered, each with a status line: green when done, grey while waiting, red for a problem.
/// Step 4's line is the launcher's ongoing state: working, not checked, or broken (B1).
/// Once all four are green, they collapse to one line (decision 4A-5).
struct GameModeSteps: View {
    let profile: Profile
    let launchers: LauncherSupervisor
    let notifications: NotificationPermission

    private var gameName: String { profile.displayName }
    private var exe: String { profile.match.executableName ?? "" }
    private var launcherURL: URL? { launchers.launcherURL(forExe: exe) }
    private var launcherName: String { LauncherIdentity.displayName(profileName: gameName) }

    var body: some View {
        Group {
            if let launcherURL, isFinished {
                finishedLine(launcherURL)
            } else {
                notificationStep
                learnStep
                launcherStep
                checkStep
            }
        }
        .onAppear { notifications.refresh() }
        // The user may have changed it in System Settings while Sleight was in the background.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            notifications.refresh()
        }
    }

    private var isFinished: Bool {
        GameModeSetup.isFinished(notificationsAllowed: notifications.status == .allowed,
                                 learned: profile.launcher != nil,
                                 launcherMade: launcherURL != nil,
                                 health: launchers.health(forExe: exe))
    }

    /// Setup done: one line with no number, the launcher's state and Show in Finder (4A-5).
    private func finishedLine(_ launcherURL: URL) -> some View {
        StepRow(number: nil, title: "Launcher ready: \(launcherName)",
                status: LauncherText.stepFour(launchers.health(forExe: exe), dateText: Self.dateText),
                state: .done) {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([launcherURL]) }
        }
    }

    @ViewBuilder private var learnStep: some View {
        let title = "Start \(gameName) once the usual way, from Steam or CrossOver."
        if profile.launcher != nil {
            StepRow(number: 2, title: title, status: "Learned.", state: .done)
        } else {
            StepRow(number: 2, title: title, status: "Waiting for the game…", state: .waiting)
        }
    }

    @ViewBuilder private var launcherStep: some View {
        if let launcherURL {
            StepRow(number: 3, title: "Launcher ready: \(launcherName)", status: "You can drag it to the Dock.", state: .done) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([launcherURL]) }
            }
        } else if profile.launcher != nil, launchers.failedToMake(exe: exe) {
            StepRow(number: 3, title: "Launcher: \(launcherName)", status: "Couldn't be made.", state: .problem)
        } else {
            StepRow(number: 3, title: "Launcher: \(launcherName)", status: "Made after step 2.", state: .waiting)
        }
    }

    @ViewBuilder private var checkStep: some View {
        let title = "Start the game from the launcher."
        if launcherURL == nil {
            StepRow(number: 4, title: title, status: "Waiting…", state: .waiting)
        } else {
            let health = launchers.health(forExe: exe)
            StepRow(number: 4, title: title, status: LauncherText.stepFour(health, dateText: Self.dateText),
                    state: Self.state(for: health))
        }
    }

    private static func state(for health: LauncherHealth) -> StepRow<EmptyView>.State {
        switch health {
        case .working: .done
        case .waiting, .notChecked: .waiting
        case .broken: .problem
        }
    }

    /// "15 Dec 2026" in English; the order follows the user's region.
    private static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("dMMMy")
        return formatter.string(from: date)
    }

    @ViewBuilder private var notificationStep: some View {
        switch notifications.status {
        case .allowed:
            StepRow(number: 1, title: "Allow notifications", status: "Allowed.", state: .done)
        case .denied:
            // Counts as finished (decided 2026-12-15), but not done: grey, not green.
            StepRow(number: 1, title: "Allow notifications",
                    status: "Not allowed. Problems will show in Sleight's menu only.", state: .waiting)
        case .notAsked, .unknown:
            StepRow(number: 1, title: "Allow notifications", status: "Not allowed yet.", state: .waiting) {
                Button("Allow Notifications") { notifications.request() }
                    .disabled(notifications.status == .unknown)
            }
        }
    }
}

/// One numbered step, or with no number, the line a finished setup collapses to (4A-5).
struct StepRow<Trailing: View>: View {
    enum State { case done, waiting, problem }

    let number: Int?
    let title: String
    let status: String
    let state: State
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let number {
                Text("\(number).")
                    .monospacedDigit()
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fixedSize(horizontal: false, vertical: true)
                Text(status)
                    .font(.callout)
                    .foregroundStyle(color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            trailing
        }
        .accessibilityElement(children: .combine)
    }

    /// macOS's own colours, so they follow light/dark mode and accessibility settings.
    private var color: Color {
        switch state {
        case .done: .green
        case .waiting: .secondary
        case .problem: .red
        }
    }
}

extension StepRow where Trailing == EmptyView {
    init(number: Int?, title: String, status: String, state: State) {
        self.init(number: number, title: title, status: status, state: state) { EmptyView() }
    }
}
