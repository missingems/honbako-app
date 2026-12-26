import Foundation
import UserNotifications

enum HonbakoAutomationPush {
    struct Registration: Encodable {
        let token: String
        let environment: String
    }

    static var environment: String {
        #if DEBUG
        "development"
        #else
        "production"
        #endif
    }

    static func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func isAuthorized() async -> Bool {
        [.authorized, .provisional, .ephemeral].contains(await UNUserNotificationCenter.current().notificationSettings().authorizationStatus)
    }

    static func isRequest(_ userInfo: [AnyHashable: Any]) -> Bool { userInfo["honbako"] != nil }

    static func hex(_ token: Data) -> String { token.map { String(format: "%02x", $0) }.joined() }

    private static let reminderID = "honbako-ai-waiting"

    static func reflect(waiting: Int) async {
        let center = UNUserNotificationCenter.current()
        try? await center.setBadgeCount(waiting)
        guard waiting == 0 else { return }
        let delivered = await center.deliveredNotifications()
        let ids = delivered.filter { isRequest($0.request.content.userInfo) }.map(\.request.identifier)
        if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }

    static func remind(waiting: Int) async {
        guard waiting > 0, await isAuthorized() else { return }
        let center = UNUserNotificationCenter.current()
        guard !(await center.deliveredNotifications()).contains(where: { isRequest($0.request.content.userInfo) }) else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Honbako.Push.ApprovalTitle")
        content.body = String(localized: "Honbako.Push.StillWaiting")
        content.threadIdentifier = "honbako-ai"
        content.interruptionLevel = .passive
        content.badge = NSNumber(value: waiting)
        content.userInfo = ["honbako": ["kind": "reminder"]]
        try? await center.add(UNNotificationRequest(identifier: reminderID, content: content, trigger: nil))
    }
}
