import Foundation
import UserNotifications

/// One quiet line on Sunday evening: no sound, no badge. Not when the week was looked at already.
@MainActor
enum WeekNotifier {
    static let prefix = "week-"
    static let onKey = "week.remind", minutesKey = "week.remindAt"
    static let usualMinutes = 19 * 60
    private static let seenKey = "week.seen"

    static var isOn: Bool { UserDefaults.standard.object(forKey: onKey) as? Bool ?? true }
    static var minutes: Int { UserDefaults.standard.object(forKey: minutesKey) as? Int ?? usualMinutes }

    /// The last week looked at, "2026-12-21".
    static var seen: String? { UserDefaults.standard.string(forKey: seenKey) }

    static func markSeen(_ monday: Date) {
        let key = WeekClock.key(monday)
        guard seen != key, !ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return }
        UserDefaults.standard.set(key, forKey: seenKey)
        reschedule()
    }

    static func reschedule() {
        guard !ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return }
        guard isOn, DeviceSettings.remindersHere, let at = WeekLogic.reminder(minutes: minutes, seen: seen, now: .now) else {
            return PendingReminders.clear(prefixes: [prefix])
        }
        let c = UNMutableNotificationContent()
        c.title = "Sunday check-in"
        c.body = "Your week is ready to look at."
        c.threadIdentifier = "week"
        c.userInfo = ["open": Module.week.rawValue]
        let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
        PendingReminders.replace(prefix: prefix, with: [UNNotificationRequest(
            identifier: prefix + "checkin", content: c, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))])
    }
}
