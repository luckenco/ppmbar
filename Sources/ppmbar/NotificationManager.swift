import Foundation
import UserNotifications

@MainActor
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    init?(bundle: Bundle = .main) {
        guard bundle.bundleIdentifier != nil else { return nil }
        super.init()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func sendOpenWindowAlert(sensorID: String, co2: Int, sensorName: String, threshold: Int) {
        let content = UNMutableNotificationContent()
        content.title = "Open a window"
        content.body = "\(sensorName) CO2 reached \(co2) ppm (threshold: \(threshold) ppm)."
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "co2-high-\(sensorID)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
