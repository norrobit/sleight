import Foundation
import UserNotifications

/// Posts the launcher notices (decisions N1, SS1, R2) and opens the game's profile when one is
/// clicked (Grimm, 2026-12-15).
///
/// Only posts if notifications are allowed (step 1 of a game's setup). If they aren't, nothing
/// is asked here: the problem still shows in the menu and in the profile's step 4 (2d decision).
@MainActor
final class LauncherNotices: NSObject, UNUserNotificationCenterDelegate {
    private let openProfile: (_ exe: String) -> Void
    private nonisolated static let exeKey = "exe"

    init(openProfile: @escaping (_ exe: String) -> Void) {
        self.openProfile = openProfile
        super.init()
        // Set at launch, so a click that starts Sleight still reaches it.
        UNUserNotificationCenter.current().delegate = self
    }

    func post(_ request: LauncherSupervisor.NoticeRequest) {
        let content = UNMutableNotificationContent()
        content.title = request.notice.title
        content.body = request.notice.body
        content.userInfo = [Self.exeKey: request.exe]
        let note = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            guard [.authorized, .provisional].contains(settings.authorizationStatus) else {
                Log.launcher.notice("Notice not posted (notifications not allowed): \(request.notice.title, privacy: .public)")
                return
            }
            do {
                try await UNUserNotificationCenter.current().add(note)
                Log.launcher.notice("Notice posted: \(request.notice.title, privacy: .public)")
            } catch {
                Log.launcher.error("Notice failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// Shown as a banner even while Sleight is the active app (e.g. its Profiles window is open).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    /// A click opens the game's profile in the Profiles window.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let exe = response.notification.request.content.userInfo[Self.exeKey] as? String
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if let exe { self.openProfile(exe) }
            }
        }
        completionHandler()
    }
}
