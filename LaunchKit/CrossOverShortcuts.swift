import Foundation

/// CrossOver's own shortcut apps, in `~/Applications/CrossOver/<folder>/` (e.g. "Steam (Steam CS)",
/// "Counter-Strike 2"). Each one's Info.plist says which bottle it belongs to
/// (`CXHelperAppBottleName`), its Windows menu name (`CXOriginalMenuName`) and the script it runs
/// (`CrossOverHelperCommand`), so they're found by those keys, never by folder or file names.
///
/// Used by the launcher to open Steam the way CrossOver does (decision TT1), and by Sleight to
/// give a launcher the game's own icon (decision O1).
struct CrossOverShortcut: Equatable, Sendable {
    var url: URL
    var bottle: String
    var menuName: String
    /// The shortcut's script (a `.url` or `.lnk` start script in the bottle), if listed.
    var command: String?

    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/CrossOver", isDirectory: true)
    }

    /// Every shortcut app, two folder levels down (CrossOver puts each in a folder per program).
    static func all(in root: URL = folder) -> [CrossOverShortcut] {
        let fm = FileManager.default
        var found: [CrossOverShortcut] = []
        let top = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for entry in top {
            let candidates = entry.pathExtension == "app"
                ? [entry]
                : ((try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "app" }
            for app in candidates {
                if let shortcut = read(app) { found.append(shortcut) }
            }
        }
        return found
    }

    static func read(_ app: URL) -> CrossOverShortcut? {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let bottle = info["CXHelperAppBottleName"] as? String,
              let menuName = info["CXOriginalMenuName"] as? String else { return nil }
        let command = (info["CrossOverHelperCommand"] as? String)?
            .trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        return CrossOverShortcut(url: app, bottle: bottle, menuName: menuName, command: command)
    }

    /// Steam's shortcut for a bottle ("Steam (Steam CS)").
    static func steam(forBottle bottle: String, in shortcuts: [CrossOverShortcut]) -> CrossOverShortcut? {
        shortcuts.first { $0.bottle == bottle && $0.menuName == "Steam" }
    }

    /// The icon file inside a shortcut app (CrossOver names it CrossOverHelper.icns).
    var iconURL: URL? {
        let resources = url.appendingPathComponent("Contents/Resources")
        let icns = (try? FileManager.default.contentsOfDirectory(at: resources, includingPropertiesForKeys: nil))?
            .first { $0.pathExtension == "icns" }
        return icns
    }
}
