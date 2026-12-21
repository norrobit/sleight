import AppKit
import SwiftUI

/// "Let Sleight check for updates?", shown once (decision U3; its own window rather than Sparkle's,
/// because that one offers automatic installs and names a menu item Sleight doesn't have).
/// UpdateQuestion decides when. Closing it counts as Don't Check.
@MainActor
final class UpdateQuestionWindowController {
    private let updates: Updates
    private var window: NSWindow?

    init(updates: Updates) {
        self.updates = updates
    }

    func show() {
        updates.questionShown()
        let view = UpdateQuestionView { [weak self] check in
            if check { self?.updates.setChecksAutomatically(true) }
            self?.window?.close()
        }
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = .preferredContentSize
        let window = NSWindow(contentViewController: hosting)
        window.title = "Sleight"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window
        WindowPresenter.bringToFront(window)
    }
}

struct UpdateQuestionView: View {
    /// true: Check Daily. false: Don't Check.
    let answer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Let Sleight check for updates?")
                .font(.headline)
            Text("Once a day, Sleight would ask GitHub if there's a new version. It sends its own version number, and GitHub sees your IP address, as any website does.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Nothing is installed until you click. You can change this in Settings.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Don't Check") { answer(false) }
                Button("Check Daily") { answer(true) }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 420)
    }
}
