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

    @Test func forcingJournalsAutomaticAndReleaseRestoresIt() {
        let stateGuard = makeGuard()
        #expect(stateGuard.holdGameMode(.forcedOn) == .held)
        #expect(fake.policy == .forcedOn)
        #expect(stateGuard.currentJournal().gameMode?.original == .automatic)

        stateGuard.releaseGameMode()
        #expect(fake.policy == .automatic)
        #expect(stateGuard.currentJournal().isEmpty)
    }

    /// Hard rule 2: back to what it was, never to "off" (and never to "automatic" if it wasn't).
    @Test func restoresThePreviousPolicyWhateverItWas() {
        fake.policy = .forcedOff
        let stateGuard = makeGuard()
        _ = stateGuard.holdGameMode(.forcedOn)
        stateGuard.releaseGameMode()
        #expect(fake.policy == .forcedOff)
        #expect(!fake.writes.contains(.automatic))
    }

    @Test func alreadyForcedByTheUserHoldsNothing() {
        fake.policy = .forcedOn
        let stateGuard = makeGuard()
        #expect(stateGuard.holdGameMode(.forcedOn) == .matchesSystem)
        #expect(fake.writes.isEmpty)
        stateGuard.releaseGameMode()
        #expect(fake.policy == .forcedOn)   // the user's own setting, left alone
    }

    @Test func withoutXcodeNothingChanges() {
        fake.policy = nil
        let stateGuard = makeGuard()
        #expect(stateGuard.holdGameMode(.forcedOn) == .unavailable)
        #expect(stateGuard.currentJournal().isEmpty)
    }

    @Test func userChangeWins() {
        let stateGuard = makeGuard()
        _ = stateGuard.holdGameMode(.forcedOn)
        fake.policy = .automatic   // the user ran `gamepolicyctl game-mode set auto`
        #expect(stateGuard.dropGameModeIfChangedElsewhere())
        #expect(stateGuard.currentJournal().gameMode == nil)
    }

    @Test func restoreAllRestoresGameModeToo() {
        let stateGuard = makeGuard()
        _ = stateGuard.holdGameMode(.forcedOn)
        // The watchdog: a fresh StateGuard on the same journal, after the app died.
        makeGuard(pid: 999).restoreAll(ifOwner: { $0 == 100 })
        #expect(fake.policy == .automatic)
        #expect(stateGuard.currentJournal().isEmpty)
    }

    @Test func unreadableKeepsTheEntry() {
        let stateGuard = makeGuard()
        _ = stateGuard.holdGameMode(.forcedOn)
        fake.policy = nil   // Xcode removed while forced
        stateGuard.restoreAll()
        #expect(stateGuard.currentJournal().gameMode?.original == .automatic)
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

@Suite("ProfileEngine: Game Mode")
struct GameModeProfileTests {
    private func game(_ name: String, exe: String, gameMode: Bool?) -> Profile {
        var profile = Profile(name: name, match: .init(executableName: exe))
        profile.whileRunning.gameMode = gameMode
        return profile
    }

    private let cs2 = FrontApp(bundleID: nil, executableName: "cs2.exe")
    private let other = FrontApp(bundleID: nil, executableName: "other.exe")
    private let steam = FrontApp(bundleID: nil, executableName: "steamwebhelper.exe")

    @Test func wantedWhileTheGameRuns() {
        var config = SleightConfig()
        config.profiles = [game("CS2", exe: "cs2.exe", gameMode: true)]
        #expect(ProfileEngine.gameModeWanted(config, running: [steam, cs2]) == ["CS2"])
        #expect(ProfileEngine.gameModeWanted(config, running: [steam]) == [])
    }

    @Test func onlyProfilesThatAskForIt() {
        var config = SleightConfig()
        config.profiles = [game("CS2", exe: "cs2.exe", gameMode: false),
                           game("Other", exe: "other.exe", gameMode: nil)]
        #expect(ProfileEngine.gameModeWanted(config, running: [cs2, other]).isEmpty)
    }

    @Test func firstMatchDecides() {
        var config = SleightConfig()
        config.profiles = [game("No GM", exe: "cs2.exe", gameMode: nil),
                           game("GM", exe: "cs2.exe", gameMode: true)]
        #expect(ProfileEngine.gameModeWanted(config, running: [cs2]).isEmpty)
    }

    /// Two games: held until the last one quits, with no counter to drift.
    @Test func twoGamesInFileOrderEachOnce() {
        var config = SleightConfig()
        config.profiles = [game("Other", exe: "other.exe", gameMode: true),
                           game("CS2", exe: "cs2.exe", gameMode: true)]
        #expect(ProfileEngine.gameModeWanted(config, running: [cs2, other, cs2]) == ["Other", "CS2"])
        #expect(ProfileEngine.gameModeWanted(config, running: [cs2]) == ["CS2"])
    }

    @Test func oldStringValueSkipsTheProfile() throws {
        let json = #"{"profiles":[{"match":{"executableName":"cs2.exe"},"whileRunning":{"gameMode":"forceOn"}}]}"#
        let config = try JSONDecoder().decode(SleightConfig.self, from: Data(json.utf8))
        #expect(config.profiles.isEmpty)
        #expect(config.skippedProfiles == 1)
    }
}
