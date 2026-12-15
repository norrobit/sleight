import AppKit
import SwiftUI

/// The Profiles window's content: the sidebar list and the selected profile's editor
/// (decisions W1, X1, Y1; docs/decisions.md 2026-12-15).
struct ProfilesView: View {
    @Bindable var model: AppModel
    let notifications: NotificationPermission
    let navigator: ProfilesNavigator
    @State private var selection: String?
    @State private var pendingDelete: ProfileRow?
    @State private var plusAnchor = PopoverAnchor()
    @State private var addPopover = AddProfilePopover()

    private var rows: [ProfileRow] { model.config.profileRows }
    private var canEdit: Bool { model.configReadOnly == nil }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .onAppear {
            takeRequest()
            if selection == nil { selection = rows.first?.id }
        }
        .onChange(of: navigator.requested) { _, _ in takeRequest() }
        // A hand edit can remove the selected profile; don't leave the editor pointing at nothing.
        .onChange(of: rows.map(\.id)) { _, ids in
            if let selection, !ids.contains(selection) { self.selection = ids.first }
        }
        .alert(deleteTitle, isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } })) {
            Button("Delete", role: .destructive) {
                if let row = pendingDelete { model.removeProfile(id: row.id) }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            // ZZ1: deleting a game's profile also moves its launcher to the Trash.
            if let row = pendingDelete, launcherURL(for: row) != nil, let profile = row.entry.profile {
                Text(LauncherText.launcherToTrash(profile: profile.displayName))
            }
        }
    }

    /// The row's game launcher, if one exists now.
    private func launcherURL(for row: ProfileRow) -> URL? {
        row.entry.profile?.match.executableName.flatMap { model.launchers.launcherURL(forExe: $0) }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: $selection) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                ProfileRowView(row: row, position: index + 1, launcher: launcherURL(for: row)).tag(row.id)
            }
        }
        .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        .onDeleteCommand { askToDeleteSelected() }   // the Delete key
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 0) {
                Button { addProfile() } label: {
                    Image(systemName: "plus").frame(width: 22, height: 18)
                }
                .help("Add a profile")
                .background(PopoverAnchorView(anchor: plusAnchor))
                Button { askToDeleteSelected() } label: {
                    Image(systemName: "minus").frame(width: 22, height: 18)
                }
                .help("Delete the selected profile")
                .disabled(selection == nil)
                Spacer()
            }
            .buttonStyle(.borderless)
            .disabled(!canEdit)
            .padding(8)
        }
    }

    // MARK: - Detail

    @ViewBuilder private var detail: some View {
        if let row = rows.first(where: { $0.id == selection }) {
            switch row.entry {
            case .readable(let profile):
                ProfileEditorView(model: model, notifications: notifications, rowID: row.id,
                                  profile: profile, isShadowed: row.isShadowed,
                                  readOnly: model.configReadOnly)
                    .id(row.id)   // fresh editor state (the name field) per profile
            case .unreadable(_, let reason):
                UnreadableProfileView(reason: reason)
            }
        } else if rows.isEmpty {
            ContentUnavailableView {
                Text("No Profiles")
            } description: {
                Text("Add one with +.")
            }
        } else {
            ContentUnavailableView {
                Text("No Profile Selected")
            }
        }
    }

    /// Selects a profile the menu or a notice asked for.
    private func takeRequest() {
        guard let requested = navigator.requested else { return }
        if rows.contains(where: { $0.id == requested }) { selection = requested }
        navigator.requested = nil
    }

    // MARK: - Adding (decisions II1-a, MM: the + popover)

    private func addProfile() {
        guard let anchor = plusAnchor.view else { return }
        addPopover.show(from: anchor,
                        hasProfile: { model.config.hasProfile(for: $0) },
                        add: { add($0) })
    }

    private func add(_ choice: AppChoice) {
        // One profile per app: an app that already has one just gets selected.
        if let existing = rows.first(where: { row in
            row.entry.profile.map { $0.isForSameApp(as: .new(for: choice)) } ?? false
        }) {
            selection = existing.id
            return
        }
        if let id = model.addProfile(.new(for: choice)) { selection = id }
    }

    // MARK: - Deleting

    private func askToDeleteSelected() {
        guard canEdit, let row = rows.first(where: { $0.id == selection }) else { return }
        pendingDelete = row
    }

    private var deleteTitle: String {
        guard let row = pendingDelete,
              let position = rows.firstIndex(where: { $0.id == row.id }) else { return "" }
        return "Delete the profile “\(ProfileRowView.title(for: row, position: position + 1))”?"
    }
}

// MARK: - Rows

/// A sidebar row: icon, name, and a grey line saying what the profile is for (decided after the
/// mockup, 2026-12-15).
struct ProfileRowView: View {
    let row: ProfileRow
    /// 1-based place in the file, used to name a profile that can't be read.
    let position: Int
    /// The game's launcher, if it has one: its icon is the game's own (O1), and an off profile
    /// says the launcher still works (FF-b).
    var launcher: URL?

    var body: some View {
        HStack(spacing: 8) {
            icon.frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.title(for: row, position: position))
                    .foregroundStyle(dimmed ? .secondary : .primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }

    static func title(for row: ProfileRow, position: Int) -> String {
        row.entry.profile?.displayName ?? "Profile \(position)"
    }

    private var dimmed: Bool {
        row.entry.isUnreadable || row.isShadowed || row.entry.profile?.isEnabled == false
    }

    @ViewBuilder private var icon: some View {
        if let launcher {
            Image(nsImage: NSWorkspace.shared.icon(forFile: launcher.path)).resizable()
        } else if let profile = row.entry.profile {
            Image(nsImage: AppIcons.icon(for: profile)).resizable()
        } else {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
        }
    }

    private var subtitle: String {
        guard let profile = row.entry.profile else { return "Can't be read. Fix it in config.json." }
        if row.isShadowed { return "Not used: another profile for this app comes first." }
        // Decision FF-b.
        if !profile.isEnabled { return launcher == nil ? "Off" : "Off · launcher still works" }
        return profile.isCrossOverGame ? "\(profile.match.executableName ?? "") · CrossOver" : "App"
    }
}

/// The detail side for a profile that can't be read.
struct UnreadableProfileView: View {
    let reason: String

    var body: some View {
        Form {
            Section {
                Label("This profile can't be read.", systemImage: "exclamationmark.triangle")
                Text("Fix it in config.json: \(reason).")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Sleight keeps it as written until then.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
