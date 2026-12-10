import Foundation
import SwiftData
import UserNotifications

/// Keeps one repeating local reminder per medicine dose time (and weekday when limited).
enum MedNotifier {
    private static let prefix = "med-"

    static func reschedule(context: ModelContext) {
        guard !ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return }
        let meds = (try? context.fetch(FetchDescriptor<Medication>())) ?? []
        let requests = meds.filter(\.isActive).flatMap(requests(for:))
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            center.getPendingNotificationRequests { pending in
                let old = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
                center.removePendingNotificationRequests(withIdentifiers: old)
                // iOS keeps at most 64 pending requests: meds 40, cabinet 12, habits 8, rest timer 1.
                for r in requests.prefix(40) { center.add(r) }
            }
        }
    }

    private static func requests(for med: Medication) -> [UNNotificationRequest] {
        let content = UNMutableNotificationContent()
        content.title = med.name
        content.body = [med.dose, med.instructions].filter { !$0.isEmpty }.joined(separator: " · ")
        if content.body.isEmpty { content.body = "Time for your dose." }
        content.sound = .default
        content.threadIdentifier = "meds"

        let days: [Int?] = med.weekdays.isEmpty ? [nil] : med.weekdays.map { Optional($0) }
        return med.times.flatMap { minutes in
            days.map { weekday in
                var c = DateComponents()
                c.hour = minutes / 60
                c.minute = minutes % 60
                c.weekday = weekday
                let id = "\(prefix)\(med.id.uuidString)-\(minutes)-\(weekday ?? 0)"
                return UNNotificationRequest(identifier: id, content: content,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: c, repeats: true))
            }
        }
    }
}
