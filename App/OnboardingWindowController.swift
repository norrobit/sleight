import AppKit
import SwiftUI

/// The small window shown at launch whenever the Accessibility permission is missing
/// (decided 2026-12-14). It never closes by itself: once access is granted, the button
/// becomes "Done" and the user closes it.
@MainActor
final class OnboardingWindowController {
    private let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) {
        self.model = model
    }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        WindowPresenter.bringToFront(window)
    }

    private func close() {
        window?.close()
    }

    private func makeWindow() -> NSWindow {
        let view = OnboardingView(supervisor: model.supervisor, onDone: { [weak self] in self?.close() })
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = .preferredContentSize
        let window = NSWindow(contentViewController: hosting)
        window.title = "Sleight"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}

struct OnboardingView: View {
    let supervisor: TapSupervisor
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sleight needs \(PermissionName.current.inSentence)")
                .font(.headline)
            Text("To reverse the mouse wheel, Sleight changes scroll events as they happen. macOS only lets apps do that with \(PermissionName.current.inSentence).")
                .fixedSize(horizontal: false, vertical: true)
            Text("Turn on Sleight in System Settings.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text(statusText)
                    .foregroundStyle(.secondary)
                Spacer()
                // Granted: "Done" replaces "Open System Settings", which has no use any more.
                // If access is revoked while the window is open, it switches back.
                if supervisor.health == .running {
                    Button("Done", action: onDone)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Open System Settings") {
                        AccessibilityPermission.requestPrompt()
                        AccessibilityPermission.openSystemSettings()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 420)
    }

    private var statusText: String {
        switch supervisor.health {
        case .running: "Access granted."
        case .needsPermission: "Waiting for access…"
        case .tapUnavailable: "Access granted, but scroll handling couldn't start."
        }
    }
}
