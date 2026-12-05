import Foundation
import UserNotifications

// Where a tapped notification should take you. Only the monthly "rate your
// areas" nudge asks for anything (the Compass); the rest just open the app.
// A tap can arrive before the UI exists (a cold launch), so it waits here
// until the router is handed over.
final class NotificationTaps: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationTaps()

    @MainActor weak var router: AppRouter? { didSet { flush() } }
    @MainActor private var pendingTab: String?

    @MainActor static func install() {
        UNUserNotificationCenter.current().delegate = shared
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let tab = (response.notification.request.content.userInfo["tab"] as? String) ?? "today"
        await MainActor.run {
            pendingTab = tab
            flush()
        }
    }

    @MainActor private func flush() {
        guard let router, let tab = pendingTab else { return }
        pendingTab = nil
        router.architect = nil
        router.showCoach = false
        router.showSettings = false
        switch tab {
        case "compass": router.tab = .compass
        case "momentum": router.tab = .momentum
        default: router.tab = .today
        }
    }
}
