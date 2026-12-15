import Foundation
import Testing

private func decodeConfig(_ json: String) throws -> SleightConfig {
    try JSONDecoder().decode(SleightConfig.self, from: Data(json.utf8))
}

private let cs2 = FrontApp(bundleID: nil, executableName: "cs2.exe")
private let safari = FrontApp(bundleID: "com.apple.Safari", executableName: "Safari")

private func profile(_ name: String, exe: String? = nil, bundle: String? = nil,
                     acceleration: Acceleration? = nil, enforce: Bool? = nil,
                     reverse: Bool? = nil, smooth: Bool? = nil) -> Profile {
    var front = Profile.WhileFront()
    front.pointer = .init(acceleration: acceleration, enforce: enforce)
    front.scroll = .init(reverse: reverse, smooth: smooth)
    return Profile(name: name, match: .init(bundleID: bundle, executableName: exe), whileFront: front)
}

@Suite("ProfileEngine")
struct ProfileEngineTests {
    @Test func noProfileMeansGlobalSettings() {
        let config = SleightConfig()
        let effective = ProfileEngine.resolve(config, front: safari)
        #expect(effective.profileName == nil)
        #expect(effective.acceleration == .system)   // macOS's own: Sleight has no setting for it
        #expect(effective.reverse == true)
        #expect(!effective.enforceAcceleration)
        #expect(!effective.profileSetsAcceleration && !effective.profileSetsReverse)
    }

    @Test func matchesExecutableNameIgnoringCase() {
        var config = SleightConfig()
        config.profiles = [profile("CS2", exe: "CS2.EXE", acceleration: .off)]
        #expect(ProfileEngine.resolve(config, front: cs2).profileName == "CS2")
        #expect(ProfileEngine.resolve(config, front: safari).profileName == nil)
    }

    /// Spike 1: a game started from its launcher shows up as the launcher (its bundle ID,
    /// executable `wineloader`), and the game's profile must still apply.
    @Test func matchesTheGamesLauncher() {
        var config = SleightConfig()
        config.profiles = [profile("CS2", exe: "cs2.exe", acceleration: .off)]
        let launched = FrontApp(bundleID: "com.eyeofgrimm.sleight.launcher.cs2-exe", executableName: "wineloader")
        #expect(ProfileEngine.resolve(config, front: launched).profileName == "CS2")
        let other = FrontApp(bundleID: "com.eyeofgrimm.sleight.launcher.other-exe", executableName: "wineloader")
        #expect(ProfileEngine.resolve(config, front: other).profileName == nil)
    }

    @Test func matchesBundleIDIgnoringCase() {
        var config = SleightConfig()
        config.profiles = [profile("Safari", bundle: "com.apple.safari", reverse: false)]
        let effective = ProfileEngine.resolve(config, front: safari)
        #expect(effective.profileName == "Safari")
        #expect(effective.reverse == false)
    }

    @Test func firstMatchWins() {
        var config = SleightConfig()
        config.profiles = [profile("First", exe: "cs2.exe", reverse: false),
                           profile("Second", exe: "cs2.exe", reverse: true)]
        #expect(ProfileEngine.resolve(config, front: cs2).profileName == "First")
    }

    @Test func leftOutSettingsFollowGlobal() {
        var config = SleightConfig()
        config.global.scroll.reverseWheel = true
        config.profiles = [profile("CS2", exe: "cs2.exe", smooth: false)]
        let effective = ProfileEngine.resolve(config, front: cs2)
        #expect(effective.acceleration == .system)      // left alone
        #expect(effective.reverse == true)              // global
        #expect(effective.smooth == false)              // profile
        #expect(!effective.profileSetsAcceleration)
        #expect(!effective.profileSetsReverse)
        #expect(effective.profileSetsSmooth)
    }

    @Test func profileSetsAcceleration() {
        var config = SleightConfig()
        config.profiles = [profile("CS2", exe: "cs2.exe", acceleration: .off)]
        let effective = ProfileEngine.resolve(config, front: cs2)
        #expect(effective.acceleration == .off)
        #expect(effective.profileSetsAcceleration)
    }

    @Test func enforceIsOnByDefault() {
        var config = SleightConfig()
        config.profiles = [profile("CS2", exe: "cs2.exe", acceleration: .off)]
        #expect(ProfileEngine.resolve(config, front: cs2).enforceAcceleration)

        config.profiles = [profile("CS2", exe: "cs2.exe", acceleration: .off, enforce: false)]
        #expect(!ProfileEngine.resolve(config, front: cs2).enforceAcceleration)
    }

    @Test func enforceNeedsAnAcceleration() {
        var config = SleightConfig()
        config.profiles = [profile("CS2", exe: "cs2.exe", enforce: true, reverse: false)]
        #expect(!ProfileEngine.resolve(config, front: cs2).enforceAcceleration)
    }

    @Test func passThroughIsBothOff() {
        var config = SleightConfig()
        config.global.scroll.smooth.enabled = true
        config.profiles = [profile("CS2", exe: "cs2.exe", reverse: false, smooth: false)]
        let effective = ProfileEngine.resolve(config, front: cs2)
        #expect(!effective.reverse && !effective.smooth)
    }

    @Test func nameFallsBackToTheMatch() {
        let unnamed = Profile(match: .init(executableName: "cs2.exe"))
        #expect(unnamed.displayName == "cs2.exe")
    }
}

@Suite("Profiles in the config file")
struct ProfileConfigTests {
    @Test func readsThePlanExample() throws {
        let config = try decodeConfig("""
        { "profiles": [ { "name": "Counter-Strike 2",
                          "match": { "executableName": "cs2.exe" },
                          "whileFront": { "pointer": { "acceleration": "off", "enforce": true },
                                          "scroll": { "reverse": true, "smooth": false } },
                          "whileRunning": { "gameMode": true } } ] }
        """)
        let p = try #require(config.profiles.first)
        #expect(config.skippedProfiles == 0)
        #expect(p.name == "Counter-Strike 2")
        #expect(p.match.executableName == "cs2.exe")
        #expect(p.whileFront.pointer.acceleration == .off)
        #expect(p.whileFront.scroll.reverse == true)
        #expect(p.whileFront.scroll.smooth == false)
        #expect(p.whileRunning.gameMode == true)
    }

    @Test func badProfileIsSkippedOthersKept() throws {
        let config = try decodeConfig("""
        { "profiles": [
            { "name": "Typo", "match": { "executableName": "a.exe" },
              "whileFront": { "pointer": { "acceleration": "Off" } } },
            { "name": "No match", "match": {} },
            null,
            "not a profile",
            { "name": "Good", "match": { "executableName": "b.exe" } } ] }
        """)
        #expect(config.profiles.map(\.name) == ["Good"])
        #expect(config.skippedProfiles == 4)
    }

    @Test func savedProfileStaysShort() throws {
        var config = SleightConfig()
        config.profiles = [profile("CS2", exe: "cs2.exe", acceleration: .off)]
        let json = String(decoding: try JSONEncoder().encode(config), as: UTF8.self)
        #expect(json.contains("\"acceleration\":\"off\""))
        #expect(!json.contains("\"scroll\":{}"))         // empty parts left out
        #expect(!json.contains("whileRunning"))
        #expect(!json.contains("skippedProfiles"))       // never saved
    }

    @Test func roundTripKeepsEverything() throws {
        let original = try decodeConfig("""
        { "profiles": [ { "match": { "bundleID": "com.example.game" },
                          "whileFront": { "scroll": { "smooth": false } },
                          "whileRunning": { "gameMode": true } } ] }
        """)
        let again = try JSONDecoder().decode(SleightConfig.self, from: JSONEncoder().encode(original))
        #expect(again == original)
    }

    @Test func smoothPlaceholderDefaultsOff() throws {
        #expect(SleightConfig().global.scroll.smooth.enabled == false)
        #expect(try decodeConfig(#"{"global":{"scroll":{"smooth":{"enabled":true}}}}"#).global.scroll.smooth.enabled)
    }
}

@Suite("Config reload while running")
struct ConfigReloadTests {
    let folder: URL
    var file: URL { folder.appendingPathComponent("config.json") }

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("SleightReloadTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func write(_ json: String) throws { try Data(json.utf8).write(to: file) }
    private func contents() throws -> String { try String(contentsOf: file, encoding: .utf8) }

    /// 2d: a profile that can't be read is kept as written, and the rest of the file saves
    /// (replaces 2b's "a skipped profile stops writing").
    @Test func unreadableProfileIsKeptWhenSaving() throws {
        let typo = #"{"profiles":[{"match":{"executableName":"a.exe"},"whileFront":{"pointer":{"acceleration":"Off"}}},{"match":{"executableName":"b.exe"}}]}"#
        try write(typo)
        let store = ConfigStore(fileURL: file)
        var (config, outcome) = store.load()
        #expect(outcome == .skippedProfiles(1))
        #expect(!store.isReadOnly)
        config.global.scroll.reverseWheel = false
        try store.save(config)
        let again = try #require(store.reload())
        #expect(again.global.scroll.reverseWheel == false)         // the edit saved
        #expect(again.skippedProfiles == 1)                         // the typo is still there…
        #expect(try contents().contains(#""acceleration" : "Off""#)) // …exactly as written
        #expect(again.profiles.map(\.match.executableName) == ["b.exe"])
    }

    @Test func unreadableEditIsLeftAlone() throws {
        let store = ConfigStore(fileURL: file)
        _ = store.load()                         // creates defaults
        try write("{ \"global\": ")              // a save in the middle of an edit
        #expect(store.reload() == nil)
        if case .unreadable = store.readOnlyReason {} else { Issue.record("should be read-only: unreadable") }
        #expect(try contents() == "{ \"global\": ")   // not moved aside, not overwritten
        try store.save(SleightConfig())
        #expect(try contents() == "{ \"global\": ")   // and not written while broken
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(!names.contains { $0.contains("invalid") })
    }

    /// Decision LL1: a missing comma (the 2d test pass) is reported with its line.
    @Test func brokenSaveGivesTheLine() throws {
        let store = ConfigStore(fileURL: file)
        _ = store.load()
        try write("{\n  \"profiles\": [\n    { \"match\": { \"executableName\": \"a.exe\" } }\n    { \"match\": { \"executableName\": \"b.exe\" } }\n  ]\n}\n")
        #expect(store.reload() == nil)
        #expect(store.readOnlyReason == .unreadable(line: 4))
        try write(#"{"profiles":[]}"#)
        #expect(store.reload() != nil)
        #expect(store.readOnlyReason == nil)
    }

    @Test func fixedFileIsWrittenAgain() throws {
        let store = ConfigStore(fileURL: file)
        _ = store.load()
        try write("{ broken")
        #expect(store.reload() == nil)
        try write(#"{"global":{"scroll":{"reverseWheel":false}}}"#)
        let reloaded = try #require(store.reload())
        #expect(reloaded.global.scroll.reverseWheel == false)
        try store.save(reloaded)
        #expect(try contents().contains("\"reverseWheel\" : false"))
        #expect(try contents().contains("schemaVersion"))   // written by Sleight again
    }
}
