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
                Picker("Pointer acceleration", selection: choice(\.whileFront.pointer.acceleration)) {
                    choices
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
                    choices
                }
                VStack(alignment: .leading, spacing: 2) {
                    Picker("Smooth scrolling", selection: choice(\.whileFront.scroll.smooth)) {
                        choices
                    }
                    .disabled(true)   // placeholder until Phase 3
                    Text("Not built yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            // Decision AA3: Game Mode only for CrossOver games, for now.
            if profile.isCrossOverGame {
                Section("While running") {
                    Toggle("Game Mode", isOn: gameMode)
                    if profile.whileRunning.gameMode == true {
                        GameModeSteps(gameName: profile.displayName, notifications: notifications)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .disabled(readOnly != nil)
        .onAppear { name = profile.name ?? "" }
        // A hand edit of config.json renamed it: show the new name, unless the user is typing.
        .onChange(of: profile.name) { _, new in if !nameFocused { name = new ?? "" } }
    }

    // MARK: - Bindings

    @ViewBuilder private var choices: some View {
        Text("Same as Sleight").tag(SettingChoice.sameAsSleight)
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

    /// Whether this game has a launcher. Launchers are built in 2e; until then, never.
    private var hasLauncher: Bool { false }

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

    /// Off is saved as leaving the key out, so the file stays as short as the user would write it.
    private var gameMode: Binding<Bool> {
        Binding(get: { profile.whileRunning.gameMode == true },
                set: { on in model.updateProfile(id: rowID) { $0.whileRunning.gameMode = on ? true : nil } })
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

/// The setup steps for a game's Game Mode launcher (decisions P2 amended, U1, step colours).
/// Numbered, each with a status line: green when done, grey while waiting, red for a problem.
///
/// In 2d only step 1 can be done; steps 2–4 wait for the launcher, built in 2e.
struct GameModeSteps: View {
    let gameName: String
    let notifications: NotificationPermission

    var body: some View {
        Group {
            notificationStep
            StepRow(number: 2, title: "Start \(gameName) once the usual way, from Steam or CrossOver.",
                    status: "Waiting for the game…", state: .waiting)
            StepRow(number: 3, title: "Launcher: \(gameName) (Game Mode)",
                    status: "Made after step 2.", state: .waiting)
            StepRow(number: 4, title: "Start the game from the launcher.",
                    status: "Waiting…", state: .waiting)
        }
        .onAppear { notifications.refresh() }
        // The user may have changed it in System Settings while Sleight was in the background.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            notifications.refresh()
        }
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

/// One numbered step.
struct StepRow<Trailing: View>: View {
    enum State { case done, waiting, problem }

    let number: Int
    let title: String
    let status: String
    let state: State
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(number).")
                .monospacedDigit()
                .foregroundStyle(color)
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
    init(number: Int, title: String, status: String, state: State) {
        self.init(number: number, title: title, status: status, state: state) { EmptyView() }
    }
}
