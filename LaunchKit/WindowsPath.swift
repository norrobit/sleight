import Foundation

/// Converting between a game's Windows path ("C:\Program Files (x86)\…") and the Mac path
/// inside its CrossOver bottle (".../Bottles/Steam CS/drive_c/Program Files (x86)/…").
/// Pure string work, unit-tested.
enum WindowsPath {
    /// The Mac path for a Windows path inside the bottle at `prefix`, or nil if the path doesn't
    /// start with a drive letter. Drive C is the bottle's `drive_c`; other letters go through
    /// the bottle's `dosdevices` links, as Wine itself does.
    static func macPath(for windowsPath: String, prefix: String) -> String? {
        let chars = Array(windowsPath)
        guard chars.count >= 2, chars[0].isLetter, chars[1] == ":" else { return nil }
        let drive = chars[0].lowercased()
        let rest = String(chars.dropFirst(2))
            .split(whereSeparator: { $0 == "\\" || $0 == "/" })
            .joined(separator: "/")
        let root = drive == "c" ? "\(prefix)/drive_c" : "\(prefix)/dosdevices/\(drive):"
        return rest.isEmpty ? root : "\(root)/\(rest)"
    }

    /// Splits a Mac path inside a bottle into the bottle's folder (its WINEPREFIX) and the
    /// Windows path, or nil if the path isn't inside a bottle's `drive_c`.
    ///
    /// This is how Sleight finds a running game's bottle: Wine processes' environment reads back
    /// empty, but their working folder is readable (spike 2, docs/decisions.md 2026-12-15).
    static func split(macPath: String) -> (prefix: String, windows: String)? {
        let marker = "/drive_c"
        guard let range = macPath.range(of: marker) else { return nil }
        let after = macPath[range.upperBound...]
        guard after.isEmpty || after.hasPrefix("/") else { return nil }   // not "/drive_cx"
        let prefix = String(macPath[..<range.lowerBound])
        let parts = after.split(separator: "/")
        let windows = parts.isEmpty ? #"C:\"# : "C:\\" + parts.joined(separator: "\\")
        return (prefix, windows)
    }

    /// The bottle's name: the last folder of its prefix ("Steam CS").
    static func bottleName(prefix: String) -> String {
        (prefix as NSString).lastPathComponent
    }

    /// The file name at the end of a Windows path ("cs2.exe").
    static func fileName(_ windowsPath: String) -> String {
        String(windowsPath.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last ?? "")
    }

    /// The folder part of a Windows path ("C:\…\win64" for "C:\…\win64\cs2.exe").
    static func folder(_ windowsPath: String) -> String {
        guard let cut = windowsPath.lastIndex(where: { $0 == "\\" || $0 == "/" }) else { return windowsPath }
        return String(windowsPath[..<cut])
    }
}
