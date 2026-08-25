import AlertsCore
import Foundation
import UserNotifications

/// Sends macOS user notifications for alert fire/resolve events.
final class Notifier: Sendable {
    func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func send(_ event: AlertEvent, clusterName: String) {
        let content = UNMutableNotificationContent()
        switch event.kind {
        case .fired:
            content.title = "🔥 [\(clusterName)] \(event.ruleName)"
            content.sound = .default
        case .resolved:
            content.title = "✅ [\(clusterName)] \(event.ruleName) resolved"
        }

        content.subtitle = AlertPresentation.subject(labels: event.labels, value: event.value)
        content.body = AlertPresentation.detail(labels: event.labels, value: event.value)

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }
}
