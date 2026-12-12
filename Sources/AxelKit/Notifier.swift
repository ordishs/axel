import Foundation
import UserNotifications

public protocol Notifying: Sendable {
    func requestPermission() async
    func post(title: String, body: String, resultID: String) async
}

final class NotificationClicks: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    let onOpen: @Sendable (String) -> Void

    init(onOpen: @escaping @Sendable (String) -> Void) {
        self.onOpen = onOpen
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        if let id = response.notification.request.content.userInfo["resultID"] as? String {
            onOpen(id)
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}

public struct UserNotifier: Notifying {
    private let clicks: NotificationClicks

    public init(onOpen: @escaping @Sendable (String) -> Void) {
        clicks = NotificationClicks(onOpen: onOpen)
        UNUserNotificationCenter.current().delegate = clicks
    }

    public func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    public func post(title: String, body: String, resultID: String) async {
        let content = UNMutableNotificationContent()

        content.title = title
        content.body = body
        content.userInfo = ["resultID": resultID]

        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: resultID, content: content, trigger: nil))
    }
}
