import Foundation
import SwiftData
import UserNotifications

/// Reminders for Capture items that have a time ("call the bank tomorrow at 11").
enum CaptureNotifier {
    static let prefix = "cap-"
    /// Share of iOS's 64 pending notifications; the soonest ones win.
    static let budget = 8

    @MainActor
    static func reschedule(context: ModelContext) {
        guard !ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return }
        // Reminders come from one device; the others stay quiet.
        guard DeviceSettings.remindersHere else { return Reminders.clearScheduled() }
        let now = Date()
        let items = ((try? context.fetch(FetchDescriptor<CaptureItem>())) ?? [])
            .filter { !$0.done && ($0.remindAt ?? .distantPast) > now }
            .sorted { ($0.remindAt ?? now) < ($1.remindAt ?? now) }
            .prefix(budget)
        let requests: [UNNotificationRequest] = items.compactMap { item in
            guard let at = item.remindAt else { return nil }
            let c = UNMutableNotificationContent()
            c.title = "Reminder"
            c.body = item.text
            c.sound = .default
            c.threadIdentifier = "capture"
            c.categoryIdentifier = Reminders.captureCategory
            c.userInfo = ["capture": item.id.uuidString]
            let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
            return UNNotificationRequest(identifier: prefix + item.id.uuidString, content: c,
                                         trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
        }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            center.getPendingNotificationRequests { pending in
                center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(prefix) })
                for r in requests { center.add(r) }
            }
        }
    }
}
