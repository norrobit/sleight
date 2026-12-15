import Foundation

/// One profile in the file: read, or kept as written because it can't be read (2d).
enum ProfileEntry: Encodable, Equatable, Sendable {
    case readable(Profile)
    /// `reason` is a short description for the Profiles window and the log,
    /// e.g. "whileFront.pointer.acceleration: wrong value".
    case unreadable(raw: JSONValue, reason: String)

    var profile: Profile? {
        if case .readable(let profile) = self { return profile }
        return nil
    }

    var isUnreadable: Bool { profile == nil }

    /// A readable profile is written from what Sleight holds; an unreadable one exactly as it was read.
    func encode(to encoder: Encoder) throws {
        switch self {
        case .readable(let profile): try profile.encode(to: encoder)
        case .unreadable(let raw, _): try raw.encode(to: encoder)
        }
    }
}

/// An app a new profile can be made for (the Profiles window's + menu).
struct AppChoice: Equatable, Sendable {
    /// What the app calls itself, e.g. "Safari" or "cs2.exe".
    var name: String
    var bundleID: String?
    var executableName: String?
}

extension AppChoice {
    /// The + popover's search (decision QQ1): the text appears in the name, bundle ID or exe
    /// name, ignoring case. Empty text matches everything.
    func matches(search: String) -> Bool {
        let text = search.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return true }
        return [name, bundleID, executableName].contains { $0?.localizedCaseInsensitiveContains(text) ?? false }
    }

    /// What kind of app, as the + popover says it (decision JJ).
    var kindLabel: String { Profile.new(for: self).isCrossOverGame ? "Windows game (CrossOver)" : "App" }

    /// What a new profile for it will match: the bundle ID, or else the exe name (decision JJ).
    var matchLabel: String {
        let match = Profile.new(for: self).match
        return match.bundleID ?? match.executableName ?? name
    }
}

extension Profile {
    /// A new profile for `app`, with every setting following Sleight's own (decided 2026-12-15).
    ///
    /// Apps with a bundle ID are matched by it alone, which survives the app being renamed or moved.
    /// Apps without one (Windows games under CrossOver) are matched by executable name. The name
    /// starts as the app's own; for a Windows game ".exe" is dropped ("cs2"), to be renamed.
    static func new(for app: AppChoice) -> Profile {
        if let bundleID = app.bundleID {
            return Profile(name: app.name, match: .init(bundleID: bundleID))
        }
        let exe = app.executableName ?? app.name
        let name = exe.lowercased().hasSuffix(".exe") ? String(exe.dropLast(4)) : exe
        return Profile(name: name.isEmpty ? exe : name, match: .init(executableName: exe))
    }

    /// The name a profile falls back to when its name is cleared (decision KK1): the app's own
    /// name (`appName`, looked up by the caller), or for a Windows game the exe name without
    /// ".exe" ("cs2"). Never empty while the profile matches something.
    func defaultName(appName: String?) -> String {
        if match.bundleID != nil, let appName, !appName.isEmpty { return appName }
        let raw = match.executableName ?? match.bundleID ?? ""
        let trimmed = raw.lowercased().hasSuffix(".exe") ? String(raw.dropLast(4)) : raw
        return trimmed.isEmpty ? raw : trimmed
    }

    /// A Windows game under CrossOver: matched by an `.exe` name and no bundle ID. Only these get
    /// Game Mode in the Profiles window (decision AA3).
    var isCrossOverGame: Bool {
        match.bundleID == nil && (match.executableName?.lowercased().hasSuffix(".exe") ?? false)
    }

    /// Whether this profile and `other` would match the same app (same bundle ID or same
    /// executable name, ignoring case), so only the first of them would ever apply.
    func isForSameApp(as other: Profile) -> Bool {
        func same(_ a: String?, _ b: String?) -> Bool {
            guard let a, let b else { return false }
            return a.caseInsensitiveCompare(b) == .orderedSame
        }
        return same(match.bundleID, other.match.bundleID)
            || same(match.executableName, other.match.executableName)
    }
}

/// A row of the Profiles window's list.
struct ProfileRow: Identifiable, Equatable, Sendable {
    /// Stable while the file changes around it: built from the app the profile is for, not its
    /// position or name, so the selection survives a rename, a hand edit or another profile
    /// being added or removed.
    let id: String
    let entry: ProfileEntry
    /// True when an earlier profile is for the same app, so this one never applies (first match
    /// wins). Only possible by hand-editing: the window allows one profile per app.
    let isShadowed: Bool
}

/// The editing operations behind the Profiles window. Pure, so each is unit-tested; AppModel
/// saves and applies the result.
extension SleightConfig {
    /// One row per profile in the file, in file order.
    var profileRows: [ProfileRow] {
        var seen: [String: Int] = [:]
        var unreadableCount = 0
        var earlier: [Profile] = []
        return profileEntries.map { entry in
            let base: String
            var shadowed = false
            switch entry {
            case .readable(let profile):
                base = Self.appKey(profile.match)
                shadowed = earlier.contains { $0.isForSameApp(as: profile) }
                earlier.append(profile)
            case .unreadable:
                unreadableCount += 1
                base = "unreadable"
            }
            // Two rows with the same key (only by hand-editing) get "#2", "#3"…
            let n = (seen[base] ?? 0) + 1
            seen[base] = n
            return ProfileRow(id: n == 1 ? base : "\(base)#\(n)", entry: entry, isShadowed: shadowed)
        }
    }

    /// Whether a profile already applies to this app, so the + menu greys it out.
    func hasProfile(for app: AppChoice) -> Bool {
        let front = FrontApp(bundleID: app.bundleID, executableName: app.executableName)
        return ProfileEngine.matchingProfile(in: profiles, for: front) != nil
    }

    /// Adds a profile at the end. Returns its row ID, or nil (and changes nothing) if a profile
    /// for the same app already exists: one profile per app (decided 2026-12-15).
    mutating func addProfile(_ profile: Profile) -> String? {
        guard !profiles.contains(where: { $0.isForSameApp(as: profile) }) else { return nil }
        profileEntries.append(.readable(profile))
        return profileRows.last?.id
    }

    /// Changes one readable profile in place. Does nothing for an unknown or unreadable row.
    mutating func updateProfile(id: String, _ change: (inout Profile) -> Void) {
        guard let index = profileRows.firstIndex(where: { $0.id == id }),
              case .readable(var profile) = profileEntries[index] else { return }
        change(&profile)
        profileEntries[index] = .readable(profile)
    }

    /// Removes one row, readable or not.
    mutating func removeProfile(id: String) {
        guard let index = profileRows.firstIndex(where: { $0.id == id }) else { return }
        profileEntries.remove(at: index)
    }

    private static func appKey(_ match: Profile.Match) -> String {
        if let bundleID = match.bundleID { return "bundle:\(bundleID.lowercased())" }
        return "exe:\((match.executableName ?? "").lowercased())"
    }
}

/// The three choices each per-profile setting offers (decision Z1): follow Sleight's own
/// setting, or set it on or off for this app.
enum SettingChoice: String, CaseIterable, Identifiable, Sendable {
    case sameAsSleight, on, off

    var id: Self { self }

    init(_ value: Bool?) {
        self = value.map { $0 ? .on : .off } ?? .sameAsSleight
    }

    init(_ acceleration: Acceleration?) {
        self = acceleration.map { $0 == .on ? .on : .off } ?? .sameAsSleight
    }

    var bool: Bool? {
        switch self {
        case .sameAsSleight: nil
        case .on: true
        case .off: false
        }
    }

    var acceleration: Acceleration? {
        switch self {
        case .sameAsSleight: nil
        case .on: .on
        case .off: .off
        }
    }
}
