import Foundation

/// Decides which one-off reminders to keep pending. Pure, so it can be unit tested.
///
/// iOS repeating reminders fire even after you've already logged the dose, and they can't
/// carry "which dose" in them. So instead the app keeps one-off reminders for the next
/// days, leaves out anything already logged, and re-plans whenever something changes,
/// the app opens, a background refresh runs, or you act on a reminder.
enum ReminderPlan {
    struct MedInput {
        let id: UUID
        let schedule: MedSchedule
        let createdAt: Date
    }

    struct HabitInput {
        let id: UUID
        let weekdays: [Int]
        let reminder: Int
    }

    enum Kind: Equatable { case dose, nag, keepGoing, habit }

    struct Item: Equatable {
        let id: String
        let kind: Kind
        let fireAt: Date
        /// Medicine or habit this is about (nil for keepGoing).
        let subject: UUID?
        /// The dose time or the habit's day.
        let slot: Date?
        /// Other medicines due at the same moment, sharing this one reminder.
        var others: [UUID] = []

        /// Every medicine this reminder covers.
        var subjects: [UUID] { (subject.map { [$0] } ?? []) + others }
    }

    static let nagAfter: TimeInterval = 30 * 60
    static let nagHorizon: TimeInterval = 12 * 3600
    static let medHorizonDays = 14

    static func doseKey(_ med: UUID, _ time: Date) -> String {
        "\(med.uuidString)@\(Int(time.timeIntervalSince1970))"
    }

    /// Dose reminders, plus a "did you take it?" nudge 30 minutes later for doses in the next
    /// 12 hours. `logged` holds `doseKey`s that are taken or skipped. When the plan runs out
    /// (budget or horizon), a last reminder asks you to open the app so they keep coming.
    static func meds(_ meds: [MedInput], logged: Set<String>, now: Date, budget: Int, calendar: Calendar = .current) -> [Item] {
        guard budget > 1 else { return [] }
        var items: [Item] = []
        let today = calendar.startOfDay(for: now)
        // From yesterday: a dose at 23:50 still gets its nudge at 00:20.
        for day in -1..<medHorizonDays {
            guard let d = calendar.date(byAdding: .day, value: day, to: today) else { continue }
            for med in meds {
                for t in med.schedule.doses(on: d, calendar: calendar) where t >= med.createdAt.addingTimeInterval(-60) {
                    let key = doseKey(med.id, t)
                    if logged.contains(key) { continue }
                    if t > now {
                        items.append(Item(id: "med-dose-\(key)", kind: .dose, fireAt: t, subject: med.id, slot: t))
                    }
                    let nag = t.addingTimeInterval(nagAfter)
                    if nag > now, t < now.addingTimeInterval(nagHorizon) {
                        items.append(Item(id: "med-nag-\(key)", kind: .nag, fireAt: nag, subject: med.id, slot: t))
                    }
                }
            }
        }
        items.sort { $0.fireAt < $1.fireAt }
        items = sharedByTime(items)
        guard !items.isEmpty else { return [] }
        var kept = Array(items.prefix(budget - 1))
        if let last = kept.last {
            kept.append(Item(id: "med-keepgoing", kind: .keepGoing, fireAt: last.fireAt.addingTimeInterval(3600), subject: nil, slot: nil))
        }
        return kept
    }

    /// Doses (or nudges) at the same minute become one reminder, so three morning pills are
    /// one notification and one "Taken" tap, not three.
    static func sharedByTime(_ items: [Item]) -> [Item] {
        var out: [Item] = []
        var index: [String: Int] = [:]
        for item in items {
            guard item.kind == .dose || item.kind == .nag, let s = item.subject else { out.append(item); continue }
            let key = "\(item.kind)@\(Int(item.fireAt.timeIntervalSince1970))"
            if let i = index[key] { out[i].others.append(s) } else { index[key] = out.count; out.append(item) }
        }
        return out
    }

    /// One reminder per scheduled day for the next week; today's is left out once done.
    static func habits(_ habits: [HabitInput], doneToday: Set<UUID>, now: Date, budget: Int, calendar: Calendar = .current) -> [Item] {
        var items: [Item] = []
        let today = calendar.startOfDay(for: now)
        for day in 0..<7 {
            guard let d = calendar.date(byAdding: .day, value: day, to: today) else { continue }
            for h in habits where HabitLogic.isScheduled(h.weekdays, on: d, calendar: calendar) {
                if day == 0, doneToday.contains(h.id) { continue }
                guard let at = calendar.date(byAdding: .minute, value: h.reminder, to: d), at > now else { continue }
                items.append(Item(id: "habit-\(h.id.uuidString)@\(Int(d.timeIntervalSince1970))", kind: .habit, fireAt: at, subject: h.id, slot: d))
            }
        }
        return Array(items.sorted { $0.fireAt < $1.fireAt }.prefix(budget))
    }
}
