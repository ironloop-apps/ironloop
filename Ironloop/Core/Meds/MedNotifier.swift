import Foundation
import SwiftData
import UserNotifications

/// Keeps one-off reminders for the coming doses (see `ReminderPlan`), each with
/// Taken / Remind me in 10 min / Skip buttons. Doses already logged get no reminder.
enum MedNotifier {
    private static let prefix = "med-"
    /// iOS keeps at most 64 pending requests: meds 32, habits 12, cabinet 10, capture 8, rest timer 1.
    static let budget = 32

    static func content(title: String, body: String, meds: [UUID], slot: Date) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = "meds"
        content.categoryIdentifier = Reminders.medCategory
        // "med" is the first one (older reminders and snoozes only carry that); "meds" is all of them.
        content.userInfo = ["med": meds.first?.uuidString ?? "", "meds": meds.map(\.uuidString), "slot": slot.timeIntervalSince1970]
        return content
    }

    @MainActor
    static func reschedule(context: ModelContext, rebalanceCapture: Bool = true) {
        guard !ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return }
        // Reminders come from one device; the others stay quiet.
        guard DeviceSettings.remindersHere else { return Reminders.clearScheduled() }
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
                let group = item.subjects.compactMap { byID[$0] }
                guard let med = group.first, let slot = item.slot else { return nil }
                let time = slot.formatted(date: .omitted, time: .shortened)
                if group.count > 1 {
                    let names = ListFormatter.localizedString(byJoining: group.map(\.name))
                    let title = item.kind == .dose ? "\(group.count) medicines due" : "Did you take your \(time) medicines?"
                    return UNNotificationRequest(identifier: item.id,
                                                 content: content(title: title, body: names, meds: group.map(\.id), slot: slot), trigger: trigger)
                }
                let details = [med.dose, med.instructions].filter { !$0.isEmpty }.joined(separator: " · ")
                let body = item.kind == .dose
                    ? (details.isEmpty ? "Time for your dose." : details)
                    : "Did you take your \(time) dose?"
                return UNNotificationRequest(identifier: item.id, content: content(title: med.name, body: body, meds: [med.id], slot: slot), trigger: trigger)
            case .keepGoing:
                let c = UNMutableNotificationContent()
                c.title = "Medicine reminders"
                c.body = "Open Ironloop so your reminders keep coming."
                c.threadIdentifier = "meds"
                return UNNotificationRequest(identifier: item.id, content: c, trigger: trigger)
            case .habit, .capture:
                return nil
            }
        }

        PendingReminders.replace(prefix: prefix, with: requests)
        // A snooze goes once every medicine it is about is logged, wherever that was done.
        let active = Set(byID.keys)
        PendingReminders.drop(prefix: "medsnooze-") { content in
            guard let slot = content.userInfo["slot"] as? Double else { return false }
            return ReminderPlan.snoozeSettled(meds: Reminders.Tap.medIDs(content.userInfo), slot: Date(timeIntervalSince1970: slot),
                                              logged: logged, active: active)
        }
        if rebalanceCapture { CaptureNotifier.reschedule(context: context) }
        let center = UNUserNotificationCenter.current()
        // A nudge for a dose that's now logged may already be on screen: clear it.
        center.getDeliveredNotifications { delivered in
            let stale = delivered.filter { n in
                let ids = Reminders.Tap.medIDs(n.request.content.userInfo)
                guard !ids.isEmpty, let ts = n.request.content.userInfo["slot"] as? Double else { return false }
                let slot = Date(timeIntervalSince1970: ts)
                return ids.allSatisfy { logged.contains(ReminderPlan.doseKey($0, slot)) }
            }
            center.removeDeliveredNotifications(withIdentifiers: stale.map(\.request.identifier))
        }
    }
}
