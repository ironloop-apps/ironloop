import Foundation
import SwiftData
import UserNotifications

/// Keeps one-off reminders for the coming doses (see `ReminderPlan`), each with
/// Taken / Remind me in 10 min / Skip buttons. Doses already logged get no reminder.
enum MedNotifier {
    private static let prefix = "med-"
    /// iOS keeps at most 64 pending requests: meds 36, habits 14, cabinet 12, rest timer 1.
    static let budget = 36

    static func content(title: String, body: String, med: UUID, slot: Date) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = "meds"
        content.categoryIdentifier = Reminders.medCategory
        content.userInfo = ["med": med.uuidString, "slot": slot.timeIntervalSince1970]
        return content
    }

    @MainActor
    static func reschedule(context: ModelContext) {
        guard !ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return }
        let meds = ((try? context.fetch(FetchDescriptor<Medication>())) ?? []).filter(\.isActive)
        let since = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: .now)) ?? .now
        let logs = (try? context.fetch(FetchDescriptor<DoseLog>(predicate: #Predicate { $0.scheduledFor >= since }))) ?? []
        let logged = Set(logs.filter { $0.takenAt != nil || $0.skipped }.map { ReminderPlan.doseKey($0.medicationID, $0.scheduledFor) })
        let byID = Dictionary(meds.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let plan = ReminderPlan.meds(meds.map { .init(id: $0.id, schedule: $0.schedule, createdAt: $0.createdAt) },
                                     logged: logged, now: .now, budget: budget)

        let requests: [UNNotificationRequest] = plan.compactMap { item in
            let fire = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: item.fireAt)
            let trigger = UNCalendarNotificationTrigger(dateMatching: fire, repeats: false)
            switch item.kind {
            case .dose, .nag:
                guard let id = item.subject, let med = byID[id], let slot = item.slot else { return nil }
                let details = [med.dose, med.instructions].filter { !$0.isEmpty }.joined(separator: " · ")
                let body = item.kind == .dose
                    ? (details.isEmpty ? "Time for your dose." : details)
                    : "Did you take your \(slot.formatted(date: .omitted, time: .shortened)) dose?"
                return UNNotificationRequest(identifier: item.id, content: content(title: med.name, body: body, med: id, slot: slot), trigger: trigger)
            case .keepGoing:
                let c = UNMutableNotificationContent()
                c.title = "Medicine reminders"
                c.body = "Open Ironloop so your reminders keep coming."
                c.threadIdentifier = "meds"
                return UNNotificationRequest(identifier: item.id, content: c, trigger: trigger)
            case .habit:
                return nil
            }
        }

        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            center.getPendingNotificationRequests { pending in
                // Snoozes ("medsnooze-") are left alone; they're cancelled when the dose is logged.
                center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(prefix) })
                for r in requests { center.add(r) }
            }
        }
        // A nudge for a dose that's now logged may already be on screen: clear it.
        center.getDeliveredNotifications { delivered in
            let stale = delivered.filter { n in
                guard let m = n.request.content.userInfo["med"] as? String, let mid = UUID(uuidString: m),
                      let ts = n.request.content.userInfo["slot"] as? Double else { return false }
                return logged.contains(ReminderPlan.doseKey(mid, Date(timeIntervalSince1970: ts)))
            }
            center.removeDeliveredNotifications(withIdentifiers: stale.map(\.request.identifier))
        }
    }
}
