import Foundation

/// Reads and writes `~/Library/Application Support/Sleight/config.json`.
///
/// Rules that keep the user's file safe:
/// - At launch, a file that can't be read is moved aside (not deleted), and Sleight starts from
///   defaults.
/// - A file from a newer Sleight (higher `schemaVersion`) is used as far as it can be read but
///   never written over, so going back to an older build doesn't destroy newer settings.
/// - A profile that can't be read doesn't apply, but it's kept as written and saved back in its
///   place (2d; in 2b Sleight stopped writing the file instead, which the Profiles window can't
///   live with).
/// - While Sleight runs, the user may edit the file by hand. A save that can't be read is left
///   alone: Sleight keeps its last good config and stops writing until the file reads again.
final class ConfigStore {
    enum LoadOutcome: Equatable {
        /// The file was read.
        case loaded
        /// There was no file; defaults were written.
        case createdDefaults
        /// The file couldn't be read; it was moved to `movedTo` and defaults were written.
        case recoveredFromInvalid(movedTo: URL)
        /// The file is from a newer schema; it was read, and won't be written.
        case newerSchema(Int)
        /// The file couldn't be read or moved aside; running on defaults, and it won't be written.
        case unreadable
        /// The file was read, but `count` profiles couldn't be; they're kept as written.
        case skippedProfiles(Int)
    }

    /// Why Sleight won't write the file. The Profiles window shows it and doesn't allow edits.
    enum ReadOnlyReason: Equatable, Sendable {
        /// From a newer Sleight: writing it could lose settings this build doesn't know.
        case newerSchema
        /// Can't be read: at launch and couldn't be moved aside, or a hand edit that doesn't
        /// read (yet). Clears when the file reads again. `line`: where macOS's JSON reader
        /// stopped, when it says (decision LL1).
        case unreadable(line: Int?)
    }

    /// Where and why a file isn't valid JSON, from macOS's own JSON reader, whose message reads
    /// e.g. "Unexpected character '{' in array around line 34, column 5." Nil parts when it
    /// doesn't say (a file that isn't JSON's problem, such as a wrong type, has no line).
    static func syntaxError(in error: Error) -> (line: Int?, detail: String?) {
        guard case DecodingError.dataCorrupted(let context) = error,
              let underlying = context.underlyingError as NSError?,
              let detail = underlying.userInfo[NSDebugDescriptionErrorKey] as? String else { return (nil, nil) }
        let line = detail.firstMatch(of: /line (\d+)/).flatMap { Int($0.1) }
        return (line, detail)
    }

    static var defaultFileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sleight", isDirectory: true)
            .appendingPathComponent("config.json")
    }

    let fileURL: URL
    /// Set while Sleight won't write the file; `save` then does nothing.
    private(set) var readOnlyReason: ReadOnlyReason?
    var isReadOnly: Bool { readOnlyReason != nil }

    init(fileURL: URL = ConfigStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    func load() -> (SleightConfig, LoadOutcome) {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            let config = SleightConfig()
            saveLogged(config)
            return (config, .createdDefaults)
        }

        do {
            let data = try Data(contentsOf: fileURL)
            let config = try JSONDecoder().decode(SleightConfig.self, from: data)
            if config.schemaVersion > SleightConfig.currentSchemaVersion {
                readOnlyReason = .newerSchema
                Log.config.notice("Config is schema \(config.schemaVersion), newer than this build; not writing it")
                return (config, .newerSchema(config.schemaVersion))
            }
            if config.skippedProfiles > 0 {
                Log.config.error("\(config.skippedProfiles) profile(s) in the config can't be read; they don't apply and are kept as written")
                return (config, .skippedProfiles(config.skippedProfiles))
            }
            return (config, .loaded)
        } catch {
            let config = SleightConfig()
            guard let movedTo = moveAside() else {
                // Couldn't move it either: run on defaults, and never write over the user's file.
                readOnlyReason = .unreadable(line: Self.syntaxError(in: error).line)
                Log.config.error("Config unreadable and could not be moved aside (\(error.localizedDescription, privacy: .public)); running on defaults without saving")
                return (config, .unreadable)
            }
            Log.config.error("Config unreadable (\(error.localizedDescription, privacy: .public)); moved to \(movedTo.lastPathComponent, privacy: .public)")
            saveLogged(config)
            return (config, .recoveredFromInvalid(movedTo: movedTo))
        }
    }

    /// Re-reads the file after the user changed it (the file watcher calls this).
    /// Returns the new config, or nil to keep the current one: if the file is gone, or can't be
    /// read (most likely a save in the middle of an edit). Never moves the file aside.
    func reload() -> SleightConfig? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        do {
            let config = try JSONDecoder().decode(SleightConfig.self, from: data)
            let newer = config.schemaVersion > SleightConfig.currentSchemaVersion
            readOnlyReason = newer ? .newerSchema : nil
            if config.skippedProfiles > 0 {
                Log.config.error("\(config.skippedProfiles) profile(s) can't be read; they don't apply and are kept as written")
            }
            return config
        } catch {
            let (line, detail) = Self.syntaxError(in: error)
            readOnlyReason = .unreadable(line: line)
            Log.config.error("Config changed but can't be read (\(detail ?? error.localizedDescription, privacy: .public)); keeping the last good settings and not writing until it reads again")
            return nil
        }
    }

    func save(_ config: SleightConfig) throws {
        guard !isReadOnly else { return }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        // Atomic: written to a temporary file and swapped in, so a crash can't leave half a file.
        try encoder.encode(config).write(to: fileURL, options: .atomic)
    }

    // MARK: - Private

    private func saveLogged(_ config: SleightConfig) {
        do { try save(config) } catch {
            Log.config.error("Could not write config: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Renames the unreadable file to `config.invalid-<date>.json` next to it.
    /// Returns nil if the move failed.
    private func moveAside() -> URL? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = "config.invalid-\(formatter.string(from: Date())).json"
        let target = fileURL.deletingLastPathComponent().appendingPathComponent(name)
        do {
            try FileManager.default.moveItem(at: fileURL, to: target)
            return target
        } catch {
            return nil
        }
    }
}
