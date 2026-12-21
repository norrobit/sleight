import AppKit
import SwiftUI

/// The General pane (decided 2026-12-14): reverse mouse wheel, launch at login, Accessibility status.
/// 3c gives smooth scrolling its own group: presets, two plain sliders and a live preview
/// (decision 3D-d, 2026-12-15).
/// 2e adds pointer acceleration as a read-only line: macOS's value, set in System Settings or per
/// profile, never by a Sleight-wide setting (Grimm, 2026-12-15).
/// 4a: launch at login and the permission share one group with no header (decision 4A-3).
/// Updates have their own group at the bottom (U5).
/// Native grouped form, no custom styling: a clean Mac utility first.
struct SettingsView: View {
    @Bindable var model: AppModel
    let updates: Updates

    var body: some View {
        Form {
            Section {
                Toggle("Reverse mouse wheel", isOn: $model.reverseWheel)
                VStack(alignment: .leading, spacing: 2) {
                    LabeledContent("Pointer acceleration") {
                        Text(accelerationValue).foregroundStyle(.secondary)
                    }
                    Text("Change it in System Settings. A profile can set it for one app while that app is in front.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            SmoothScrollingSection(model: model)

            Section {
                Toggle("Launch at login", isOn: Binding(
                    get: { model.launchAtLogin.isEnabled || model.launchAtLogin.needsApproval },
                    set: { model.launchAtLogin.set($0) }
                ))
                if model.launchAtLogin.needsApproval {
                    Text("Allow Sleight in System Settings.")
                        .foregroundStyle(.secondary)
                }
                LabeledContent(PermissionName.current.name) {
                    HStack {
                        Text(accessibilityStatus)
                            .foregroundStyle(.secondary)
                        if model.supervisor.health == .needsPermission {
                            Button("Open System Settings") {
                                AccessibilityPermission.requestPrompt()
                                AccessibilityPermission.openSystemSettings()
                            }
                        }
                    }
                }
            }

            UpdatesSection(updates: updates)
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        // Re-read when shown: the user may have changed it in System Settings since.
        .onAppear { model.pointer.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.pointer.refresh()
        }
    }

    /// macOS's value now. Shown as unavailable if it can't be read (hard rule 7).
    private var accelerationValue: String {
        switch model.pointerAcceleration {
        case .on: "On"
        case .off: "Off"
        case nil: "Unavailable"
        }
    }

    private var accessibilityStatus: String {
        switch model.supervisor.health {
        case .running: "Granted"
        case .needsPermission: "Not granted"
        case .tapUnavailable: "Granted, but scroll handling couldn't start"
        }
    }
}

/// Updates' group (U5): the switch, and the running version with Check Now. The answer shows under
/// the version; a window only opens when there's an update.
private struct UpdatesSection: View {
    let updates: Updates

    var body: some View {
        Section {
            Toggle("Check for updates automatically", isOn: Binding(
                get: { updates.checksAutomatically },
                set: { updates.setChecksAutomatically($0) }
            ))
            LabeledContent {
                Button("Check Now") { updates.checkNow() }
                    .disabled(updates.status == .checking)
            } label: {
                Text("Version \(updates.currentVersion)")
                Text(UpdateText.settings(updates.status))
            }
        }
        .disabled(!updates.isAvailable)
    }
}

/// Smooth scrolling's group (decision 3D-d): the switch, then, while it's on, presets above two
/// plain sliders (always visible) and a preview to try them in. No Restore Defaults button: the
/// Standard preset is the defaults (Grimm, 2026-12-15). Off, the group is only its switch; the
/// values are kept.
private struct SmoothScrollingSection: View {
    @Bindable var model: AppModel

    var body: some View {
        Section {
            Toggle("Smooth scrolling", isOn: $model.smoothScrolling)
            if model.smoothScrolling {
                Picker("Feel", selection: preset) {
                    ForEach(SmoothScale.Preset.allCases, id: \.self) { preset in
                        Text(preset.title).tag(Optional(preset))
                    }
                    Text("Custom").tag(SmoothScale.Preset?.none)
                }
                .pickerStyle(.segmented)

                TickedSlider(title: "Step", position: $model.smoothStepPosition,
                             low: "Short", high: "Long", allEndWords: Self.endWords)
                TickedSlider(title: "Speed", position: $model.smoothSpeedPosition,
                             low: "Slow", high: "Fast", allEndWords: Self.endWords)

                SmoothPreview()
            }
        }
    }

    /// Every slider's end words. Each end is as wide as the widest of them, so the two tracks
    /// start and end at the same place (decision 4A-1).
    private static let endWords = ["Short", "Long", "Slow", "Fast"]

    /// Picking a preset moves the sliders. "Custom" isn't a value of its own: it shows whenever
    /// the sliders aren't on a preset, so picking it by hand changes nothing.
    private var preset: Binding<SmoothScale.Preset?> {
        Binding(get: { model.smoothPreset },
                set: { new in if let new { model.applySmoothPreset(new) } })
    }
}

/// A plain slider that snaps to 10 tick marks, with a word at each end (like System Settings'
/// Tracking speed). No numbers: the preview shows what a position does.
private struct TickedSlider: View {
    let title: String
    @Binding var position: Int
    let low: String
    let high: String
    /// The end words of every slider in the group, for the shared width (4A-1).
    let allEndWords: [String]

    var body: some View {
        LabeledContent(title) {
            Slider(value: Binding(get: { Double(position) }, set: { position = Int($0.rounded()) }),
                   in: 0...9, step: 1) {
                Text(title)
            } minimumValueLabel: {
                endWord(low, alignment: .trailing)
            } maximumValueLabel: {
                endWord(high, alignment: .leading)
            }
            .labelsHidden()
        }
    }

    /// The word, in a box as wide as the widest end word: the hidden words give the box its
    /// width, so it follows the font (and any later renaming) instead of a number in points.
    private func endWord(_ word: String, alignment: Alignment) -> some View {
        // Styled on the Text itself, as before 4a: styled on the stack, the Slider drew the
        // words darker.
        ZStack(alignment: alignment) {
            ForEach(allEndWords, id: \.self) { Text($0).font(.caption).hidden() }
            Text(word).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// The live preview (3E-a): numbered lines, 22 pt apart, so the distance of one notch can be
/// counted. Scrolling here goes through Sleight's own Smoother like anywhere else; no profile
/// applies while Sleight's window is in front, so it shows Sleight's own settings.
/// It starts at Line 1 whenever the window opens (SettingsWindowController makes a fresh view).
private struct SmoothPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(1...200, id: \.self) { line in
                        Text("Line \(line)")
                            .frame(maxWidth: .infinity, minHeight: 22, maxHeight: 22, alignment: .leading)
                            .padding(.horizontal, 8)
                    }
                }
            }
            .frame(height: 132)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color(nsColor: .separatorColor)))
            Text("Scroll here with the mouse wheel to try the settings.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

private extension SmoothScale.Preset {
    /// Placeholder names until Grimm picks them (3c).
    var title: String {
        switch self {
        case .soft: "Soft"
        case .standard: "Standard"
        case .far: "Far"
        }
    }
}
