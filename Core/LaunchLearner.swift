import Foundation

/// Works out a game's launch details from its running process (decision N2): the Windows path
/// and arguments from `argv`, the bottle and working folder from the process's working folder,
/// and for a Steam game its app ID from Steam's own files. Pure: the file reads are passed in,
/// so every rule is unit-tested.
enum LaunchLearner {
    /// Reads a file's text, or nil if it isn't there. Injected for tests.
    typealias ReadFile = (_ macPath: String) -> String?
    /// Lists a folder's file names, or [] if it isn't there. Injected for tests.
    typealias ListFolder = (_ macPath: String) -> [String]

    /// - Parameters:
    ///   - arguments: the process's `argv` (`argv[0]` the game's Windows path).
    ///   - workingFolder: the process's working folder, a Mac path inside the bottle.
    /// - Returns: nil if this doesn't look like a CrossOver game (no Windows path, or the
    ///   working folder isn't in a bottle).
    static func details(arguments: [String], workingFolder: String,
                        readFile: ReadFile, listFolder: ListFolder) -> LaunchDetails? {
        guard let exe = arguments.first, WindowsPath.macPath(for: exe, prefix: "") != nil,
              let (prefix, windowsFolder) = WindowsPath.split(macPath: workingFolder) else { return nil }
        var details = LaunchDetails(bottle: WindowsPath.bottleName(prefix: prefix),
                                    exe: exe,
                                    arguments: withoutTrailingEmpty(Array(arguments.dropFirst())),
                                    workingFolder: windowsFolder)
        details.steamAppID = steamAppID(for: details, prefix: prefix, readFile: readFile, listFolder: listFolder)
        return details
    }

    /// Path of Exile 2's `argv` ends with an empty argument that isn't in the command Steam starts
    /// it with (docs/testing.md, 2026-12-21); passed on, the launcher would start the game a little
    /// differently than Steam does. Only at the end: an empty argument between others can mean something.
    static func withoutTrailingEmpty(_ arguments: [String]) -> [String] {
        var kept = arguments
        while kept.last?.isEmpty == true { kept.removeLast() }
        return kept
    }

    /// A Steam game's app ID: `steam_appid.txt` beside the exe if the game ships one (CS2 does),
    /// else the `appmanifest_<id>.acf` whose `installdir` is the game's folder under
    /// `steamapps/common/`. Nil for a game outside a Steam library.
    static func steamAppID(for details: LaunchDetails, prefix: String,
                           readFile: ReadFile, listFolder: ListFolder) -> String? {
        guard details.isSteamGame else { return nil }
        if let exeMac = WindowsPath.macPath(for: WindowsPath.folder(details.exe), prefix: prefix),
           let text = readFile("\(exeMac)/steam_appid.txt") {
            let id = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !id.isEmpty, id.allSatisfy(\.isNumber) { return id }
        }
        // The folder right under steamapps\common\ is the game's install folder.
        guard let library = details.steamFolder,
              let libraryMac = WindowsPath.macPath(for: library, prefix: prefix),
              let installDir = installFolderName(exe: details.exe) else { return nil }
        let steamapps = "\(libraryMac)/steamapps"
        for file in listFolder(steamapps) where file.hasPrefix("appmanifest_") && file.hasSuffix(".acf") {
            guard let text = readFile("\(steamapps)/\(file)"),
                  let manifest = SteamManifest(text: text),
                  manifest.installDir.caseInsensitiveCompare(installDir) == .orderedSame else { continue }
            return manifest.appID
        }
        return nil
    }

    /// "Counter-Strike Global Offensive" for "…\steamapps\common\Counter-Strike Global Offensive\game\…".
    static func installFolderName(exe: String) -> String? {
        let parts = exe.split(separator: "\\").map(String.init)
        guard let common = parts.firstIndex(where: { $0.caseInsensitiveCompare("common") == .orderedSame }),
              common > 0, parts[common - 1].caseInsensitiveCompare("steamapps") == .orderedSame,
              common + 1 < parts.count else { return nil }
        return parts[common + 1]
    }
}

/// The two values Sleight needs from a Steam `appmanifest_<id>.acf` (Valve's KeyValues text:
/// `"appid"		"730"` and `"installdir"		"Counter-Strike Global Offensive"`).
struct SteamManifest: Equatable {
    var appID: String
    var installDir: String

    init?(text: String) {
        var values: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let quoted = line.split(separator: "\"", omittingEmptySubsequences: false)
            // "key" <tabs> "value" splits into: "", key, tabs, value, ""
            guard quoted.count >= 5 else { continue }
            let key = quoted[1].lowercased()
            if key == "appid" || key == "installdir", values[key] == nil { values[key] = String(quoted[3]) }
        }
        guard let appID = values["appid"], let installDir = values["installdir"] else { return nil }
        self.appID = appID
        self.installDir = installDir
    }
}
