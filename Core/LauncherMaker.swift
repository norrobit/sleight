import CoreServices
import CryptoKit
import Foundation

/// Makes, updates and removes the Game Mode launchers in `~/Applications/Sleight/`
/// (decisions K1, L1, O1; 2d architecture point 1).
///
/// A launcher is a small app bundle: the embedded `Contents/Helpers/SleightLauncher` executable,
/// an Info.plist that marks it as a game (so macOS gives it full Game Mode) and carries the
/// game's launch details, and the game's icon when CrossOver has a shortcut for it. It's signed
/// ad hoc with macOS's own `codesign`, which needs no Xcode.
///
/// Not tied to the main actor: signing takes a moment, so AppModel runs `sync` off the main thread.
struct LauncherMaker: Sendable {
    /// One launcher that should exist.
    struct Wanted: Equatable, Sendable {
        var bundleID: String
        var profileName: String
        var details: LaunchDetails
    }

    struct Outcome: Sendable {
        /// Launchers that exist now, by bundle ID.
        var present: [String: URL] = [:]
        /// Launchers that couldn't be made, by bundle ID (logged; step 3 shows a problem).
        var failed: Set<String> = []
    }

    var folder: URL = LauncherIdentity.folder
    /// The launcher executable inside Sleight.app.
    var helper: URL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(LauncherIdentity.executableName)")
    var sleightBundleID: String = Bundle.main.bundleIdentifier ?? "com.eyeofgrimm.sleight"

    /// Makes every wanted launcher exist and be up to date. When `removeOthers` is true it also
    /// moves to the Trash any launcher of Sleight's that's no longer wanted (Game Mode off,
    /// profile deleted, or renamed: the old name goes). AppModel passes false while some profile
    /// can't be read, so a typo in config.json never costs a launcher.
    func sync(_ wanted: [Wanted], removeOthers: Bool) -> Outcome {
        var outcome = Outcome()
        let existing = existingLaunchers()
        let shortcuts = CrossOverShortcut.all()
        let helperBytes = try? Data(contentsOf: helper)

        for item in wanted {
            let target = LauncherIdentity.url(profileName: item.profileName, in: folder)
            // Renamed profile: the same launcher under its old name goes first.
            for (url, id) in existing where id == item.bundleID && url.standardizedFileURL != target.standardizedFileURL {
                trash(url, reason: "renamed")
            }
            guard let helperBytes else {
                Log.launcher.error("Launcher helper missing at \(helper.path, privacy: .public)")
                outcome.failed.insert(item.bundleID)
                continue
            }
            let icon = Self.gameIcon(for: item.details, shortcuts: shortcuts)
            if make(item, at: target, helperBytes: helperBytes, icon: icon) {
                outcome.present[item.bundleID] = target
            } else {
                outcome.failed.insert(item.bundleID)
            }
        }

        if removeOthers {
            let wantedIDs = Set(wanted.map(\.bundleID))
            for (url, id) in existingLaunchers() where !wantedIDs.contains(id) {
                trash(url, reason: "no longer wanted")
            }
        }
        return outcome
    }

    // MARK: - Making one

    /// Writes the bundle if it's missing or differs from what it should be. Returns success.
    private func make(_ item: Wanted, at target: URL, helperBytes: Data, icon: URL?) -> Bool {
        let iconBytes = icon.flatMap { try? Data(contentsOf: $0) }
        let info = Self.infoPlist(bundleID: item.bundleID, profileName: item.profileName,
                                  details: item.details, sleightBundleID: sleightBundleID,
                                  hasIcon: iconBytes != nil, helperFingerprint: Self.fingerprint(helperBytes))
        if isUpToDate(target, info: info, iconBytes: iconBytes) { return true }

        let fm = FileManager.default
        let staging = folder.appendingPathComponent(".making-\(UUID().uuidString)", isDirectory: true)
        let staged = staging.appendingPathComponent(target.lastPathComponent, isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        do {
            let contents = staged.appendingPathComponent("Contents", isDirectory: true)
            try fm.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
            // Written as new bytes, never copied: a copy would carry a downloaded Sleight's
            // quarantine flag, and Gatekeeper would then block the ad hoc launcher (spike 5).
            let executable = contents.appendingPathComponent("MacOS/\(LauncherIdentity.executableName)")
            try helperBytes.write(to: executable)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
            let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try plist.write(to: contents.appendingPathComponent("Info.plist"))
            if let iconBytes {
                try fm.createDirectory(at: contents.appendingPathComponent("Resources"), withIntermediateDirectories: true)
                try iconBytes.write(to: contents.appendingPathComponent("Resources/\(Self.iconFileName).icns"))
            }
            guard Self.signAdHoc(staged) else { return false }

            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            if fm.fileExists(atPath: target.path) {
                _ = try fm.replaceItemAt(target, withItemAt: staged)
            } else {
                try fm.moveItem(at: staged, to: target)
            }
            // Tell LaunchServices now, so Spotlight, Launchpad and Game Mode see it at once.
            LSRegisterURL(target as CFURL, true)
            Log.launcher.notice("Launcher written: \(target.lastPathComponent, privacy: .public)")
            return true
        } catch {
            Log.launcher.error("Could not write launcher \(target.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Up to date when its Info.plist is exactly what it should be (that includes the helper's
    /// fingerprint, so a newer Sleight rewrites its launchers) and the icon is the same.
    /// Comparing the executables directly wouldn't work: signing changes their bytes.
    private func isUpToDate(_ target: URL, info: [String: Any], iconBytes: Data?) -> Bool {
        let contents = target.appendingPathComponent("Contents")
        guard let plistData = try? Data(contentsOf: contents.appendingPathComponent("Info.plist")),
              let current = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? NSDictionary,
              current.isEqual(to: info),
              FileManager.default.isExecutableFile(atPath: contents.appendingPathComponent("MacOS/\(LauncherIdentity.executableName)").path)
        else { return false }
        let currentIcon = try? Data(contentsOf: contents.appendingPathComponent("Resources/\(Self.iconFileName).icns"))
        return currentIcon == iconBytes
    }

    /// A short SHA-256 of the helper executable as embedded in Sleight.app.
    static func fingerprint(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    static let iconFileName = "Game"

    /// The launcher's Info.plist. Pure, unit-tested.
    static func infoPlist(bundleID: String, profileName: String, details: LaunchDetails,
                          sleightBundleID: String, hasIcon: Bool, helperFingerprint: String) -> [String: Any] {
        let name = LauncherIdentity.displayName(profileName: profileName)
        var info: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleName": name,
            "CFBundleDisplayName": name,
            "CFBundleExecutable": LauncherIdentity.executableName,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
            "CFBundleInfoDictionaryVersion": "6.0",
            "LSMinimumSystemVersion": "14.0",
            // What makes macOS treat it as a game and give it full Game Mode (Phase 0 spike):
            // the games category, and Game Mode support (LSSupportsGameMode on macOS 26+,
            // GCSupportsGameMode on 14–15).
            "LSApplicationCategoryType": "public.app-category.games",
            "LSSupportsGameMode": true,
            "GCSupportsGameMode": true,
            LauncherInfoKeys.sleightBundleID: sleightBundleID,
            LauncherInfoKeys.helperFingerprint: helperFingerprint,
        ]
        if let launch = try? PropertyListSerialization.propertyList(
            from: PropertyListEncoder().encode(details), format: nil) {
            info[LauncherInfoKeys.launch] = launch
        }
        if hasIcon { info["CFBundleIconFile"] = iconFileName }
        return info
    }

    /// `codesign --force --sign -` (ad hoc). Opens with no Gatekeeper prompt as long as the
    /// bundle isn't quarantined (spike 5).
    private static func signAdHoc(_ bundle: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["--force", "--sign", "-", bundle.path]
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            Log.launcher.error("codesign couldn't run: \(error.localizedDescription, privacy: .public)")
            return false
        }
        if process.terminationStatus != 0 {
            let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            Log.launcher.error("codesign failed: \(text, privacy: .public)")
        }
        return process.terminationStatus == 0
    }

    // MARK: - Finding and removing

    /// Every launcher of Sleight's in the folder (by bundle ID prefix), file URL → bundle ID.
    /// Read from the file only, never through `Bundle` (see `bundleID(at:)`): with `Bundle` first,
    /// a launcher rewritten in place with a new ID read as its old one, and was trashed as
    /// "no longer wanted" right after it was written (2e test pass, section 6).
    func existingLaunchers() -> [(URL, String)] {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return items.compactMap { url in
            guard url.pathExtension == "app",
                  let id = Self.bundleID(at: url),
                  LauncherIdentity.isLauncher(bundleID: id) else { return nil }
            return (url, id)
        }
    }

    /// Reads the bundle ID straight from the file: `Bundle` caches, and a launcher just
    /// rewritten under the same path must not read as the old one.
    private static func bundleID(at url: URL) -> String? {
        let plist = url.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return info["CFBundleIdentifier"] as? String
    }

    private func trash(_ url: URL, reason: String) {
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            Log.launcher.notice("Launcher moved to the Trash (\(reason, privacy: .public)): \(url.lastPathComponent, privacy: .public)")
        } catch {
            Log.launcher.error("Could not move \(url.lastPathComponent, privacy: .public) to the Trash: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - The game's icon (O1)

    /// The icon of CrossOver's own shortcut for this game, if there is one; else nil (the plain
    /// app icon). A shortcut belongs to the game when it's in the same bottle and either opens
    /// `steam://rungameid/<app ID>` (Steam games) or points at the game's exe (other games).
    static func gameIcon(for details: LaunchDetails, shortcuts: [CrossOverShortcut]) -> URL? {
        let prefix = CrossOver.defaultBottlesFolder.appendingPathComponent(details.bottle).path
        let exeName = WindowsPath.fileName(details.exe)
        for shortcut in shortcuts where shortcut.bottle == details.bottle && shortcut.menuName != "Steam" {
            guard let script = shortcut.command.flatMap({ try? String(contentsOfFile: $0, encoding: .utf8) }),
                  let start = ShortcutScript.startTarget(script),
                  let macPath = WindowsPath.macPath(for: start, prefix: prefix),
                  let bytes = try? Data(contentsOf: URL(fileURLWithPath: macPath)) else { continue }
            if ShortcutScript.points(to: details, exeName: exeName, contents: bytes) { return shortcut.iconURL }
        }
        return nil
    }
}

/// What CrossOver's shortcut scripts say. Pure, unit-tested.
enum ShortcutScript {
    /// The Windows path after `--start` in a shortcut's script:
    /// `exec ".../wine" --bottle "Steam CS" --check --wait-children --start "C:/users/…/Counter-Strike 2.url" "$@"`.
    static func startTarget(_ script: String) -> String? {
        guard let range = script.range(of: "--start \"") else { return nil }
        let rest = script[range.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    /// Whether a `.url` or `.lnk` file opens this game: a Steam URL with its app ID, or the exe's
    /// name inside a Windows shortcut (stored as plain or UTF-16 text).
    static func points(to details: LaunchDetails, exeName: String, contents: Data) -> Bool {
        let latin = String(decoding: contents, as: UTF8.self).lowercased()
        if let id = details.steamAppID, latin.contains("rungameid/\(id)") { return true }
        guard !exeName.isEmpty else { return false }
        if latin.contains(exeName.lowercased()) { return true }
        let utf16 = String(data: contents, encoding: .utf16LittleEndian)?.lowercased() ?? ""
        return utf16.contains(exeName.lowercased())
    }
}
