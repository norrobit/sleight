import AppKit
import SwiftUI

/// The General pane (decided 2026-12-14): reverse mouse wheel, launch at login, Accessibility status.
/// 2b adds a greyed-out "Smooth scrolling" placeholder until Phase 3 (decided 2026-12-15).
/// 2e adds pointer acceleration as a read-only line: macOS's value, set in System Settings or per
/// profile, never by a Sleight-wide setting (Grimm, 2026-12-15).
/// Native grouped form, no custom styling: a clean Mac utility first.
struct SettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Reverse mouse wheel", isOn: $model.reverseWheel)
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Smooth scrolling", isOn: .constant(model.smoothScrolling))
                        .disabled(true)
                    Text("Not built yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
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

            Section {
                Toggle("Launch at login", isOn: Binding(
                    get: { model.launchAtLogin.isEnabled || model.launchAtLogin.needsApproval },
                    set: { model.launchAtLogin.set($0) }
                ))
                if model.launchAtLogin.needsApproval {
                    Text("Allow Sleight in System Settings.")
                        .foregroundStyle(.secondary)
                }
            }

            Section("Permissions") {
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
