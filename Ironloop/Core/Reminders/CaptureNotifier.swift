import Foundation
import SwiftData
import UserNotifications

/// Reminders for Capture items that have a time ("call the bank tomorrow at 11").
enum CaptureNotifier {
    static let prefix = "cap-"

    @MainActor
    static func reschedule(context: ModelContext) {
        guard !ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return }
        // Reminders come from one device; the others stay quiet.
        guard DeviceSettings.remindersHere else { return Reminders.clearScheduled() }
        let now = Date()
        let open = ((try? context.fetch(FetchDescriptor<CaptureItem>())) ?? [])
            .filter { !$0.done && ($0.remindAt ?? .distantPast) > now }
        let texts = Dictionary(open.map { ($0.id, CaptureSorting.outside($0.text)) }, uniquingKeysWith: { a, _ in a })
        let inputs = open.compactMap { item in
            item.remindAt.map { ReminderPlan.CaptureInput(id: item.id, remindAt: $0) }
        }
        PendingReminders.replace(prefix: prefix) { available in
            let plan = ReminderPlan.capture(inputs, now: .now, budget: available)
            return plan.compactMap { item in
                let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: item.fireAt)
                let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
                switch item.kind {
                case .capture:
                    guard let id = item.subject, let text = texts[id] else { return nil }
                    let c = UNMutableNotificationContent()
                    c.title = "Reminder"
                    c.body = text
                    c.sound = .default
                    c.threadIdentifier = "capture"
                    c.categoryIdentifier = Reminders.captureCategory
                    c.userInfo = ["capture": id.uuidString]
                    return UNNotificationRequest(identifier: item.id, content: c, trigger: trigger)
                case .keepGoing:
                    let c = UNMutableNotificationContent()
                    c.title = "Capture reminders"
                    c.body = "Open Ironloop so your reminders keep coming."
                    c.threadIdentifier = "capture"
                    return UNNotificationRequest(identifier: item.id, content: c, trigger: trigger)
                case .dose, .nag, .habit:
                    return nil
                }
            }
        }
    }
}
