import SwiftUI

/// The General pane (decided 2026-12-14): reverse mouse wheel, launch at login, Accessibility status.
/// Native grouped form, no custom styling: a clean Mac utility first.
struct SettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Reverse mouse wheel", isOn: $model.reverseWheel)
            } footer: {
                Text("Trackpads and Magic Mouse keep the system's scroll direction.")
                    .foregroundStyle(.secondary)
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
    }

    private var accessibilityStatus: String {
        switch model.supervisor.health {
        case .running: "Granted"
        case .needsPermission: "Not granted"
        case .tapUnavailable: "Granted, but scroll handling couldn't start"
        }
    }
}
