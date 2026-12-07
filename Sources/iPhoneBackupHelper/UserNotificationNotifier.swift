import BackupCore
import Foundation
import UserNotifications

/// Local notifications (UNUserNotificationCenter), only for problems that need the user to act:
/// the Mac's disk is full, or Full Disk Access is missing. No notification for started / finished /
/// passcode (those are the icon states and the one-line popover under the icon).
/// Does nothing when the binary is not run from an app bundle (e.g. `swift run`).
final class UserNotificationNotifier: BackupNotifying {
    private let center: UNUserNotificationCenter?

    init() {
        if Bundle.main.bundleURL.pathExtension == "app" {
            let center = UNUserNotificationCenter.current()
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
            self.center = center
        } else {
            self.center = nil
        }
    }

    func backupNeedsAction(deviceName: String, reason: String) {
        post(id: "action-\(deviceName)", title: "Backup needs your attention", body: "\(deviceName): \(reason)")
    }

    func fullDiskAccessMissing() {
        post(
            id: "full-disk-access", title: "Full Disk Access needed",
            body: "iPhone Backup Helper can't read or write backups. Turn on Full Disk Access in Privacy & Security, then reopen the app.")
    }

    private func post(id: String, title: String, body: String) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { _ in }
    }
}

/// The one-off "your menu-bar icon is hidden" notification (login-item starts, where no window opens).
/// Clicking it opens Settings. Separate from the backup notifier; the permission is requested there.
final class HiddenIconNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let identifier = "hidden-menu-bar-icon"
    private let center: UNUserNotificationCenter?
    private let openSettings: @MainActor () -> Void

    init(openSettings: @escaping @MainActor () -> Void) {
        self.openSettings = openSettings
        center = Bundle.main.bundleURL.pathExtension == "app" ? UNUserNotificationCenter.current() : nil
        super.init()
        center?.delegate = self
    }

    /// Posts the notification if the user allowed notifications. `completion(posted)` runs on any thread.
    func post(completion: @escaping @Sendable (Bool) -> Void) {
        guard let center else { return completion(false) }
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional:
                let content = UNMutableNotificationContent()
                content.title = "Menu-bar icon hidden"
                content.body = HiddenIconNotice.notificationBody
                let request = UNNotificationRequest(identifier: Self.identifier, content: content, trigger: nil)
                center.add(request) { error in completion(error == nil) }
            default:
                completion(false)
            }
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.notification.request.identifier == Self.identifier {
            let open = openSettings
            DispatchQueue.main.async { MainActor.assumeIsolated { open() } }
        }
        completionHandler()
    }
}
