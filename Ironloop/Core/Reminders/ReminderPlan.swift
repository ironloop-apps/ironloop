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

    struct CaptureInput: Equatable {
        let id: UUID
        let remindAt: Date
    }

    enum Kind: Equatable { case dose, nag, keepGoing, habit, capture }

    struct Item: Equatable {
        let id: String
        let kind: Kind
        let fireAt: Date
        /// Medicine, habit or capture item this is about (nil for keepGoing).
        let subject: UUID?
        /// The dose time, the habit's day or the capture reminder time.
        let slot: Date?
        /// Other medicines due at the same moment, sharing this one reminder.
        var others: [UUID] = []

        /// Every medicine this reminder covers.
        var subjects: [UUID] { (subject.map { [$0] } ?? []) + others }
    }

    struct OtherRequest: Equatable {
        let id: String
        let fireAt: Date
    }

    struct SwapPlan: Equatable {
        let evictCaptureIDs: [String]
        let keepCount: Int
    }

    static let iosNotificationLimit = 64
    static let nagAfter: TimeInterval = 30 * 60
    static let nagHorizon: TimeInterval = 12 * 3600
    static let medHorizonDays = 14
    /// A reminder can wait on the lock screen for days and be put off from there, so it is known this far back
    /// what was logged.
    static func loggedFrom(_ now: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: -14, to: calendar.startOfDay(for: now)) ?? now
    }

    /// How many notification slots Capture can safely take out of iOS's 64-request cap,
    /// leaving 1 slot for the rest/cooking timer when none is currently scheduled.
    static func availableSlots(limit: Int = iosNotificationLimit, usedByOthers: Int, hasRestTimer: Bool) -> Int {
        let reserve = hasRestTimer ? 0 : 1
        return max(0, limit - usedByOthers - reserve)
    }

    /// Fits a section's requests within iOS's 64-request limit, evicting furthest-out capture
    /// reminders first so medicines and other sections always win over capture reminders.
    static func swapPlan(
        limit: Int = iosNotificationLimit,
        prefix: String,
        capturePrefix: String,
        restID: String,
        others: [OtherRequest],
        requestCount: Int
    ) -> SwapPlan {
        let hasRest = prefix == restID || others.contains { $0.id.hasPrefix(restID) }
        let cap = limit - (hasRest ? 0 : 1)
        var excess = others.count + requestCount - cap
        var evict: [String] = []
        if excess > 0, prefix != capturePrefix {
            evict = others
                .filter { $0.id.hasPrefix(capturePrefix) }
                .sorted { ($0.fireAt, $0.id) > ($1.fireAt, $1.id) }
                .prefix(excess)
                .map(\.id)
            excess -= evict.count
        }
        let keepCount = excess > 0 ? max(0, requestCount - excess) : requestCount
        return SwapPlan(evictCaptureIDs: evict, keepCount: keepCount)
    }

    /// Whether a snoozed reminder has nothing left to ask: each of its medicines is logged for
    /// that dose (here or on another device), or no longer taken.
    static func snoozeSettled(meds: [UUID], slot: Date, logged: Set<String>, active: Set<UUID>) -> Bool {
        !meds.isEmpty && meds.allSatisfy { !active.contains($0) || logged.contains(doseKey($0, slot)) }
    }

    /// The pending ones the new plan no longer has. The rest are replaced where they stand.
    static func stale(_ pending: [String], keeping new: [String]) -> [String] {
        let new = Set(new)
        return pending.filter { !new.contains($0) }
    }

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
    /// When more reminders fall in the week than `budget` allows, the last slot nudges you to
    /// open the app so reminders keep coming.
    static func habits(_ habits: [HabitInput], doneToday: Set<UUID>, now: Date, budget: Int, calendar: Calendar = .current) -> [Item] {
        guard budget > 0 else { return [] }
        var items: [Item] = []
        let today = calendar.startOfDay(for: now)
        for day in 0..<7 {
            guard let d = calendar.date(byAdding: .day, value: day, to: today) else { continue }
            for h in habits where HabitLogic.isScheduled(h.weekdays, on: d, calendar: calendar) {
                if day == 0, doneToday.contains(h.id) { continue }
                guard let at = calendar.clock(h.reminder, on: d), at > now else { continue }
                items.append(Item(id: "habit-\(h.id.uuidString)@\(Int(d.timeIntervalSince1970))", kind: .habit, fireAt: at, subject: h.id, slot: d))
            }
        }
        items.sort { ($0.fireAt, $0.id) < ($1.fireAt, $1.id) }
        guard !items.isEmpty else { return [] }
        if items.count <= budget { return items }
        var kept = Array(items.prefix(max(1, budget - 1)))
        if budget > 1, let last = kept.last {
            kept.append(Item(id: "habit-keepgoing", kind: .keepGoing, fireAt: last.fireAt.addingTimeInterval(3600), subject: nil, slot: nil))
        }
        return kept
    }

    /// Capture reminders, soonest first. When more items are waiting than `budget` allows,
    /// the last slot asks you to open the app so the rest can be scheduled: an hour later, or
    /// already when the first one left out is due.
    static func capture(_ items: [CaptureInput], now: Date, budget: Int) -> [Item] {
        guard budget > 0 else { return [] }
        let upcoming = items
            .filter { $0.remindAt > now }
            .sorted { ($0.remindAt, $0.id.uuidString) < ($1.remindAt, $1.id.uuidString) }
        guard !upcoming.isEmpty else { return [] }
        if upcoming.count <= budget {
            return upcoming.map {
                Item(id: "cap-\($0.id.uuidString)", kind: .capture, fireAt: $0.remindAt, subject: $0.id, slot: $0.remindAt)
            }
        }
        // With a single place the first note itself goes in: opening the app plans the next.
        var kept: [Item] = upcoming.prefix(max(1, budget - 1)).map {
            Item(id: "cap-\($0.id.uuidString)", kind: .capture, fireAt: $0.remindAt, subject: $0.id, slot: $0.remindAt)
        }
        if budget > 1, let last = kept.last {
            kept.append(Item(id: "cap-keepgoing", kind: .keepGoing, fireAt: min(last.fireAt.addingTimeInterval(3600), upcoming[budget - 1].remindAt), subject: nil, slot: nil))
        }
        return kept
    }
}
