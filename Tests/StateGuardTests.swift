import Foundation
import Testing

/// Stands in for the Mac's real acceleration setting, so the guard's rules can be tested without
/// touching the system. `value` is what "the system" currently has; nil = can't be read.
private final class FakeAcceleration {
    var value: Acceleration? = .on
    var failWrites = false
    var writes: [Acceleration] = []
    /// Runs just before a write lands, to check what the journal held at that moment.
    var beforeWrite: ((Acceleration) -> Void)?

    var io: AccelerationIO {
        AccelerationIO(
            read: { self.value },
            write: { new in
                self.beforeWrite?(new)
                guard !self.failWrites else { return false }
                self.writes.append(new)
                self.value = new
                return true
            }
        )
    }
}

@Suite("StateGuard")
struct StateGuardTests {
    private let folder: URL
    private let fake = FakeAcceleration()
    private var journalURL: URL { folder.appendingPathComponent("state-journal.json") }

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SleightGuardTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func makeGuard(pid: Int32 = 100) -> StateGuard {
        StateGuard(file: JournalFile(url: journalURL), acceleration: fake.io, pid: pid)
    }

    // MARK: - Hard rule 1: journal before change

    @Test func journalIsOnDiskBeforeTheChange() {
        let stateGuard = makeGuard()
        var journalAtWrite: StateJournal?
        fake.beforeWrite = { _ in journalAtWrite = JournalFile(url: journalURL).read() }

        #expect(stateGuard.holdAcceleration(.off) == .held)
        #expect(journalAtWrite?.pointerAcceleration?.original == .on)
        #expect(journalAtWrite?.pointerAcceleration?.applied == .off)
        #expect(journalAtWrite?.ownerPID == 100)
    }

    @Test func holdThenReleaseRestoresTheOriginal() {
        let stateGuard = makeGuard()
        _ = stateGuard.holdAcceleration(.off)
        #expect(fake.value == .off)

        stateGuard.releaseAcceleration()
        #expect(fake.value == .on)
        #expect(stateGuard.currentJournal().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: journalURL.path))
    }

    @Test func failedChangeLeavesNoEntry() {
        let stateGuard = makeGuard()
        fake.failWrites = true
        #expect(stateGuard.holdAcceleration(.off) == .unavailable)
        #expect(stateGuard.currentJournal().isEmpty)
    }

    @Test func unreadableSettingChangesNothing() {
        let stateGuard = makeGuard()
        fake.value = nil
        #expect(stateGuard.holdAcceleration(.off) == .unavailable)
        #expect(fake.writes.isEmpty)
        #expect(stateGuard.currentJournal().isEmpty)
    }

    // MARK: - Holding only what differs from the user's own value

    @Test func askingForTheSystemValueHoldsNothing() {
        let stateGuard = makeGuard()
        #expect(stateGuard.holdAcceleration(.on) == .matchesSystem)
        #expect(fake.writes.isEmpty)
        #expect(stateGuard.currentJournal().isEmpty)
    }

    @Test func togglingBackReleasesTheHold() {
        let stateGuard = makeGuard()
        _ = stateGuard.holdAcceleration(.off)
        #expect(stateGuard.holdAcceleration(.on) == .matchesSystem)
        #expect(fake.value == .on)
        #expect(stateGuard.currentJournal().isEmpty)
    }

    @Test func originalIsRecordedOnce() {
        let stateGuard = makeGuard()
        _ = stateGuard.holdAcceleration(.off)
        _ = stateGuard.holdAcceleration(.off)   // again: still holding, original unchanged
        #expect(stateGuard.currentJournal().pointerAcceleration?.original == .on)
        #expect(fake.writes == [.off])
    }

    @Test func systemValueIgnoresSleightsHold() {
        let stateGuard = makeGuard()
        _ = stateGuard.holdAcceleration(.off)
        #expect(stateGuard.systemAcceleration() == .on)
    }

    // MARK: - The user's own change wins

    @Test func outsideChangeDropsTheHold() {
        let stateGuard = makeGuard()
        _ = stateGuard.holdAcceleration(.off)
        fake.value = .on   // the user flips it back in System Settings

        #expect(stateGuard.dropAccelerationIfChangedElsewhere())
        #expect(stateGuard.currentJournal().isEmpty)
    }

    @Test func restoreLeavesAnOutsideChangeAlone() {
        let stateGuard = makeGuard()
        _ = stateGuard.holdAcceleration(.off)
        fake.value = .on
        fake.writes.removeAll()

        stateGuard.restoreAll()
        #expect(fake.writes.isEmpty)
        #expect(stateGuard.currentJournal().isEmpty)
    }

    @Test func noOutsideChangeKeepsTheHold() {
        let stateGuard = makeGuard()
        _ = stateGuard.holdAcceleration(.off)
        #expect(!stateGuard.dropAccelerationIfChangedElsewhere())
        #expect(stateGuard.currentJournal().pointerAcceleration != nil)
    }

    @Test func unreadableAtRestoreKeepsTheEntry() {
        let stateGuard = makeGuard()
        _ = stateGuard.holdAcceleration(.off)
        fake.value = nil

        stateGuard.restoreAll()
        #expect(stateGuard.currentJournal().pointerAcceleration?.original == .on)
    }

    // MARK: - Ownership (watchdog and launch)

    @Test func watchdogRestoresOnlyItsParentsEntries() {
        _ = makeGuard(pid: 100).holdAcceleration(.off)

        // A watchdog whose parent was PID 200 must not touch PID 100's changes.
        makeGuard(pid: 300).restoreAll(ifOwner: { $0 == nil || $0 == 200 })
        #expect(fake.value == .off)

        makeGuard(pid: 300).restoreAll(ifOwner: { $0 == nil || $0 == 100 })
        #expect(fake.value == .on)
        #expect(makeGuard().currentJournal().isEmpty)
    }

    @Test func leftoverEntriesSurviveANewGuard() {
        // A crash: the guard object is gone, the file stays. A new launch finds and restores it.
        _ = makeGuard(pid: 100).holdAcceleration(.off)
        let relaunched = makeGuard(pid: 101)
        #expect(relaunched.currentJournal().ownerPID == 100)
        relaunched.restoreAll()
        #expect(fake.value == .on)
    }

    // MARK: - Journal file

    @Test func unreadableJournalIsMovedAside() throws {
        try Data("{ not json".utf8).write(to: journalURL)
        let journal = JournalFile(url: journalURL).read()
        #expect(journal.isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names.contains { $0.hasPrefix("state-journal.invalid-") })
    }

    @Test func restoreDecision() {
        let hold = Hold(original: Acceleration.on, applied: .off, since: Date())
        #expect(RestoreDecision.decide(hold: hold, live: .off) == .restore)
        #expect(RestoreDecision.decide(hold: hold, live: .on) == .leaveChangedElsewhere)
        #expect(RestoreDecision.decide(hold: hold, live: nil) == .keepUnreadable)
    }
}

@Suite("Pointer config")
struct PointerConfigTests {
    private func decode(_ json: String) throws -> SleightConfig {
        try JSONDecoder().decode(SleightConfig.self, from: Data(json.utf8))
    }

    @Test func defaultsToSystem() throws {
        #expect(SleightConfig().global.pointer.acceleration == .system)
        #expect(try decode(#"{"global":{}}"#).global.pointer.acceleration == .system)
    }

    @Test func readsOff() throws {
        #expect(try decode(#"{"global":{"pointer":{"acceleration":"off"}}}"#).global.pointer.acceleration == .off)
    }

    @Test func unknownValueMeansDontTouch() throws {
        #expect(try decode(#"{"global":{"pointer":{"acceleration":"sideways"}}}"#).global.pointer.acceleration == .system)
    }

    @Test func settingMapsToHeldValue() {
        #expect(AccelerationSetting.system.held == nil)
        #expect(AccelerationSetting.off.held == .off)
        #expect(AccelerationSetting(.on) == .on)
    }
}
