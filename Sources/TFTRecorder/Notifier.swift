import Foundation
import UserNotifications

enum Notifier {
    static func requestAuthorizationIfNeeded() {
        // Without a bundle identifier UNUserNotificationCenter.current() crashes.
        // Skip silently when running from a raw SwiftPM binary.
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error {
                AppLogger.error("notification authorization failed: \(error.localizedDescription)")
            }
        }
    }

    static func postFailure(title: String, body: String) {
        post(title: title, body: body, sound: .default)
    }

    static func postSuccess(title: String, body: String) {
        post(title: title, body: body, sound: nil)
    }

    private static func post(title: String, body: String, sound: UNNotificationSound?) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let sound { content.sound = sound }
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                AppLogger.error("notification post failed: \(error.localizedDescription)")
            }
        }
    }
}
