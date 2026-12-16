import AppKit
import SwiftUI

/// The About window (decision 4B-1), opened from "About Sleight" in the menu. Hearsay's layout, so
/// Grimm's tools read as one family: the eye, a red rule from top to bottom, the name, one line, the
/// stamp, and two links. It follows light and dark mode.
///
/// Behaviour (agreed with Grimm): opens in front; dragged by its background; ⌘W closes it (the
/// hidden main menu's Close); choosing it again brings the same window forward; not resizable;
/// no hover effects and no motion.
@MainActor
final class AboutWindowController {
    private var window: NSWindow?

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        WindowPresenter.bringToFront(window)
    }

    private func makeWindow() -> NSWindow {
        let hosting = NSHostingController(rootView: AboutView())
        hosting.sizingOptions = .preferredContentSize
        let window = NSWindow(contentViewController: hosting)
        window.title = "About Sleight"   // hidden, but read by VoiceOver and Mission Control
        // A title bar with only the close button showing, so the content runs to the top edge.
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false   // reopened from the menu, so keep it
        window.center()
        return window
    }
}

/// The design system's house colours, as the About window uses them (tokens.json). The Workshop
/// theme in light mode (white floor), the black-floor theme in dark mode, where small red text uses
/// red-light for contrast. The eye and the rule stay house red in both.
enum GrimmColor {
    static let red = Color(nsColor: srgb(0xE8, 0x00, 0x0B))
    static let floor = dynamic(light: srgb(0xFF, 0xFF, 0xFF), dark: srgb(0x0B, 0x0B, 0x0B))
    static let ink = dynamic(light: srgb(0x0B, 0x0B, 0x0B), dark: srgb(0xF2, 0xF0, 0xEA))
    static let inkMuted = dynamic(light: srgb(0x5C, 0x5A, 0x55), dark: srgb(0xA8, 0xA5, 0x9D))
    /// Small red text: house red on white, red-light on black.
    static let redText = dynamic(light: srgb(0xE8, 0x00, 0x0B), dark: srgb(0xFF, 0x4D, 0x4D))

    private static func srgb(_ r: Int, _ g: Int, _ b: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
    }

    /// A colour that changes with the window's appearance, live.
    private static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }
}

struct AboutView: View {
    /// The source code (decision 4B-1). Works for others once the repo is public (4d).
    static let sourceURL = URL(string: "https://github.com/eyeofgrimm/sleight")!

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    var body: some View {
        HStack(spacing: 0) {
            GrimmMark()
                .frame(width: 84, height: 84)
                .padding(.horizontal, 28)
            Rectangle()
                .fill(GrimmColor.red)
                .frame(width: 2)
            VStack(alignment: .leading, spacing: 10) {
                Text("Sleight")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(GrimmColor.ink)
                // Grimm's words (4B-1).
                Text("Profile-based Game Mode and mouse smoothing. Pretty nifty combination if you ask me.")
                    .font(.system(size: 14, design: .serif))
                    .foregroundStyle(GrimmColor.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                // Numbered like the house numbers things: Sleight is Grimm's TOOL 01.
                Text("TOOL 01  ·  V\(version)\nBY GRIMM  ·  GPL-3.0")
                    .font(.system(size: 11, design: .monospaced))
                    .tracking(1.2)
                    .foregroundStyle(GrimmColor.redText)
                HStack(spacing: 14) {
                    link("Source code") { NSWorkspace.shared.open(Self.sourceURL) }
                    link("Licence") { openLicence() }
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 30)
            .frame(width: 300, alignment: .leading)
        }
        .background(GrimmColor.floor)
        // Under the hidden title bar too, so the rule runs from edge to edge, like a spine.
        .ignoresSafeArea()
    }

    /// Plain underlined words, no hover effect (agreed behaviour).
    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).underline()
        }
        .buttonStyle(.plain)
        .font(.system(size: 12))
        .foregroundStyle(GrimmColor.inkMuted)
    }

    /// The GPL-3.0 text shipped inside the app (4B-1): offline, and always the running version's.
    /// Opens in the user's app for text files. If it's missing (a broken build), nothing happens
    /// rather than an error (hard rule 7's spirit: fail soft).
    private func openLicence() {
        guard let url = Bundle.main.url(forResource: "LICENSE", withExtension: "txt") else {
            Log.app.error("LICENSE.txt missing from the app bundle")
            return
        }
        NSWorkspace.shared.open(url)
    }
}

/// Grimm's eye, from Hearsay's GrimmEye.pdf: the design system's grimm-eye-full.svg, converted
/// unchanged. Never redrawn, stretched or given effects. Single ink, so it takes the house red.
struct GrimmMark: View {
    var body: some View {
        if let url = Bundle.main.url(forResource: "GrimmEye", withExtension: "pdf"),
           let image = NSImage(contentsOf: url) {
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .foregroundStyle(GrimmColor.red)
                .accessibilityLabel("Grimm's eye")
        }
    }
}
