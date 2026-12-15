import Foundation
import Testing

/// The Profiles window's editing rules (2d), all pure.

private func decodeConfig(_ json: String) throws -> SleightConfig {
    try JSONDecoder().decode(SleightConfig.self, from: Data(json.utf8))
}

private func encode(_ config: SleightConfig) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return String(decoding: try encoder.encode(config), as: UTF8.self)
}

private let cs2 = AppChoice(name: "cs2.exe", bundleID: nil, executableName: "cs2.exe")
private let safari = AppChoice(name: "Safari", bundleID: "com.apple.Safari", executableName: "Safari")

/// A file with a readable profile, one that can't be read, and another readable one.
private let mixed = """
{ "profiles": [
    { "name": "A", "match": { "executableName": "a.exe" } },
    { "name": "Typo", "match": { "executableName": "t.exe" },
      "whileFront": { "pointer": { "acceleration": "Off" } }, "extra": [1, 2.5, null, true] },
    { "name": "B", "match": { "bundleID": "com.example.b" } } ] }
"""

@Suite("Unreadable profiles are kept (2d)")
struct UnreadableProfileTests {
    @Test func keptInPlaceAsWritten() throws {
        let config = try decodeConfig(mixed)
        #expect(config.profiles.map(\.name) == ["A", "B"])
        #expect(config.skippedProfiles == 1)
        guard case .unreadable(_, let reason) = config.profileEntries[1] else {
            Issue.record("second entry should be unreadable"); return
        }
        #expect(reason.hasPrefix("whileFront.pointer.acceleration: "))

        // Saved and read back: still in the middle, and its contents unchanged (numbers too).
        let again = try decodeConfig(try encode(config))
        #expect(again == config)
        let json = try encode(again)
        #expect(json.contains(#""acceleration":"Off""#))
        #expect(json.contains(#""extra":[1,2.5,null,true]"#))
    }

    @Test func editingOthersKeepsIt() throws {
        var config = try decodeConfig(mixed)
        config.updateProfile(id: "exe:a.exe") { $0.name = "A2" }
        config.removeProfile(id: "bundle:com.example.b")
        _ = config.addProfile(.new(for: cs2))
        #expect(config.profileEntries.count == 3)
        #expect(config.profileEntries[1].isUnreadable)
        #expect(config.profiles.map(\.displayName) == ["A2", "cs2"])
    }

    @Test func settingProfilesKeepsUnreadableSlots() throws {
        var config = try decodeConfig(mixed)
        config.profiles = [Profile(name: "Only", match: .init(executableName: "o.exe"))]
        #expect(config.profileEntries.count == 2)
        #expect(config.profileEntries[0].profile?.name == "Only")
        #expect(config.profileEntries[1].isUnreadable)
    }

    @Test func canBeDeleted() throws {
        var config = try decodeConfig(mixed)
        let id = try #require(config.profileRows.first { $0.entry.isUnreadable }?.id)
        config.removeProfile(id: id)
        #expect(config.skippedProfiles == 0)
        #expect(config.profiles.count == 2)
    }
}

@Suite("Profiles window editing (2d)")
struct ProfileEditingTests {
    @Test func newProfileFollowsSleight() {
        let profile = Profile.new(for: safari)
        #expect(profile.name == "Safari")
        #expect(profile.match.bundleID == "com.apple.Safari")
        #expect(profile.match.executableName == nil)   // matched by bundle ID alone
        #expect(profile.whileFront == Profile.WhileFront())
        #expect(profile.whileRunning.gameMode == nil)
    }

    @Test func newWindowsGameDropsExe() {
        let profile = Profile.new(for: cs2)
        #expect(profile.name == "cs2")
        #expect(profile.match.executableName == "cs2.exe")
        #expect(profile.match.bundleID == nil)
    }

    @Test func crossOverGameRule() {
        #expect(Profile.new(for: cs2).isCrossOverGame)
        #expect(Profile(match: .init(executableName: "CS2.EXE")).isCrossOverGame)
        #expect(!Profile.new(for: safari).isCrossOverGame)
        #expect(!Profile(match: .init(executableName: "blender")).isCrossOverGame)
        #expect(!Profile(match: .init(bundleID: "x.y", executableName: "game.exe")).isCrossOverGame)
    }

    @Test func onePerApp() {
        var config = SleightConfig()
        let id = config.addProfile(.new(for: cs2))
        #expect(id == "exe:cs2.exe")
        #expect(config.addProfile(Profile(match: .init(executableName: "CS2.exe"))) == nil)
        #expect(config.profiles.count == 1)
        #expect(config.hasProfile(for: cs2))
        #expect(!config.hasProfile(for: safari))
    }

    @Test func hasProfileMatchesLikeTheEngine() {
        var config = SleightConfig()
        _ = config.addProfile(.new(for: safari))
        // The running app carries both; the profile matches by bundle ID.
        #expect(config.hasProfile(for: AppChoice(name: "Safari", bundleID: "com.apple.safari", executableName: "Safari")))
    }

    @Test func updateAndRemove() throws {
        var config = SleightConfig()
        let added = config.addProfile(.new(for: cs2))
        let id = try #require(added)
        config.updateProfile(id: id) {
            $0.whileFront.pointer.acceleration = .off
            $0.whileRunning.gameMode = true
        }
        #expect(config.profiles[0].whileFront.pointer.acceleration == .off)
        #expect(config.profiles[0].whileRunning.gameMode == true)
        config.updateProfile(id: "exe:nothing.exe") { $0.name = "x" }   // unknown: nothing
        #expect(config.profiles[0].name == "cs2")
        config.removeProfile(id: id)
        #expect(config.profiles.isEmpty)
    }

    @Test func rowIDsSurviveRenameAndOtherChanges() throws {
        var config = try decodeConfig(mixed)
        let before = config.profileRows.map(\.id)
        #expect(before == ["exe:a.exe", "unreadable", "bundle:com.example.b"])
        config.updateProfile(id: "exe:a.exe") { $0.name = "Renamed" }
        _ = config.addProfile(.new(for: cs2))
        #expect(Array(config.profileRows.map(\.id).prefix(3)) == before)
    }

    @Test func duplicatesByHandAreShadowed() throws {
        let config = try decodeConfig("""
        { "profiles": [
            { "name": "First", "match": { "executableName": "cs2.exe" } },
            { "name": "Second", "match": { "executableName": "CS2.exe" } },
            { "name": "Other", "match": { "executableName": "b.exe" } } ] }
        """)
        let rows = config.profileRows
        #expect(rows.map(\.id) == ["exe:cs2.exe", "exe:cs2.exe#2", "exe:b.exe"])
        #expect(rows.map(\.isShadowed) == [false, true, false])
    }

    @Test func settingChoiceMapsToTheConfig() {
        #expect(SettingChoice(nil as Bool?) == .sameAsSleight)
        #expect(SettingChoice(true) == .on)
        #expect(SettingChoice(false) == .off)
        #expect(SettingChoice(nil as Acceleration?) == .sameAsSleight)
        #expect(SettingChoice(Acceleration.off) == .off)
        #expect(SettingChoice.sameAsSleight.bool == nil)
        #expect(SettingChoice.on.bool == true)
        #expect(SettingChoice.off.acceleration == .off)
        #expect(SettingChoice.sameAsSleight.acceleration == nil)
    }
}

@Suite("Profile on/off (2d, decision EE1)")
struct ProfileOnOffTests {
    private let cs2App = FrontApp(bundleID: nil, executableName: "cs2.exe")

    private func cs2Profile(enabled: Bool?) -> Profile {
        var profile = Profile.new(for: cs2)
        profile.enabled = enabled
        profile.whileFront.scroll.reverse = false
        return profile
    }

    @Test func offProfileDoesNotApply() {
        var config = SleightConfig()
        config.profiles = [cs2Profile(enabled: false)]
        let effective = ProfileEngine.resolve(config, front: cs2App)
        #expect(effective.profileName == nil)
        #expect(effective.reverse == true)   // Sleight's own setting
        config.profiles = [cs2Profile(enabled: nil)]
        #expect(ProfileEngine.resolve(config, front: cs2App).profileName == "cs2")
    }

    @Test func offStillCountsAsTheAppsProfile() {
        var config = SleightConfig()
        config.profiles = [cs2Profile(enabled: false)]
        #expect(config.hasProfile(for: cs2))
        #expect(config.addProfile(.new(for: cs2)) == nil)
    }

    @Test func onlyOffIsSaved() throws {
        func json(_ enabled: Bool?) throws -> String {
            String(decoding: try JSONEncoder().encode(cs2Profile(enabled: enabled)), as: UTF8.self)
        }
        #expect(!(try json(nil)).contains("enabled"))
        #expect(!(try json(true)).contains("enabled"))
        #expect(try json(false).contains(#""enabled":false"#))
        var config = SleightConfig()
        config.profiles = [cs2Profile(enabled: false)]
        let again = try decodeConfig(try encode(config))
        #expect(again.profiles[0].isEnabled == false)
    }
}

@Suite("Empty name falls back (decision KK1)")
struct DefaultNameTests {
    @Test func appUsesItsOwnName() {
        let profile = Profile(match: .init(bundleID: "com.apple.TextEdit"))
        #expect(profile.defaultName(appName: "TextEdit") == "TextEdit")
    }

    @Test func appNotInstalledFallsBackToBundleID() {
        let profile = Profile(match: .init(bundleID: "com.example.gone"))
        #expect(profile.defaultName(appName: nil) == "com.example.gone")
    }

    @Test func windowsGameDropsExe() {
        let profile = Profile(match: .init(executableName: "cs2.exe"))
        #expect(profile.defaultName(appName: nil) == "cs2")
        #expect(Profile(match: .init(executableName: "Game.EXE")).defaultName(appName: nil) == "Game")
        #expect(Profile(match: .init(executableName: ".exe")).defaultName(appName: nil) == ".exe")
    }
}

@Suite("+ popover search and details (decisions QQ1, JJ)")
struct AddPopoverTests {
    let steam = AppChoice(name: "Steam", bundleID: "com.valvesoftware.steam", executableName: "steam_osx")
    let cs2 = AppChoice(name: "cs2.exe", bundleID: nil, executableName: "cs2.exe")

    @Test func searchFindsNameBundleIDOrExe() {
        #expect(steam.matches(search: "steam"))
        #expect(steam.matches(search: "com.valve"))
        #expect(steam.matches(search: "OSX"))
        #expect(cs2.matches(search: "CS2"))
        #expect(!steam.matches(search: "cs2"))
    }

    @Test func emptySearchMatchesAll() {
        #expect(steam.matches(search: ""))
        #expect(cs2.matches(search: "  "))
    }

    @Test func kindAndMatch() {
        #expect(steam.kindLabel == "App")
        #expect(steam.matchLabel == "com.valvesoftware.steam")
        #expect(cs2.kindLabel == "Windows game (CrossOver)")
        #expect(cs2.matchLabel == "cs2.exe")
    }
}
