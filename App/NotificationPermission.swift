import Foundation
import Observation
import UserNotifications

/// Whether Sleight may post notifications: step 1 of a game's Game Mode setup (2d).
///
/// Asked only from that step, never at launch (decided 2026-12-15): a game profile is when a
/// notification becomes useful (a broken launcher, from 2e). If the user says no, macOS won't ask
/// again; problems then show in Sleight's menu only, and Sleight never asks again either.
@MainActor
@Observable
final class NotificationPermission {
    enum Status: Equatable {
        case unknown      // not read yet
        case notAsked
        case allowed
        case denied
    }

    private(set) var status: Status
    /// Set when a status was given at init (screenshots, tests): it then stays as given.
    @ObservationIgnored private let isFixed: Bool

    /// `status` is for screenshots and tests; the app starts at `.unknown` and reads the real one.
    init(status: Status? = nil) {
        self.status = status ?? .unknown
        isFixed = status != nil
    }

    /// Reads the current answer. Cheap; called when the Profiles window shows a game's steps and
    /// whenever Sleight becomes active (the user may have changed it in System Settings).
    func refresh() {
        guard !isFixed else { return }
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            status = Self.status(from: settings.authorizationStatus)
        }
    }

    /// Shows macOS's own "Allow notifications?" prompt (only the first time; after that macOS
    /// answers with the stored choice at once).
    func request() {
        guard !isFixed else { return }
        Task {
            do {
                _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            } catch {
                Log.app.error("Notification permission request failed: \(error.localizedDescription, privacy: .public)")
            }
            refresh()
        }
    }

    private static func status(from authorization: UNAuthorizationStatus) -> Status {
        switch authorization {
        case .notDetermined: .notAsked
        case .denied: .denied
        // .provisional delivers quietly to Notification Center; still counts as allowed.
        case .authorized, .provisional: .allowed
        @unknown default: .denied
        }
    }
}
