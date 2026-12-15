import AppKit
import SwiftUI

/// The + popover: pick an app, see what the profile will be, then add it (decisions II1-a, JJ,
/// MM, NN1, OO1, PP1, QQ1 in docs/decisions.md, 2026-12-15).
///
/// An AppKit NSPopover rather than SwiftUI's `.popover`, for two reasons: it can be told to stay
/// open while the "Choose from Applications…" picker is up (a transient popover closes on any
/// click outside it), and the running apps are read when + is clicked, not when the view was
/// built.
@MainActor
final class AddProfilePopover {
    private var popover: NSPopover?
    private weak var anchor: NSView?

    /// Opens the popover upward from `anchor` (the + button). `add` gets the chosen app; it also
    /// gets an app that already has a profile, which the caller shows instead (decision JJ).
    func show(from anchor: NSView,
              items: [RunningAppChoices.Item] = RunningAppChoices.current(),
              start: AddProfileView.Start = .nothing,
              hasProfile: @escaping (AppChoice) -> Bool,
              add: @escaping (AppChoice) -> Void) {
        popover?.close()
        self.anchor = anchor
        let popover = NSPopover()
        popover.behavior = .transient   // a click outside, or Esc, closes it
        let view = AddProfileView(
            items: items, start: start, hasProfile: hasProfile,
            choose: { [weak self] done in self?.chooseApp(done) },
            finish: { [weak self] choice in
                self?.close()
                if let choice { add(choice) }
            })
        popover.contentViewController = NSHostingController(rootView: view)
        // Up from + (decision II1-a): the edge "above" depends on the view's coordinates.
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: anchor.isFlipped ? .minY : .maxY)
        self.popover = popover
    }

    func close() {
        popover?.close()
        popover = nil
    }

    /// "Choose from Applications…" (decision PP1): the file picker as a sheet on the Profiles
    /// window, with the popover held open behind it until the picker closes.
    func chooseApp(_ done: @escaping (AppChoice?) -> Void) {
        guard let popover, let window = anchor?.window else { return done(nil) }
        popover.behavior = .applicationDefined
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window) { response in
            popover.behavior = .transient
            done(response == .OK ? panel.url.flatMap(AppChoices.forBundle(at:)) : nil)
        }
    }
}

/// Holds the NSView under the + button, for the popover to point at.
@MainActor
final class PopoverAnchor {
    weak var view: NSView?
}

/// A zero-content view placed behind the + button that records itself in a `PopoverAnchor`.
struct PopoverAnchorView: NSViewRepresentable {
    let anchor: PopoverAnchor
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { anchor.view = view }
}

// MARK: - The popover's content (layout B, decision MM)

struct AddProfileView: View {
    /// What shows when it opens. Always `.nothing` in the app (decision NN1); the others are for
    /// the screenshot harness.
    enum Start {
        case nothing
        case listed(AppChoice)
        case chosen(AppChoice)
        case typing(String)
    }

    let items: [RunningAppChoices.Item]
    let hasProfile: (AppChoice) -> Bool
    let choose: (@escaping (AppChoice?) -> Void) -> Void
    /// The app to add, or nil for Cancel.
    let finish: (AppChoice?) -> Void

    /// Something picked outside the list.
    private enum Other: Equatable {
        case chosen(AppChoice, running: Bool)   // "Choose from Applications…"
        case typing                              // "Type an exe name…"
    }

    @State private var search = ""
    @State private var selection: String?
    @State private var other: Other?
    @State private var typed = ""
    @FocusState private var exeFieldFocused: Bool

    init(items: [RunningAppChoices.Item], start: Start, hasProfile: @escaping (AppChoice) -> Bool,
         choose: @escaping (@escaping (AppChoice?) -> Void) -> Void, finish: @escaping (AppChoice?) -> Void) {
        self.items = items
        self.hasProfile = hasProfile
        self.choose = choose
        self.finish = finish
        switch start {
        case .nothing: break
        case .listed(let choice): _selection = State(initialValue: choice.listID)
        case .chosen(let choice): _other = State(initialValue: .chosen(choice, running: Self.isRunning(choice)))
        case .typing(let exe):
            _other = State(initialValue: .typing)
            _typed = State(initialValue: exe)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add a profile").font(.headline)
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 8) {
                    TextField("Search", text: $search).textFieldStyle(.roundedBorder)
                    list
                }
                .frame(width: 250, height: 320)
                details.frame(width: 330, alignment: .topLeading)
            }
            Divider()
            HStack {
                // Plain buttons, not links (decision RR1).
                Button("Choose from Applications…") { chooseFromApplications() }
                Button("Type an exe name…") { startTyping() }
                Spacer()
                Button("Cancel") { finish(nil) }.keyboardShortcut(.cancelAction)
                Button("Add Profile") { if let picked { finish(picked.choice) } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canAdd)
            }
        }
        .padding(14)
        .frame(width: 640)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: List

    private var shown: [RunningAppChoices.Item] { items.filter { $0.choice.matches(search: search) } }

    @ViewBuilder private var list: some View {
        List(selection: $selection) {
            Section("Running now") {
                ForEach(shown, id: \.choice.listID) { item in
                    row(item).tag(item.choice.listID)
                }
            }
        }
        .listStyle(.bordered(alternatesRowBackgrounds: false))
        .overlay {
            if shown.isEmpty {
                Text("No running app matches.").foregroundStyle(.secondary)
            }
        }
        .onChange(of: selection) { _, id in
            guard let id, let item = items.first(where: { $0.choice.listID == id }) else { return }
            // An app that already has a profile goes to it (decision JJ).
            if hasProfile(item.choice) { return finish(item.choice) }
            other = nil
        }
    }

    private func row(_ item: RunningAppChoices.Item) -> some View {
        let has = hasProfile(item.choice)
        return HStack(spacing: 8) {
            Image(nsImage: item.icon ?? AppIcons.icon(for: .new(for: item.choice)))
                .resizable().frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.choice.name)
                Text(has ? "Has a profile" : item.choice.kindLabel)
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .opacity(has ? 0.5 : 1)
    }

    // MARK: Details

    /// The app the details side shows, and for "Choose…" whether it's running.
    private var picked: (choice: AppChoice, running: Bool?, icon: NSImage)? {
        switch other {
        case .chosen(let choice, let running):
            return (choice, running, AppIcons.icon(for: .new(for: choice)))
        case .typing:
            let exe = typed.trimmingCharacters(in: .whitespaces)
            guard !exe.isEmpty else { return nil }
            let choice = AppChoice(name: exe, bundleID: nil, executableName: exe)
            return (choice, nil, AppIcons.icon(for: .new(for: choice)))
        case nil:
            guard let selection, let item = items.first(where: { $0.choice.listID == selection }) else { return nil }
            return (item.choice, nil, item.icon ?? AppIcons.icon(for: .new(for: item.choice)))
        }
    }

    private var canAdd: Bool { picked.map { !hasProfile($0.choice) } ?? false }

    @ViewBuilder private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            if case .typing = other {
                HStack {
                    Text("Exe name")
                    TextField("Exe name", text: $typed, prompt: Text("cs2.exe"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .focused($exeFieldFocused)
                }
            }
            if let picked {
                HStack(spacing: 10) {
                    Image(nsImage: picked.icon).resizable().frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(picked.choice.name).font(.headline)
                        Text(picked.choice.kindLabel).foregroundStyle(.secondary)
                    }
                }
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                    GridRow { Text("Matches").foregroundStyle(.secondary); Text(picked.choice.matchLabel) }
                    // Only for "Choose…": everything in the list is running (decision MM).
                    if let running = picked.running {
                        GridRow { Text("Running").foregroundStyle(.secondary); Text(running ? "Yes" : "No") }
                    }
                }
                if hasProfile(picked.choice) {
                    Text("Has a profile.").foregroundStyle(.secondary)
                } else if Profile.new(for: picked.choice).isCrossOverGame {
                    Text("Can get Game Mode through a launcher. You set it up in the profile.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if other == nil {
                Text("Pick an app on the left.").foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Other ways

    private func chooseFromApplications() {
        choose { choice in
            // Cancelling the picker leaves the popover as it was (decision PP1).
            guard let choice else { return }
            selection = nil
            other = .chosen(choice, running: Self.isRunning(choice))
        }
    }

    private func startTyping() {
        selection = nil
        other = .typing
        exeFieldFocused = true
    }

    // MARK: Helpers

    private static func isRunning(_ choice: AppChoice) -> Bool {
        guard let bundleID = choice.bundleID else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }
}

private extension AppChoice {
    /// One row per app in the popover's list.
    var listID: String { (bundleID ?? executableName ?? name).lowercased() }
}
