import Foundation

/// One system setting Sleight has changed: what it was, what Sleight set it to, and since when.
struct Hold<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    /// The value before Sleight touched it. Recorded once; never overwritten by later changes.
    var original: Value
    /// The value Sleight set. A restore only happens while the live value still equals this.
    var applied: Value
    var since: Date
}

/// Every system-wide change Sleight currently holds (PLAN §5.6, hard rule 1).
///
/// Written to disk **before** each change is applied, so a crash at any moment leaves enough
/// behind to undo it. An empty journal means the system is exactly as Sleight found it.
struct StateJournal: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version = StateJournal.currentVersion
    /// The Sleight process that wrote the entries. The watchdog only restores its own parent's
    /// entries, so a slow watchdog can never undo the changes of a Sleight launched after it.
    var ownerPID: Int32?
    var pointerAcceleration: Hold<Acceleration>?
    /// Game Mode's policy, as forced by a 2c build. Current builds never write it (decision GG1)
    /// but still restore it if one is left over: back to the original, normally `automatic`,
    /// never "off" (hard rule 2).
    var gameMode: Hold<GameModePolicy>?

    var isEmpty: Bool { pointerAcceleration == nil && gameMode == nil }
}

/// The journal file and its lock.
///
/// Two processes use the file: Sleight, and its watchdog after Sleight has died. Every
/// read-change-write happens under an exclusive `flock` on a separate lock file, so they can
/// never interleave.
final class JournalFile {
    static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sleight", isDirectory: true)
            .appendingPathComponent("state-journal.json")
    }

    let url: URL
    private var lockURL: URL { url.appendingPathExtension("lock") }

    init(url: URL = JournalFile.defaultURL) {
        self.url = url
    }

    /// Runs `body` with the journal loaded and the lock held. Whatever `body` leaves in the
    /// journal is saved before the lock is released (an empty journal deletes the file).
    /// Returns nil if the lock couldn't be taken or the result couldn't be saved.
    @discardableResult
    func update<T>(_ body: (inout StateJournal) -> T) -> T? {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        let fd = open(lockURL.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else {
            GuardLog.logger.error("Could not open the journal lock (errno \(errno))")
            return nil
        }
        defer { close(fd) }   // closing also releases the lock
        guard flock(fd, LOCK_EX) == 0 else {
            GuardLog.logger.error("Could not lock the journal (errno \(errno))")
            return nil
        }

        var journal = load()
        let before = journal
        let result = body(&journal)
        if journal != before {
            guard save(journal) else { return nil }
        }
        return result
    }

    /// Reads the journal without changing it.
    func read() -> StateJournal {
        update { $0 } ?? load()
    }

    // MARK: - Private (lock held)

    private func load() -> StateJournal {
        guard let data = try? Data(contentsOf: url) else { return StateJournal() }
        do {
            return try JSONDecoder.journal.decode(StateJournal.self, from: data)
        } catch {
            // Can't know the originals any more. Keep the file for a person to look at, and go on
            // with an empty journal. (Acceleration still comes back after a restart, decision D.)
            let aside = url.deletingPathExtension().appendingPathExtension("invalid-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: aside)
            GuardLog.logger.error("Journal unreadable (\(error.localizedDescription, privacy: .public)); moved to \(aside.lastPathComponent, privacy: .public)")
            return StateJournal()
        }
    }

    private func save(_ journal: StateJournal) -> Bool {
        do {
            if journal.isEmpty {
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
            } else {
                // Atomic: a crash mid-write leaves the old file, never half a file.
                try JSONEncoder.journal.encode(journal).write(to: url, options: .atomic)
            }
            return true
        } catch {
            GuardLog.logger.error("Could not save the journal: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}

private extension JSONEncoder {
    static var journal: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension JSONDecoder {
    static var journal: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
