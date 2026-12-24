import Foundation
import SwiftData
import UserNotifications

/// Expiry reminders: 30 days before and on the day, at 10:00.
enum CabinetNotifier {
    private static let prefix = "cab-"

    @MainActor
    static func reschedule(context: ModelContext, rebalanceCapture: Bool = true) {
        guard !ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return }
        // Reminders come from one device; the others stay quiet.
        guard DeviceSettings.remindersHere else { return Reminders.clearScheduled() }
        let items = (try? context.fetch(FetchDescriptor<CabinetItem>())) ?? []
        let now = Date()
        var requests: [UNNotificationRequest] = []
        for item in items {
            guard let expiry = item.expiry else { continue }
            for (offset, label) in [(-30, "expires in a month"), (0, "expires today")] {
                guard let day = Calendar.current.date(byAdding: .day, value: offset, to: expiry) else { continue }
                var c = Calendar.current.dateComponents([.year, .month, .day], from: day)
                c.hour = 10
                guard let fire = Calendar.current.date(from: c), fire > now else { continue }
                let content = UNMutableNotificationContent()
                content.title = item.name
                content.body = "\(label.prefix(1).uppercased())\(label.dropFirst()) · \(item.kind.module.title)"
                content.sound = .default
                content.threadIdentifier = "cabinet"
                content.userInfo = ["open": item.kind.module.rawValue]
                requests.append(UNNotificationRequest(
                    identifier: "\(prefix)\(item.id.uuidString)\(offset)",
                    content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: c, repeats: false)))
            }
        }
        requests.sort { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? .distantFuture
            < ($1.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? .distantFuture }
        // iOS's 64-slot budget: meds 32, habits 12, expiry 10 (soonest first), rest timer 1, capture takes the remaining free slots.
        PendingReminders.replace(prefix: prefix, with: Array(requests.prefix(10)))
        if rebalanceCapture { CaptureNotifier.reschedule(context: context) }
    }
}
