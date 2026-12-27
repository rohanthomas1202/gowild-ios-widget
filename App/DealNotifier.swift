import UserNotifications

/// Local notifications about cheap deals, sent by the phone itself after a scan.
enum DealNotifier {
    /// Asks for permission the first time. Returns whether notifications can be shown.
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func announce(_ snapshot: DealSnapshot, settings: SharedSettings) async {
        guard settings.notifies else { return }
        let deals = DealAlert.deals(in: snapshot, now: Date())
        let alreadyNotified = settings.notifiedDeals
        let fresh = deals.filter { !alreadyNotified.contains($0.id) }
        settings.notifiedDeals = Set(deals.map(\.id))
        guard let best = DealRanking.ranked(fresh).first else { return }

        let content = UNMutableNotificationContent()
        content.title = "\(DisplayText.price(best.gowildFare)) to \(Airports.city(best.dest))"
        content.body = best.spokenSummary + (fresh.count > 1 ? ". \(fresh.count - 1) more under your limits." : ".")
        content.sound = .default
        try? await UNUserNotificationCenter.current()
            .add(UNNotificationRequest(identifier: "deals", content: content, trigger: nil))
    }
}

/// Shows the notification when the app is open too. A phone scan mostly finishes with the app
/// on screen, and by then the phone is often lying on the table.
final class ForegroundNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ForegroundNotifications()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .sound] }
}
