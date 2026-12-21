import AppKit
import Combine
import Observation
import Sparkle

/// Automatic updates, through Sparkle (docs/decisions.md, "Automatic updates").
///
/// Sparkle checks the feed, verifies, downloads and swaps the app, and shows its own update window.
/// This class adds what Sleight does differently:
/// - a version found by the daily check opens nothing: it's remembered, and the menu shows a line
///   and the icon a dot (U4), until it's installed or skipped, also after a restart;
/// - Check Now answers in Settings, under the version number, and only opens a window when there's
///   an update to show.
///
/// Fails soft (hard rule 7): without an update key, or if Sparkle can't start, Settings says so and
/// everything else works.
@MainActor
@Observable
final class Updates: NSObject {
    /// For Settings' grey line.
    private(set) var status: UpdateStatus = .unavailable
    /// The version to offer in the menu, if any.
    private(set) var availableVersion: String?
    private(set) var isAvailable = false

    /// The menu bar icon may need its dot added or removed.
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private var updater: SPUUpdater?
    /// Waiting for Sparkle to take requests again (whenReady).
    @ObservationIgnored private var readiness: AnyCancellable?
    @ObservationIgnored private let bundle: Bundle
    @ObservationIgnored private let defaults: UserDefaults
    /// True from Check Now until its answer.
    @ObservationIgnored private var checkingNow = false
    /// Set when Check Now's answer is a version to show, once Sparkle has finished that check.
    @ObservationIgnored private var showWhenDone = false
    /// Whether the list of versions just loaded still has the one the user skipped.
    @ObservationIgnored private var skippedIsListed = false

    /// Kept in the app's preferences, next to Sparkle's own; config.json is for the user's settings.
    private enum Key {
        static let launches = "UpdateLaunchCount"
        static let asked = "UpdateQuestionAsked"
        static let lastCheck = "UpdateLastCheck"          // the last one that got an answer
        static let foundVersion = "UpdateFoundVersion"    // as people read it: 0.2.0
        static let foundBuild = "UpdateFoundBuild"        // as Sparkle compares it: 2
        static let skippedVersion = "UpdateSkippedVersion"
        static let skippedBuild = "UpdateSkippedBuild"
    }

    init(bundle: Bundle = .main, defaults: UserDefaults = .standard) {
        self.bundle = bundle
        self.defaults = defaults
    }

    var currentVersion: String {
        bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }
    private var currentBuild: String {
        bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    func start() {
        defaults.set(launches + 1, forKey: Key.launches)
        forgetInstalledVersions()

        guard let key = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String, !key.isEmpty else {
            Log.app.notice("No update key in this build; updates are unavailable")
            return
        }
        let driver = SPUStandardUserDriver(hostBundle: bundle, delegate: self)
        let updater = SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: driver, delegate: self)
        do {
            try updater.start()
        } catch {
            Log.app.error("Updates couldn't start: \(error.localizedDescription, privacy: .public)")
            return
        }
        // macOS adds the user's languages to every web request. A check should send the version
        // number and nothing about the user, as the question window says; Sleight is English anyway.
        updater.httpHeaders = ["Accept-Language": "en"]
        self.updater = updater
        isAvailable = true
        checksAutomatically = updater.automaticallyChecksForUpdates
        refresh()
    }

    // MARK: - Settings

    /// "Check for updates automatically". Sparkle keeps the value; this copy is what the UI watches.
    private(set) var checksAutomatically = false

    func setChecksAutomatically(_ on: Bool) {
        updater?.automaticallyChecksForUpdates = on
        checksAutomatically = on
        defaults.set(true, forKey: Key.asked)   // the user has decided; no need to ask later
    }

    /// Settings' Check Now. A quiet check, so "up to date" and errors can show in Settings instead
    /// of in Sparkle's alerts.
    func checkNow() {
        guard isAvailable, status != .checking else { return }
        status = .checking
        whenReady { [weak self] updater in
            guard let self else { return }
            // Already found, or an update is on screen: go straight to Sparkle's window.
            guard availableVersion == nil, !updater.sessionInProgress else {
                refresh()
                return showUpdate()
            }
            checkingNow = true
            updater.checkForUpdateInformation()
        }
    }

    /// Opens Sparkle's update window: the menu line, or Check Now when there's an update.
    func showUpdate() {
        // Wait one run-loop turn, so the status menu has closed before Sleight asks to come to the
        // front (see WindowPresenter).
        DispatchQueue.main.async { [weak self] in
            self?.whenReady { updater in
                NSApp.activate()
                updater.checkForUpdates()
            }
        }
    }

    /// Runs `action` as soon as Sparkle takes requests, usually at once. Sparkle silently ignores
    /// them during its daily check, and for a moment after any check while it plans the next one.
    private func whenReady(_ action: @escaping @MainActor (SPUUpdater) -> Void) {
        guard let updater else { return }
        if updater.canCheckForUpdates { return action(updater) }
        readiness = updater.publisher(for: \.canCheckForUpdates)
            .first { $0 }
            .receive(on: DispatchQueue.main)   // after Sparkle has finished its own step
            .sink { _ in MainActor.assumeIsolated { action(updater) } }
    }

    // MARK: - The question (U3)

    private var launches: Int { defaults.integer(forKey: Key.launches) }

    func shouldAsk(permissionGranted: Bool, gameRunning: Bool) -> Bool {
        isAvailable && UpdateQuestion.shouldAsk(launches: launches, asked: defaults.bool(forKey: Key.asked),
                                                permissionGranted: permissionGranted, gameRunning: gameRunning)
    }

    /// Marked when the window opens, so closing it counts as "Don't Check" and it never returns.
    func questionShown() {
        defaults.set(true, forKey: Key.asked)
    }

    // MARK: - What was found

    private func remember(_ item: SUAppcastItem) {
        defaults.set(item.displayVersionString, forKey: Key.foundVersion)
        defaults.set(item.versionString, forKey: Key.foundBuild)
        forgetSkipped()
    }

    private func forgetFound() {
        defaults.removeObject(forKey: Key.foundVersion)
        defaults.removeObject(forKey: Key.foundBuild)
    }

    private func forgetSkipped() {
        defaults.removeObject(forKey: Key.skippedVersion)
        defaults.removeObject(forKey: Key.skippedBuild)
    }

    /// After an update, the version found earlier is the one now running. A skipped one can be too
    /// old to mention as well, when a newer dmg was installed by hand.
    private func forgetInstalledVersions() {
        if let found = defaults.string(forKey: Key.foundBuild), !isNewer(found) { forgetFound() }
        if let skipped = defaults.string(forKey: Key.skippedBuild), !isNewer(skipped) { forgetSkipped() }
    }

    private func isNewer(_ build: String) -> Bool {
        SUStandardVersionComparator.default.compareVersion(currentBuild, toVersion: build) == .orderedAscending
    }

    /// Works out the status from what's saved. A failed check isn't saved: it shows until the next one.
    private func refresh() {
        availableVersion = defaults.string(forKey: Key.foundVersion)
        let checked = defaults.object(forKey: Key.lastCheck) as? Date
        if let availableVersion {
            status = .available(version: availableVersion)
        } else if let checked, let skipped = defaults.string(forKey: Key.skippedVersion) {
            status = .skipped(version: skipped, checked: checked)
        } else if let checked {
            status = .upToDate(checked: checked)
        } else {
            status = .notChecked
        }
        onChange?()
    }
}

// MARK: - Sparkle's answers

extension Updates: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
        let skipped = defaults.string(forKey: Key.skippedBuild)
        skippedIsListed = appcast.items.contains { $0.versionString == skipped }
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        Log.app.notice("Update found: \(item.displayVersionString, privacy: .public)")
        defaults.set(Date(), forKey: Key.lastCheck)
        remember(item)
        showWhenDone = checkingNow
        refresh()
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        defaults.set(Date(), forKey: Key.lastCheck)
        forgetFound()   // a version found earlier may have been skipped or withdrawn
        // A quiet check passes over a skipped version without saying so. Check Now should still
        // offer it, and Sparkle's window does.
        showWhenDone = checkingNow && skippedIsListed
        refresh()
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        guard updateCheck == .updateInformation, checkingNow else { return }   // the daily check fails silently
        checkingNow = false
        if let error = error as NSError?, !Self.meansNoUpdate(error) {
            Log.app.error("Update check failed: \(error, privacy: .public)")
            status = .failed(noConnection: Self.isConnectionProblem(error))
        } else if showWhenDone {
            showUpdate()
        }
        showWhenDone = false
    }

    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice, forUpdate item: SUAppcastItem,
                 state: SPUUserUpdateState) {
        guard choice == .skip else { return }   // Later keeps the line and the dot
        forgetFound()
        defaults.set(item.displayVersionString, forKey: Key.skippedVersion)
        defaults.set(item.versionString, forKey: Key.skippedBuild)
        refresh()
    }

    private static func meansNoUpdate(_ error: NSError) -> Bool {
        error.domain == SUSparkleErrorDomain && error.code == Int(SUError.noUpdateError.rawValue)
    }

    /// Sparkle wraps the network's own error inside its errors, sometimes several deep.
    private static func isConnectionProblem(_ error: NSError) -> Bool {
        if error.domain == NSURLErrorDomain { return true }
        guard let inner = error.userInfo[NSUnderlyingErrorKey] as? NSError else { return false }
        return isConnectionProblem(inner)
    }
}

// @preconcurrency: Sparkle calls these on the main thread but, unlike its other protocols, doesn't say so.
extension Updates: @preconcurrency SPUStandardUserDriverDelegate {
    /// The menu line and the dot are the reminder, so Sparkle mustn't open its window by itself (U4).
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    /// Nothing to do: didFindValidUpdate has already added the line and the dot. It's here because
    /// Sparkle logs an error when an app that shows updates itself leaves it out.
    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {}
}
