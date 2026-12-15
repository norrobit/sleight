import AppKit
import Observation

/// Everything Sleight does around Game Mode launchers while it runs (2e):
/// - **learns** a game's launch details from its normal run (N2) and hands them to AppModel;
/// - keeps the **launcher bundles** in step with the profiles (K1), through LauncherMaker;
/// - **checks** each launcher-started session: Game Mode on → working; front, fullscreen and
///   still off at two looks in a row → broken (decisions after spikes 3 and 6);
/// - reads the launchers' **reports** of stopped launches (WW2);
/// - says what the **menu** and its icon show (A2, HH2) and which **notices** to post (N1, SS1).
///
/// It decides, AppModel saves, the App layer shows. Notices go out through `onNotice`.
@MainActor
@Observable
final class LauncherSupervisor {
    /// A game started from its launcher, while it runs.
    struct Session: Equatable {
        var pid: pid_t
        var launcherBundleID: String
        /// Judged broken this session: no Game Mode while front and fullscreen.
        var noGameMode = false
        var recordedWorking = false
        /// Looks in a row that found it front, fullscreen and without Game Mode.
        var offLooks = 0
    }

    /// One line in the menu (A2).
    struct MenuLine: Equatable {
        var exe: String
        var profileName: String
        var state: LauncherText.MenuState
    }

    struct NoticeRequest: Equatable, Sendable {
        var exe: String
        var notice: LauncherText.Notice
    }

    // MARK: State the UI reads

    /// Launchers that exist, by bundle ID.
    private(set) var present: [String: URL] = [:]
    /// Launchers that couldn't be made, by bundle ID.
    private(set) var failedToMake: Set<String> = []
    private(set) var records: [String: LauncherRecord] = [:]
    private(set) var sessions: [pid_t: Session] = [:]
    /// CrossOver's version now, for "not checked" (re-read on each check and sync).
    private(set) var crossOverVersion: String?
    private(set) var gameModeOn = false
    /// Games of a Game Mode profile with a launcher, running without it (Steam's Play button).
    private(set) var startedWithoutLauncher: [pid_t: String] = [:]

    // MARK: Wiring

    /// A game's details were learned and differ from the profile's (exe name, details).
    @ObservationIgnored var onLearned: ((String, LaunchDetails) -> Void)?
    @ObservationIgnored var onNotice: ((NoticeRequest) -> Void)?
    /// The menu bar icon may need to change (filled while Game Mode is on, HH2).
    @ObservationIgnored var onIconChange: (() -> Void)?

    @ObservationIgnored private var profiles: [Profile] = []
    @ObservationIgnored private var canRemove = false
    @ObservationIgnored private let store = LauncherRecordStore()
    @ObservationIgnored private let maker = LauncherMaker()
    @ObservationIgnored private var running: RunningAppsWatcher!
    @ObservationIgnored private var signal: GameModeSignal!
    @ObservationIgnored private var checkTimer: Timer?
    @ObservationIgnored private var reportObserver: NSObjectProtocol?
    @ObservationIgnored private var syncing = false
    @ObservationIgnored private var syncAgain = false
    /// PIDs whose launch details were read (or tried enough), so each run is learned once.
    @ObservationIgnored private var learnedPIDs = Set<pid_t>()
    @ObservationIgnored private var learnTries: [pid_t: Int] = [:]

    /// How often a running launcher game is looked at, and how many "off" looks make it broken.
    private static let checkInterval: TimeInterval = 5
    private static let offLooksToJudge = 2

    init() {
        records = store.load()
        running = RunningAppsWatcher { [weak self] in self?.runningAppsChanged() }
        signal = GameModeSignal { [weak self] in self?.signalChanged() }
    }

    func start() {
        crossOverVersion = Versions.crossOver
        signal.start()
        gameModeOn = signal.isOn
        running.start()
        reportObserver = DistributedNotificationCenter.default().addObserver(
            forName: LauncherReport.notificationName, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.readReports() }
        }
        readReports()
    }

    func stop() {
        running.stop()
        signal.stop()
        checkTimer?.invalidate()
        checkTimer = nil
        if let reportObserver { DistributedNotificationCenter.default().removeObserver(reportObserver) }
        reportObserver = nil
    }

    // MARK: - Profiles → launchers

    /// Called by AppModel whenever the config changes. `canRemove` is false while any profile
    /// can't be read, so its launcher is never taken for unwanted.
    func profilesChanged(_ profiles: [Profile], canRemove: Bool) {
        self.profiles = profiles
        self.canRemove = canRemove
        sync()
        runningAppsChanged()
    }

    /// The launchers the profiles call for: a CrossOver game's profile with Game Mode on and
    /// learned details (on or off: an off profile keeps its launcher, FF1).
    nonisolated static func wanted(from profiles: [Profile]) -> [LauncherMaker.Wanted] {
        profiles.compactMap { profile in
            guard profile.isCrossOverGame, profile.whileRunning.gameMode == true,
                  let exe = profile.match.executableName, let details = profile.launcher else { return nil }
            return .init(bundleID: LauncherIdentity.bundleID(forExe: exe), profileName: profile.displayName, details: details)
        }
    }

    private func sync() {
        guard !syncing else { syncAgain = true; return }
        syncing = true
        let wanted = Self.wanted(from: profiles)
        let maker = self.maker
        let removeOthers = canRemove
        Task.detached(priority: .utility) {
            let outcome = maker.sync(wanted, removeOthers: removeOthers)
            await MainActor.run { [weak self] in self?.syncFinished(outcome) }
        }
    }

    private func syncFinished(_ outcome: LauncherMaker.Outcome) {
        if present != outcome.present { present = outcome.present }
        if failedToMake != outcome.failed { failedToMake = outcome.failed }
        crossOverVersion = Versions.crossOver
        syncing = false
        if syncAgain {
            syncAgain = false
            sync()
        }
    }

    // MARK: - Queries for the UI

    func launcherURL(forExe exe: String) -> URL? { present[LauncherIdentity.bundleID(forExe: exe)] }

    func failedToMake(exe: String) -> Bool { failedToMake.contains(LauncherIdentity.bundleID(forExe: exe)) }

    func health(forExe exe: String) -> LauncherHealth {
        LauncherHealth.from(records[LauncherIdentity.bundleID(forExe: exe)],
                            crossOverNow: crossOverVersion, macOSNow: Versions.macOS)
    }

    /// The menu's Game Mode lines (A2), one per running game of a Game Mode profile.
    var menuLines: [MenuLine] {
        var lines: [MenuLine] = []
        for session in sessions.values.sorted(by: { $0.pid < $1.pid }) {
            guard let profile = profile(forLauncher: session.launcherBundleID),
                  let exe = profile.match.executableName else { continue }
            if session.noGameMode {
                lines.append(MenuLine(exe: exe, profileName: profile.displayName, state: .notWorking))
            } else if gameModeOn {
                lines.append(MenuLine(exe: exe, profileName: profile.displayName, state: .on))
            }
        }
        for exe in Set(startedWithoutLauncher.values).sorted() {
            guard let profile = profiles.first(where: { $0.match.executableName?.caseInsensitiveCompare(exe) == .orderedSame })
            else { continue }
            lines.append(MenuLine(exe: exe, profileName: profile.displayName, state: .off))
        }
        return lines
    }

    /// HH2: filled while a launcher-started game has Game Mode on.
    var iconFilled: Bool { gameModeOn && !sessions.isEmpty }

    // MARK: - Running apps

    private func runningAppsChanged() {
        var newSessions: [pid_t: Session] = [:]
        var withoutLauncher: [pid_t: String] = [:]
        var exitedSessions = sessions

        for app in running.running {
            if let id = app.app.bundleID, LauncherIdentity.isLauncher(bundleID: id) {
                newSessions[app.pid] = sessions[app.pid] ?? Session(pid: app.pid, launcherBundleID: id.lowercased())
                exitedSessions[app.pid] = nil
                if sessions[app.pid] == nil { Log.launcher.notice("Launcher game running: \(id, privacy: .public) (PID \(app.pid))") }
            } else if app.app.bundleID == nil, let exe = app.app.executableName,
                      let profile = gameModeProfile(forExe: exe) {
                learn(pid: app.pid, exe: exe)
                if present[LauncherIdentity.bundleID(forExe: exe)] != nil,
                   let matched = profile.match.executableName {
                    withoutLauncher[app.pid] = matched
                }
            }
        }
        for session in exitedSessions.values { sessionEnded(session) }
        if sessions != newSessions { sessions = newSessions }
        if startedWithoutLauncher != withoutLauncher { startedWithoutLauncher = withoutLauncher }
        running.watchExit(of: Set(newSessions.keys))
        learnedPIDs.formIntersection(Set(running.running.map(\.pid)))
        updateCheckTimer()
        onIconChange?()
    }

    private func gameModeProfile(forExe exe: String) -> Profile? {
        profiles.first {
            $0.whileRunning.gameMode == true
                && $0.match.executableName?.caseInsensitiveCompare(exe) == .orderedSame
        }
    }

    private func profile(forLauncher bundleID: String) -> Profile? {
        profiles.first { profile in
            guard let exe = profile.match.executableName else { return false }
            return LauncherIdentity.bundleID(forExe: exe).caseInsensitiveCompare(bundleID) == .orderedSame
        }
    }

    // MARK: - Learning (N2)

    /// Reads a normally started game's arguments and working folder. The process may not be
    /// fully set up the moment it appears, so a failed read is tried again a few times.
    private func learn(pid: pid_t, exe: String) {
        guard !learnedPIDs.contains(pid) else { return }
        guard let arguments = ProcessReader.arguments(of: pid),
              let folder = ProcessReader.workingFolder(of: pid),
              let details = LaunchLearner.details(
                arguments: arguments, workingFolder: folder,
                readFile: { try? String(contentsOfFile: $0, encoding: .utf8) },
                listFolder: { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] })
        else {
            let tries = (learnTries[pid] ?? 0) + 1
            learnTries[pid] = tries
            if tries >= 3 {
                learnedPIDs.insert(pid)
                Log.launcher.error("Couldn't read the launch details of \(exe, privacy: .public) (PID \(pid))")
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                    MainActor.assumeIsolated { self?.learn(pid: pid, exe: exe) }
                }
            }
            return
        }
        learnedPIDs.insert(pid)
        learnTries[pid] = nil
        Log.launcher.notice("Learned \(exe, privacy: .public): bottle \(details.bottle, privacy: .public), \(details.arguments.count) argument(s), Steam app \(details.steamAppID ?? "none", privacy: .public)")
        if gameModeProfile(forExe: exe)?.launcher != details {
            onLearned?(exe, details)
        }
    }

    // MARK: - The check

    private func signalChanged() {
        gameModeOn = signal.isOn
        check()
        onIconChange?()
    }

    private func updateCheckTimer() {
        if sessions.isEmpty {
            checkTimer?.invalidate()
            checkTimer = nil
        } else if checkTimer == nil {
            checkTimer = Timer.scheduledTimer(withTimeInterval: Self.checkInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            }
            check()
        }
    }

    /// One look at every running launcher game.
    private func check() {
        guard !sessions.isEmpty else { return }
        signal.read()
        gameModeOn = signal.isOn
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        for (pid, var session) in sessions {
            if gameModeOn {
                session.offLooks = 0
                if !session.recordedWorking {
                    session.recordedWorking = true
                    record(session.launcherBundleID, .working, problem: nil, bottle: nil)
                }
            } else if !session.noGameMode, pid == front, FullscreenCheck.isFullscreen(pid: pid) {
                session.offLooks += 1
                Log.launcher.notice("Launcher game front and fullscreen without Game Mode (look \(session.offLooks))")
                if session.offLooks >= Self.offLooksToJudge {
                    session.noGameMode = true
                    record(session.launcherBundleID, .broken, problem: .noGameMode, bottle: nil)
                }
            } else {
                session.offLooks = 0
            }
            if sessions[pid] != session { sessions[pid] = session }
        }
    }

    /// SS1: a session without Game Mode gets its notice when the game quits, where it can be seen.
    private func sessionEnded(_ session: Session) {
        Log.launcher.notice("Launcher game quit: \(session.launcherBundleID, privacy: .public)")
        guard session.noGameMode, let profile = profile(forLauncher: session.launcherBundleID),
              let exe = profile.match.executableName else { return }
        onNotice?(NoticeRequest(exe: exe, notice: LauncherText.noGameModeAfterPlay(profile: profile.displayName)))
    }

    private func record(_ bundleID: String, _ result: LauncherRecord.Result, problem: LauncherProblem?, bottle: String?,
                        date: Date = Date()) {
        crossOverVersion = Versions.crossOver
        records[bundleID] = LauncherRecord(result: result, problem: problem, bottle: bottle, date: date,
                                           crossOverVersion: crossOverVersion, macOSVersion: Versions.macOS)
        store.save(records)
        Log.launcher.notice("Launcher \(bundleID, privacy: .public): \(result.rawValue, privacy: .public) \(problem?.rawValue ?? "", privacy: .public)")
    }

    // MARK: - Reports from launchers (WW2)

    /// Reads and removes every report the launchers left. A report from the last 10 minutes
    /// gets its notice (R2: every launch while broken); an older one (Sleight wasn't running
    /// and the launcher couldn't start it) is only recorded.
    private func readReports() {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: LauncherReport.folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" {
            defer { try? fm.removeItem(at: file) }
            guard let data = try? Data(contentsOf: file),
                  let report = try? LauncherReport.decoder.decode(LauncherReport.self, from: data) else { continue }
            let id = report.launcherBundleID.lowercased()
            record(id, .broken, problem: report.problem, bottle: report.bottle, date: report.time)
            guard Date().timeIntervalSince(report.time) < 600,
                  let profile = profile(forLauncher: id), let exe = profile.match.executableName else { continue }
            onNotice?(NoticeRequest(exe: exe, notice: LauncherText.notStarted(
                profile: profile.displayName, problem: report.problem, bottle: report.bottle)))
        }
    }
}
