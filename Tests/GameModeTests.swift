import Foundation
import Testing

/// Stands in for the Mac's Game Mode policy (`gamepolicyctl`), so the guard's rules can be tested
/// without touching the system. nil = can't be read (no Xcode).
private final class FakeGameMode {
    var policy: GameModePolicy? = .automatic
    var writes: [GameModePolicy] = []

    var io: GameModeIO {
        GameModeIO(
            read: { self.policy },
            write: { new in
                guard self.policy != nil else { return false }
                self.writes.append(new)
                self.policy = new
                return true
            }
        )
    }
}

/// Acceleration that never changes, so these tests only touch Game Mode.
private var steadyAcceleration: AccelerationIO {
    AccelerationIO(read: { .off }, write: { _ in true })
}

@Suite("StateGuard: Game Mode")
struct GameModeGuardTests {
    private let folder: URL
    private let fake = FakeGameMode()
    private var journalURL: URL { folder.appendingPathComponent("state-journal.json") }

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SleightGameModeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func makeGuard(pid: Int32 = 100) -> StateGuard {
        StateGuard(file: JournalFile(url: journalURL), acceleration: steadyAcceleration, gameMode: fake.io, pid: pid)
    }

    /// A journal entry as a 2c build left it: Game Mode forced on by PID 100.
    private func leaveForcedEntry(original: GameModePolicy = .automatic) {
        fake.policy = .forcedOn
        JournalFile(url: journalURL).update { journal in
            journal.ownerPID = 100
            journal.gameMode = Hold(original: original, applied: .forcedOn, since: Date())
        }
    }

    /// GG1: Sleight no longer forces Game Mode, but a leftover from a 2c build is still put back,
    /// by the watchdog or at the next launch.
    @Test func leftoverIsRestored() {
        leaveForcedEntry()
        makeGuard(pid: 999).restoreAll(ifOwner: { $0 == 100 })
        #expect(fake.policy == .automatic)
        #expect(makeGuard().currentJournal().isEmpty)
    }

    /// Hard rule 2: back to what it was, never to "off" (and never to "automatic" if it wasn't).
    @Test func restoresThePreviousPolicyWhateverItWas() {
        leaveForcedEntry(original: .forcedOff)
        makeGuard().restoreAll()
        #expect(fake.policy == .forcedOff)
        #expect(!fake.writes.contains(.automatic))
    }

    @Test func userChangeIsLeftAlone() {
        leaveForcedEntry()
        fake.policy = .automatic   // the user already set it back themselves
        makeGuard().restoreAll()
        #expect(fake.writes.isEmpty)
        #expect(makeGuard().currentJournal().isEmpty)
    }

    @Test func unreadableKeepsTheEntry() {
        leaveForcedEntry()
        fake.policy = nil   // Xcode removed since
        makeGuard().restoreAll()
        #expect(makeGuard().currentJournal().gameMode?.original == .automatic)
    }
}

@Suite("gamepolicyctl output")
struct GameModeToolTests {
    @Test func readsEachPolicy() {
        let automatic = "Game mode is off.\nGame mode enablement policy is currently \u{1B}[0;33mautomatic\u{1B}[0;0m. The system must meet all specified requirements to enable game mode.\n"
        let forced = "Game mode is on.\nGame mode enablement policy is currently disabled. Game mode is \u{1B}[0;32mforced always on\u{1B}[0;0m.\n"
        let off = "Game mode is off.\nGame mode enablement policy is currently disabled. Game mode is forced always off.\n"
        #expect(GameModeTool.parsePolicy(automatic) == .automatic)
        #expect(GameModeTool.parsePolicy(forced) == .forcedOn)
        #expect(GameModeTool.parsePolicy(off) == .forcedOff)
    }

    @Test func unknownTextIsNotAGuess() {
        #expect(GameModeTool.parsePolicy("") == nil)
        #expect(GameModeTool.parsePolicy("Game mode is on.\n") == nil)
        #expect(GameModeTool.parsePolicy("Game mode enablement policy is something new.\n") == nil)
    }
}

@Suite("Game Mode in profiles")
struct GameModeProfileTests {
    @Test func oldStringValueSkipsTheProfile() throws {
        let json = #"{"profiles":[{"match":{"executableName":"cs2.exe"},"whileRunning":{"gameMode":"forceOn"}}]}"#
        let config = try JSONDecoder().decode(SleightConfig.self, from: Data(json.utf8))
        #expect(config.profiles.isEmpty)
        #expect(config.skippedProfiles == 1)
    }
}
