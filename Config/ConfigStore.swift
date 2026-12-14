import Foundation

/// Reads and writes `~/Library/Application Support/Sleight/config.json`.
///
/// Two rules keep the user's file safe:
/// - A file that can't be read is moved aside (not deleted), and Sleight starts from defaults.
/// - A file from a newer Sleight (higher `schemaVersion`) is used as far as it can be read but
///   never written over, so going back to an older build doesn't destroy newer settings.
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
    }

    static var defaultFileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sleight", isDirectory: true)
            .appendingPathComponent("config.json")
    }

    let fileURL: URL
    /// True when the file is from a newer schema; `save` then does nothing.
    private(set) var isReadOnly = false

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
                isReadOnly = true
                Log.config.notice("Config is schema \(config.schemaVersion), newer than this build; not writing it")
                return (config, .newerSchema(config.schemaVersion))
            }
            return (config, .loaded)
        } catch {
            let config = SleightConfig()
            guard let movedTo = moveAside() else {
                // Couldn't move it either: run on defaults, and never write over the user's file.
                isReadOnly = true
                Log.config.error("Config unreadable and could not be moved aside (\(error.localizedDescription, privacy: .public)); running on defaults without saving")
                return (config, .unreadable)
            }
            Log.config.error("Config unreadable (\(error.localizedDescription, privacy: .public)); moved to \(movedTo.lastPathComponent, privacy: .public)")
            saveLogged(config)
            return (config, .recoveredFromInvalid(movedTo: movedTo))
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
