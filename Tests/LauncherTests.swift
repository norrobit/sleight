import CoreGraphics
import Foundation
import Testing

// Step 2e: the pure parts of the Game Mode launcher (2d architecture point 6).

private let cs2Exe = #"C:\Program Files (x86)\Steam\steamapps\common\Counter-Strike Global Offensive\game\bin\win64\cs2.exe"#
private let prefix = "/Users/x/Library/Application Support/CrossOver/Bottles/Steam CS"
private let cs2Root = "\(prefix)/drive_c/Program Files (x86)/Steam/steamapps/common/Counter-Strike Global Offensive"

private func cs2Details(appID: String? = "730") -> LaunchDetails {
    LaunchDetails(bottle: "Steam CS", exe: cs2Exe, arguments: ["-steam", "-novid"],
                  workingFolder: #"C:\Program Files (x86)\Steam\steamapps\common\Counter-Strike Global Offensive"#,
                  steamAppID: appID)
}

@Suite("Launcher identity")
struct LauncherIdentityTests {
    @Test func bundleIDComesFromTheExeName() {
        #expect(LauncherIdentity.bundleID(forExe: "cs2.exe") == "com.eyeofgrimm.sleight.launcher.cs2-exe")
        #expect(LauncherIdentity.bundleID(forExe: "DarkSoulsIII.EXE") == "com.eyeofgrimm.sleight.launcher.darksoulsiii-exe")
        #expect(LauncherIdentity.bundleID(forExe: "Alan Wake.exe") == "com.eyeofgrimm.sleight.launcher.alan-wake-exe")
    }

    @Test func recognisesItsLaunchers() {
        #expect(LauncherIdentity.isLauncher(bundleID: "com.eyeofgrimm.sleight.launcher.cs2-exe"))
        #expect(LauncherIdentity.isLauncher(bundleID: "COM.EYEOFGRIMM.SLEIGHT.LAUNCHER.CS2-EXE"))
        #expect(!LauncherIdentity.isLauncher(bundleID: "com.eyeofgrimm.sleight"))
        #expect(!LauncherIdentity.isLauncher(bundleID: nil))
    }

    @Test func nameAndFileName() {
        #expect(LauncherIdentity.displayName(profileName: "Counter-Strike 2") == "Counter-Strike 2 (Game Mode)")
        #expect(LauncherIdentity.fileName(profileName: "Counter-Strike 2") == "Counter-Strike 2 (Game Mode).app")
        #expect(LauncherIdentity.fileName(profileName: "AC/DC: Live") == "AC-DC- Live (Game Mode).app")
    }
}

@Suite("Windows paths")
struct WindowsPathTests {
    @Test func windowsToMac() {
        #expect(WindowsPath.macPath(for: #"C:\Games\a.exe"#, prefix: "/b") == "/b/drive_c/Games/a.exe")
        #expect(WindowsPath.macPath(for: "c:/Games/a.exe", prefix: "/b") == "/b/drive_c/Games/a.exe")
        #expect(WindowsPath.macPath(for: #"D:\x\y"#, prefix: "/b") == "/b/dosdevices/d:/x/y")
        #expect(WindowsPath.macPath(for: #"C:\"#, prefix: "/b") == "/b/drive_c")
        #expect(WindowsPath.macPath(for: "relative.exe", prefix: "/b") == nil)
    }

    @Test func macToWindows() throws {
        let split = try #require(WindowsPath.split(macPath: cs2Root))
        #expect(split.prefix == prefix)
        #expect(split.windows == #"C:\Program Files (x86)\Steam\steamapps\common\Counter-Strike Global Offensive"#)
        #expect(WindowsPath.bottleName(prefix: split.prefix) == "Steam CS")
        #expect(WindowsPath.split(macPath: "/Users/x/Documents") == nil)
        #expect(WindowsPath.split(macPath: "/x/drive_cx/y") == nil)
        #expect(WindowsPath.split(macPath: "/x/drive_c")?.windows == #"C:\"#)
    }

    @Test func roundTrip() throws {
        let mac = try #require(WindowsPath.macPath(for: cs2Exe, prefix: prefix))
        #expect(WindowsPath.split(macPath: mac)?.windows == cs2Exe)
    }

    @Test func fileAndFolder() {
        #expect(WindowsPath.fileName(cs2Exe) == "cs2.exe")
        #expect(WindowsPath.folder(#"C:\a\b\c.exe"#) == #"C:\a\b"#)
    }
}

@Suite("Process arguments")
struct ProcessArgsTests {
    private func bytes(argc: Int32, exec: String, args: [String], env: [String] = ["A=1"]) -> [UInt8] {
        var out = withUnsafeBytes(of: argc) { Array($0) }
        out += Array(exec.utf8) + [0, 0, 0, 0]   // path, then NUL padding
        for arg in args { out += Array(arg.utf8) + [0] }
        for entry in env { out += Array(entry.utf8) + [0] }
        return out
    }

    @Test func readsArgumentsNotEnvironment() {
        let raw = bytes(argc: 3, exec: "/x/wineloader", args: [cs2Exe, "-steam", "-novid"])
        #expect(ProcessReader.parseProcArgs(raw) == [cs2Exe, "-steam", "-novid"])
    }

    @Test func rejectsShortOrEmpty() {
        #expect(ProcessReader.parseProcArgs([1, 0]) == nil)
        #expect(ProcessReader.parseProcArgs(bytes(argc: 0, exec: "/x", args: [])) == nil)
        // Says 3 arguments, has 1.
        #expect(ProcessReader.parseProcArgs(bytes(argc: 3, exec: "/x", args: ["a"], env: [])) == nil)
    }
}

@Suite("Learning launch details")
struct LaunchLearnerTests {
    @Test func cs2FromSteam() throws {
        let files = ["\(cs2Root)/game/bin/win64/steam_appid.txt": "730\n"]
        let details = try #require(LaunchLearner.details(
            arguments: [cs2Exe, "-steam", "-nojoy", "-novid", "-high"], workingFolder: cs2Root,
            readFile: { files[$0] }, listFolder: { _ in [] }))
        #expect(details.bottle == "Steam CS")
        #expect(details.exe == cs2Exe)
        #expect(details.arguments == ["-steam", "-nojoy", "-novid", "-high"])
        #expect(details.workingFolder == #"C:\Program Files (x86)\Steam\steamapps\common\Counter-Strike Global Offensive"#)
        #expect(details.steamAppID == "730")
    }

    @Test func appIDFromManifestWhenNoTextFile() throws {
        let steamapps = "\(prefix)/drive_c/Program Files (x86)/Steam/steamapps"
        let manifest = """
        "AppState"
        {
        \t"appid"\t\t"730"
        \t"name"\t\t"Counter-Strike 2"
        \t"installdir"\t\t"Counter-Strike Global Offensive"
        }
        """
        let details = try #require(LaunchLearner.details(
            arguments: [cs2Exe], workingFolder: cs2Root,
            readFile: { $0 == "\(steamapps)/appmanifest_730.acf" ? manifest : nil },
            listFolder: { $0 == steamapps ? ["appmanifest_228980.acf", "appmanifest_730.acf"] : [] }))
        #expect(details.steamAppID == "730")
    }

    /// Path of Exile 2: the running game's arguments end with an empty one Steam didn't give it.
    @Test func emptyArgumentsAtTheEndAreDropped() throws {
        let details = try #require(LaunchLearner.details(
            arguments: [cs2Exe, "--nopatch", ""], workingFolder: cs2Root,
            readFile: { _ in nil }, listFolder: { _ in [] }))
        #expect(details.arguments == ["--nopatch"])
        #expect(LaunchLearner.withoutTrailingEmpty(["-name", "", "-high", "", ""]) == ["-name", "", "-high"])
        #expect(LaunchLearner.withoutTrailingEmpty([""]) == [])
    }

    @Test func gameOutsideSteam() throws {
        let exe = #"C:\Program Files\Dark Souls III\Game\DarkSoulsIII.exe"#
        let folder = "/b/Dark Souls III/drive_c/Program Files/Dark Souls III/Game"
        let details = try #require(LaunchLearner.details(arguments: [exe], workingFolder: folder,
                                                         readFile: { _ in nil }, listFolder: { _ in [] }))
        #expect(details.bottle == "Dark Souls III")
        #expect(details.steamAppID == nil)
        #expect(!details.isSteamGame)
    }

    @Test func notACrossOverGame() {
        #expect(LaunchLearner.details(arguments: ["/Applications/Foo.app/Contents/MacOS/Foo"], workingFolder: "/",
                                      readFile: { _ in nil }, listFolder: { _ in [] }) == nil)
        #expect(LaunchLearner.details(arguments: [cs2Exe], workingFolder: "/Users/x",
                                      readFile: { _ in nil }, listFolder: { _ in [] }) == nil)
    }

    @Test func steamFolderAndInstallFolder() {
        let details = cs2Details()
        #expect(details.isSteamGame)
        #expect(details.steamFolder == #"C:\Program Files (x86)\Steam"#)
        #expect(LaunchLearner.installFolderName(exe: cs2Exe) == "Counter-Strike Global Offensive")
    }

    @Test func manifestNeedsBothValues() {
        #expect(SteamManifest(text: "\"appid\"\t\"1\"") == nil)
        #expect(SteamManifest(text: "\"AppID\"\t\t\"1\"\n\"installdir\"\t\t\"X\"")?.appID == "1")
    }
}

@Suite("Steam ready")
struct SteamLogTests {
    private let utc = TimeZone(identifier: "UTC")!
    private func date(_ text: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = utc
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.date(from: text)!
    }

    private let finished = "[2026-12-15 16:04:32] Client version: 1794536281\r\n[2026-12-15 16:04:33] Console Log Start\r\n[2026-12-15 16:04:47] System startup time: 15.37 seconds\r\n"

    @Test func readyAfterStartupLine() {
        #expect(SteamLog.isReady(log: finished, notBefore: nil, timeZone: utc))
    }

    @Test func notReadyWhileANewSessionStarts() {
        let starting = finished + "\r\n[2026-12-15 17:00:00] Client version: 1794536281\r\n"
        #expect(!SteamLog.isReady(log: starting, notBefore: nil, timeZone: utc))
    }

    @Test func oldLineDoesntCountWhenSteamWasJustOpened() {
        #expect(!SteamLog.isReady(log: finished, notBefore: date("2026-12-15 17:00:00"), timeZone: utc))
        #expect(SteamLog.isReady(log: finished, notBefore: date("2026-12-15 16:04:40"), timeZone: utc))
    }

    @Test func emptyLogIsNotReady() {
        #expect(!SteamLog.isReady(log: "", notBefore: nil, timeZone: utc))
    }
}

@Suite("CrossOver output")
struct CrossOverOutputTests {
    @Test func environmentWithWindowsLineEnds() {
        let env = CrossOver.parseEnvironment("CX_BOTTLE=Steam CS\r\nWINEPREFIX=/b/Steam CS\r\nWINELOADER=/x/wineloader\r\nEMPTY=\r\n")
        #expect(env["WINEPREFIX"] == "/b/Steam CS")
        #expect(env["WINELOADER"] == "/x/wineloader")
        #expect(env["EMPTY"] == "")
    }

    @Test func missingBottle() {
        #expect(CrossOver.saysBottleNotFound("bottle 'X' not found in '/Users/x/Library/Application Support/CrossOver/Bottles'"))
        #expect(!CrossOver.saysBottleNotFound("WINEPREFIX=/b"))
    }

    @Test func shortcutScript() {
        let script = #"exec "/Applications/CrossOver.app/Contents/SharedSupport/CrossOver/bin/wine" --bottle "Steam CS" --check --wait-children --start "C:/users/crossover/AppData/Roaming/Microsoft/Windows/Start Menu/Programs/Steam/Counter-Strike 2.url" "$@""#
        #expect(ShortcutScript.startTarget(script) == "C:/users/crossover/AppData/Roaming/Microsoft/Windows/Start Menu/Programs/Steam/Counter-Strike 2.url")
        #expect(ShortcutScript.startTarget("exec wine") == nil)
    }

    @Test func shortcutPointsToTheGame() {
        let url = Data("[InternetShortcut]\r\nURL=steam://rungameid/730\r\n".utf8)
        #expect(ShortcutScript.points(to: cs2Details(), exeName: "cs2.exe", contents: url))
        #expect(!ShortcutScript.points(to: cs2Details(appID: "440"), exeName: "tf2.exe", contents: url))
        let lnk = "C:\\Games\\DarkSoulsIII.exe".data(using: .utf16LittleEndian)!
        let ds3 = LaunchDetails(bottle: "DS3", exe: #"C:\Games\DarkSoulsIII.exe"#)
        #expect(ShortcutScript.points(to: ds3, exeName: "DarkSoulsIII.exe", contents: Data([0x4c, 0, 0, 0]) + lnk))
    }
}

@Suite("Launcher bundle")
struct LauncherBundleTests {
    @Test func infoPlistMarksAGameAndCarriesTheDetails() throws {
        let info = LauncherMaker.infoPlist(bundleID: "com.eyeofgrimm.sleight.launcher.cs2-exe", profileName: "Counter-Strike 2",
                                           details: cs2Details(), sleightBundleID: "com.eyeofgrimm.sleight",
                                           hasIcon: true, helperFingerprint: "abc")
        #expect(info["CFBundleIdentifier"] as? String == "com.eyeofgrimm.sleight.launcher.cs2-exe")
        #expect(info["CFBundleName"] as? String == "Counter-Strike 2 (Game Mode)")
        #expect(info["LSApplicationCategoryType"] as? String == "public.app-category.games")
        #expect(info["LSSupportsGameMode"] as? Bool == true)
        #expect(info["GCSupportsGameMode"] as? Bool == true)
        #expect(info["CFBundleIconFile"] as? String == "Game")
        #expect(info["SleightBundleID"] as? String == "com.eyeofgrimm.sleight")
        #expect(info["SleightLauncherBuild"] as? String == "abc")
        #expect(info["LSUIElement"] == nil)   // the game needs its Dock icon and menu bar

        // What the launcher reads back.
        let raw = try #require(info["SleightLaunch"])
        let data = try PropertyListSerialization.data(fromPropertyList: raw, format: .binary, options: 0)
        #expect(try PropertyListDecoder().decode(LaunchDetails.self, from: data) == cs2Details())
        // And the plist as a whole can be written.
        _ = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
    }

    @Test func noIconKeyWithoutAnIcon() {
        let info = LauncherMaker.infoPlist(bundleID: "x", profileName: "X", details: cs2Details(),
                                           sleightBundleID: "s", hasIcon: false, helperFingerprint: "f")
        #expect(info["CFBundleIconFile"] == nil)
    }

    @Test func wantedLaunchers() {
        var game = Profile(name: "CS2", match: .init(executableName: "cs2.exe"))
        game.whileRunning.gameMode = true
        game.launcher = cs2Details()
        var notLearned = Profile(name: "DS3", match: .init(executableName: "ds3.exe"))
        notLearned.whileRunning.gameMode = true
        var off = game
        off.match = .init(executableName: "other.exe")
        off.whileRunning.gameMode = nil
        var disabled = game
        disabled.match = .init(executableName: "kept.exe")
        disabled.enabled = false   // FF1: an off profile keeps its launcher

        let wanted = LauncherSupervisor.wanted(from: [game, notLearned, off, disabled])
        #expect(wanted.map(\.bundleID) == ["com.eyeofgrimm.sleight.launcher.cs2-exe", "com.eyeofgrimm.sleight.launcher.kept-exe"])
        #expect(wanted.first?.profileName == "CS2")
    }

    @Test func profileKeepsLauncherBlockInTheFile() throws {
        var profile = Profile(name: "CS2", match: .init(executableName: "cs2.exe"))
        let bare = String(decoding: try JSONEncoder().encode(profile), as: UTF8.self)
        #expect(!bare.contains("launcher"))
        profile.launcher = cs2Details()
        let data = try JSONEncoder().encode(profile)
        #expect(try JSONDecoder().decode(Profile.self, from: data).launcher == cs2Details())
    }

    /// 2e test pass, section 6: changing a profile's match rewrites its launcher in place with a
    /// new bundle ID. The clean-up that follows must see the new ID, or it trashes the launcher
    /// it just wrote as "no longer wanted" (macOS's Bundle cache kept the old ID for that path).
    @Test func launcherRewrittenInPlaceReadsAsItsNewID() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sleight-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = folder.appendingPathComponent("CS2 (Game Mode).app")
        let maker = LauncherMaker(folder: folder)

        try writeBundle(at: app, id: "com.eyeofgrimm.sleight.launcher.cs2-exe")
        #expect(maker.existingLaunchers().map(\.1) == ["com.eyeofgrimm.sleight.launcher.cs2-exe"])

        try writeBundle(at: app, id: "com.eyeofgrimm.sleight.launcher.cs2x-exe")
        #expect(maker.existingLaunchers().map(\.1) == ["com.eyeofgrimm.sleight.launcher.cs2x-exe"])
    }

    private func writeBundle(at app: URL, id: String) throws {
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
    }
}

@Suite("Launcher health")
struct LauncherHealthTests {
    private let day = Date(timeIntervalSince1970: 1_800_000_000)
    private func record(_ result: LauncherRecord.Result, problem: LauncherProblem? = nil,
                        cx: String? = "26.3", mac: String = "27.2.1") -> LauncherRecord {
        LauncherRecord(result: result, problem: problem, bottle: "Steam CS", date: day,
                       crossOverVersion: cx, macOSVersion: mac)
    }

    @Test func waitingWithoutARecord() {
        #expect(LauncherHealth.from(nil, crossOverNow: "26.3", macOSNow: "27.2.1") == .waiting)
    }

    @Test func workingWithTheSameVersions() {
        #expect(LauncherHealth.from(record(.working), crossOverNow: "26.3", macOSNow: "27.2.1")
                == .working(date: day, crossOver: "26.3", macOS: "27.2.1"))
    }

    @Test func notCheckedAfterAnUpdate() {
        #expect(LauncherHealth.from(record(.working), crossOverNow: "26.4", macOSNow: "27.2.1")
                == .notChecked(crossOverNow: "26.4", macOSNow: "27.2.1", crossOverChanged: true, macOSChanged: false))
        // Broken before an update: it may be fixed now, so not judged.
        if case .notChecked = LauncherHealth.from(record(.broken, problem: .noGameMode), crossOverNow: "26.3", macOSNow: "27.3") {} else {
            Issue.record("expected notChecked")
        }
    }

    @Test func brokenStaysBrokenWithTheSameVersions() {
        #expect(LauncherHealth.from(record(.broken, problem: .crossOverMissing, cx: nil), crossOverNow: nil, macOSNow: "27.2.1")
                == .broken(problem: .crossOverMissing, bottle: "Steam CS", date: day))
    }
}

@Suite("Launcher wording")
struct LauncherTextTests {
    private let day = Date(timeIntervalSince1970: 1_800_000_000)
    private func text(_ health: LauncherHealth) -> String { LauncherText.stepFour(health, dateText: { _ in "15 Dec 2026" }) }

    @Test func stepFourAsDecided() {
        #expect(text(.waiting) == "Waiting…")
        #expect(text(.working(date: day, crossOver: "26.3", macOS: "27.2.1"))
                == "Working. Checked 15 Dec 2026, with CrossOver 26.3 and macOS 27.2.1.")
        #expect(text(.notChecked(crossOverNow: "26.4", macOSNow: "27.2.1", crossOverChanged: true, macOSChanged: false))
                == "Not checked: CrossOver was updated to 26.4 since. Start the game from the launcher to check it.")
        #expect(text(.notChecked(crossOverNow: "26.3", macOSNow: "27.3", crossOverChanged: false, macOSChanged: true))
                == "Not checked: macOS was updated to 27.3 since. Start the game from the launcher to check it.")
        #expect(text(.broken(problem: .noGameMode, bottle: nil, date: day))
                == "Broken: macOS didn't turn on Game Mode (15 Dec 2026). Start it once from Steam, then try the launcher again. If it still fails, Sleight may need an update.")
        #expect(text(.broken(problem: .bottleMissing, bottle: "Steam CS", date: day))
                == "Broken: the bottle “Steam CS” can't be found (15 Dec 2026).")
    }

    @Test func noticesAsDecided() {
        let before = LauncherText.notStarted(profile: "Counter-Strike 2", problem: .crossOverMissing, bottle: "Steam CS")
        #expect(before.title == "Counter-Strike 2 wasn't started.")
        #expect(before.body == "Its Game Mode launcher can't find CrossOver. You can still start it the usual way, without Game Mode.")
        let after = LauncherText.noGameModeAfterPlay(profile: "Counter-Strike 2")
        #expect(after.title == "Counter-Strike 2 had no Game Mode.")
        #expect(after.body == "macOS didn't turn it on this time. Start it once from Steam, then try the launcher again. If it still fails, Sleight may need an update.")
    }

    @Test func everyProblemHasWords() {
        for problem in LauncherProblem.allCases {
            #expect(!LauncherText.reason(problem, bottle: "B").isEmpty)
            #expect(!LauncherText.launcherReason(problem, bottle: "B").isEmpty)
        }
    }

    @Test func menuAsDecided() {
        #expect(LauncherText.menuTitle(.on, profile: "Counter-Strike 2") == "Game Mode On: Counter-Strike 2")
        #expect(LauncherText.menuSubtitle(.notWorking) == "macOS didn't turn it on. Click for details.")
        #expect(LauncherText.menuSubtitle(.off) == "Started without its launcher.")
        #expect(LauncherText.turnOffTitle(profile: "Counter-Strike 2") == "Turn off Game Mode for Counter-Strike 2?")
        #expect(LauncherText.launcherToTrash(profile: "Counter-Strike 2")
                == "Its launcher, “Counter-Strike 2 (Game Mode)”, will be moved to the Trash.")
    }
}

@Suite("Judging a launcher session")
struct SessionCheckTests {
    private let start = Date(timeIntervalSince1970: 1_000)
    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    /// Path of Exile 2, 2026-12-21: on for 0.1 s before fullscreen, off, then on for good.
    @Test func aShortBlipIsNotWorking() {
        var check = SessionCheck()
        #expect(check.look(gameModeOn: true, frontAndFullscreen: false, now: at(0)) == nil)
        #expect(check.look(gameModeOn: false, frontAndFullscreen: false, now: at(0.1)) == nil)
        #expect(check.look(gameModeOn: true, frontAndFullscreen: true, now: at(21.7)) == nil)
        #expect(check.look(gameModeOn: true, frontAndFullscreen: true, now: at(25)) == nil)
        #expect(check.look(gameModeOn: true, frontAndFullscreen: true, now: at(26.7)) == .working)
    }

    @Test func workingIsReportedOnce() {
        var check = SessionCheck()
        _ = check.look(gameModeOn: true, frontAndFullscreen: true, now: at(0))
        #expect(check.look(gameModeOn: true, frontAndFullscreen: true, now: at(5)) == .working)
        #expect(check.look(gameModeOn: true, frontAndFullscreen: true, now: at(10)) == nil)
    }

    @Test func brokenNeedsTwoOffLooksInARow() {
        var check = SessionCheck()
        #expect(check.look(gameModeOn: false, frontAndFullscreen: true, now: at(0)) == nil)
        #expect(check.look(gameModeOn: false, frontAndFullscreen: false, now: at(5)) == nil)   // left the front
        #expect(check.look(gameModeOn: false, frontAndFullscreen: true, now: at(10)) == nil)
        #expect(check.look(gameModeOn: false, frontAndFullscreen: true, now: at(15)) == .broken)
        #expect(check.noGameMode)
    }

    @Test func offInTheBackgroundIsNeverBroken() {
        var check = SessionCheck()
        for n in 0..<5 {
            #expect(check.look(gameModeOn: false, frontAndFullscreen: false, now: at(Double(n) * 5)) == nil)
        }
        #expect(!check.noGameMode)
    }
}

@Suite("Fullscreen rule")
struct FullscreenTests {
    private let display = CGRect(x: 0, y: 0, width: 1470, height: 956)

    @Test func cs2sWindowIsTheWholeDisplayOnLayer26() {
        let windows = [FullscreenCheck.Window(ownerPID: 42, layer: 26, bounds: display)]
        #expect(FullscreenCheck.isFullscreen(pid: 42, windows: windows, displays: [display]))
        #expect(!FullscreenCheck.isFullscreen(pid: 7, windows: windows, displays: [display]))
    }

    @Test func maximisedWindowIsNot() {
        let maximised = FullscreenCheck.Window(ownerPID: 42, layer: 0, bounds: CGRect(x: 0, y: 34, width: 1470, height: 922))
        #expect(!FullscreenCheck.isFullscreen(pid: 42, windows: [maximised], displays: [display]))
    }

    @Test func secondDisplayCounts() {
        let second = CGRect(x: 1470, y: 0, width: 2560, height: 1440)
        let windows = [FullscreenCheck.Window(ownerPID: 42, layer: 0, bounds: second)]
        #expect(FullscreenCheck.isFullscreen(pid: 42, windows: windows, displays: [display, second]))
    }

    @Test func screenSaverLayerDoesntCount() {
        let windows = [FullscreenCheck.Window(ownerPID: 42, layer: 1000, bounds: display)]
        #expect(!FullscreenCheck.isFullscreen(pid: 42, windows: windows, displays: [display]))
    }
}

@Suite("Phase 4a: finished setup and the menu")
struct Phase4aTests {
    private let day = Date(timeIntervalSince1970: 1_800_000_000)
    private var working: LauncherHealth { .working(date: day, crossOver: "26.3", macOS: "27.2.1") }

    /// 4A-5: one line only when all four steps are green.
    @Test func setupFinishedOnlyWhenAllGreen() {
        #expect(GameModeSetup.isFinished(notificationsAllowed: true, learned: true, launcherMade: true, health: working))
        // Notifications declined: step 1 is grey, so the steps stay.
        #expect(!GameModeSetup.isFinished(notificationsAllowed: false, learned: true, launcherMade: true, health: working))
        #expect(!GameModeSetup.isFinished(notificationsAllowed: true, learned: false, launcherMade: true, health: working))
        #expect(!GameModeSetup.isFinished(notificationsAllowed: true, learned: true, launcherMade: false, health: working))
        #expect(!GameModeSetup.isFinished(notificationsAllowed: true, learned: true, launcherMade: true, health: .waiting))
        #expect(!GameModeSetup.isFinished(notificationsAllowed: true, learned: true, launcherMade: true,
                                          health: .notChecked(crossOverNow: "26.4", macOSNow: "27.2.1",
                                                              crossOverChanged: true, macOSChanged: false)))
        #expect(!GameModeSetup.isFinished(notificationsAllowed: true, learned: true, launcherMade: true,
                                          health: .broken(problem: .noGameMode, bottle: nil, date: day)))
    }

    /// 4A-7: no "Profile:" line repeating a Game Mode line's name.
    @Test func profileLineNotRepeated() {
        #expect(!LauncherText.menuShowsProfileLine(profile: nil, gameModeProfiles: []))
        #expect(LauncherText.menuShowsProfileLine(profile: "Safari", gameModeProfiles: []))
        #expect(!LauncherText.menuShowsProfileLine(profile: "Counter-Strike 2", gameModeProfiles: ["Counter-Strike 2"]))
        // Another game's Game Mode line (alt-tabbed to a different profile's app): still shown.
        #expect(LauncherText.menuShowsProfileLine(profile: "Safari", gameModeProfiles: ["Counter-Strike 2"]))
    }
}
