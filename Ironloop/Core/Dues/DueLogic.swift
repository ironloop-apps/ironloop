import Foundation

enum DueKind: String, Codable, CaseIterable, Identifiable {
    /// Card or other bill: monthly on a fixed day by default, or every few months, yearly or once.
    case bill
    /// Subscription, insurance, domain... renews on a date, repeating.
    case renewal
    /// Warranty: one end date, no payment.
    case warranty

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bill: "Bill"
        case .renewal: "Renewal"
        case .warranty: "Warranty"
        }
    }

    var plural: String {
        switch self {
        case .bill: "Bills"
        case .renewal: "Renewals"
        case .warranty: "Warranties"
        }
    }

    var symbol: String {
        switch self {
        case .bill: "creditcard.fill"
        case .renewal: "arrow.triangle.2.circlepath"
        case .warranty: "checkmark.shield.fill"
        }
    }
}

enum Repeat: String, Codable, CaseIterable, Identifiable {
    case none, monthly, bimonthly, quarterly, yearly

    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: "Doesn't repeat"
        case .bimonthly: "Every 2 months"
        default: rawValue.capitalized
        }
    }

    var months: Int? {
        switch self {
        case .none: nil
        case .monthly: 1
        case .bimonthly: 2
        case .quarterly: 3
        case .yearly: 12
        }
    }
}

/// Pure date logic for dues, unit tested.
struct DueRule: Hashable {
    let kind: DueKind
    let dueDay: Int
    let date: Date
    let repeatRule: Repeat
    /// Charged by itself, so a date that has passed needs nothing from you.
    var autoPays = false
    /// When it was added: a date before that was never yours to pay here.
    var since: Date?

    private var isMonthlyBill: Bool { kind == .bill && repeatRule == .monthly }

    /// The due date that currently matters: an unpaid past one (overdue) or else the next upcoming one.
    /// - Parameter paidFor: the due date last marked paid.
    func currentDue(now: Date, paidFor: Date?, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        if autoPays, kind != .warranty { return nextCharge(from: today, calendar: calendar) }
        let paid = paidFor.map { calendar.startOfDay(for: $0) }
        switch kind {
        case .bill where repeatRule == .monthly:
            let thisMonth = Self.day(dueDay, inMonthOf: today, calendar: calendar)
            // Last month's, still unpaid, is what matters until this month's comes round:
            // a bill due on the 28th doesn't stop being overdue on the 1st.
            if thisMonth > today, let since {
                let last = occurrence(before: thisMonth, calendar: calendar)
                // Someone who has never ticked a payment here isn't told off on the 1st of every month;
                // the very first one still counts.
                let added = calendar.startOfDay(for: since)
                let tracked = paid != nil || occurrence(before: last, calendar: calendar) < added
                if last >= added, tracked, !isPaid(last, by: paid, calendar: calendar) { return last }
            }
            // A bill added after this month's day starts with next month's: nobody was asked to pay this one.
            let counts = since.map { thisMonth >= calendar.startOfDay(for: $0) } ?? true
            if thisMonth >= today || (counts && !isPaid(thisMonth, by: paid, calendar: calendar)) { return thisMonth }
            let next = calendar.date(byAdding: .month, value: 1, to: today)!
            return Self.day(dueDay, inMonthOf: next, calendar: calendar)
        case .warranty:
            return calendar.startOfDay(for: date)
        case .bill, .renewal:
            let first = calendar.startOfDay(for: date)
            guard let step = repeatRule.months else { return first }
            // The latest occurrence that is not in the future, counted from the first date so
            // the 31st stays the 31st after a short month.
            var n = 0
            while n < 1200, let d = calendar.date(byAdding: .month, value: step * (n + 1), to: first), d <= today { n += 1 }
            let d = calendar.date(byAdding: .month, value: step * n, to: first)!
            // If that one is upcoming or unpaid, it is the current one; otherwise the next.
            if d >= today || !isPaid(d, by: paid, calendar: calendar) { return d }
            return calendar.date(byAdding: .month, value: step * (n + 1), to: first)!
        }
    }

    /// Whether marking `paid` as paid settles `due`. A later one settles the ones before it, so
    /// paying early never brings an old one back; and moving a monthly bill to another day of
    /// the month doesn't undo that month's payment.
    func isPaid(_ due: Date, by paid: Date?, calendar: Calendar = .current) -> Bool {
        guard let paid else { return false }
        if isMonthlyBill { return calendar.compare(paid, to: due, toGranularity: .month) != .orderedAscending }
        guard let step = repeatRule.months else {
            // Or the day next to it: paid on a trip, before it was known where its date was written.
            return abs(Self.daysUntil(due, from: paid, calendar: calendar)) <= 1
        }
        // Up to 3 days before: payments saved when the 31st slipped to the 28th after February.
        guard let from = calendar.date(byAdding: .day, value: -3, to: due),
              // You can have paid the next one, and then have moved the date or chosen a shorter repeat: a year ahead,
              // and what that shifts. Further than that is a date typed wrong, which must not keep a bill quiet for years.
              let to = calendar.date(byAdding: .month, value: step + 14, to: due) else { return false }
        return paid >= from && paid <= to
    }

    /// The occurrence before this one; what counts as paid again when a payment is taken back.
    func occurrence(before due: Date, calendar: Calendar = .current) -> Date {
        let back = calendar.date(byAdding: .month, value: -(repeatRule.months ?? 0), to: due) ?? due
        return isMonthlyBill ? Self.day(dueDay, inMonthOf: back, calendar: calendar) : back
    }

    /// The date the calendar should remind you of. While one is overdue that is the next one: its own
    /// alarms are past, and the coming one still needs its early warning.
    func reminderDate(now: Date = .now, paidFor: Date?, calendar: Calendar = .current) -> Date {
        let (due, status) = current(now: now, paidFor: paidFor, calendar: calendar)
        guard case .overdue = status, repeatRule.months != nil else { return due }
        return nextCharge(from: calendar.startOfDay(for: now), calendar: calendar)
    }

    /// What was paid, after the date or the repeat was changed: the payment moves along to the
    /// nearest date under the new rule. Not when that is far off, as when you type in next year's
    /// date after paying this year's: that one is still to be paid.
    /// - Parameter on: when it was paid. A year typed wrong and then put right takes the payment along, if the right one
    ///   is nearer to that: else both years count as paid.
    func carried(_ paid: Date?, to new: DueRule, on: Date? = nil, calendar: Calendar = .current) -> Date? {
        guard let paid, new.kind != .warranty, !isMonthlyBill, !new.isMonthlyBill,
              !calendar.isDate(date, inSameDayAs: new.date) || repeatRule != new.repeatRule else { return paid }
        let first = calendar.startOfDay(for: new.date)
        if let on, calendar.isDate(paid, inSameDayAs: date), !calendar.isDate(date, equalTo: first, toGranularity: .year),
           calendar.dateComponents([.month, .day], from: date) == calendar.dateComponents([.month, .day], from: first) {
            return abs(first.timeIntervalSince(on)) < abs(paid.timeIntervalSince(on)) ? first : paid
        }
        func away(_ d: Date) -> Int { abs(Self.daysUntil(d, from: paid, calendar: calendar)) }
        var nearest = first
        if let step = new.repeatRule.months {
            for n in 1..<1200 {
                guard let d = calendar.date(byAdding: .month, value: step * n, to: first), away(d) < away(nearest) else { break }
                nearest = d
            }
        }
        return away(nearest) <= min(31, (new.repeatRule.months ?? 12) * 15) ? nearest : paid
    }

    /// The next time it charges, today included; its only date when it doesn't repeat.
    private func nextCharge(from today: Date, calendar: Calendar) -> Date {
        if kind == .bill, repeatRule == .monthly {
            let thisMonth = Self.day(dueDay, inMonthOf: today, calendar: calendar)
            if thisMonth >= today { return thisMonth }
            return Self.day(dueDay, inMonthOf: calendar.date(byAdding: .month, value: 1, to: today)!, calendar: calendar)
        }
        let first = calendar.startOfDay(for: date)
        guard let step = repeatRule.months else { return first }
        // Counted from the first date, so the 31st stays the 31st after a short month.
        for n in 0..<1200 {
            if let d = calendar.date(byAdding: .month, value: step * n, to: first), d >= today { return d }
        }
        return first
    }

    /// The date that matters now and what it means.
    func current(now: Date = .now, paidFor: Date?, calendar: Calendar = .current) -> (due: Date, status: DueStatus) {
        let due = currentDue(now: now, paidFor: paidFor, calendar: calendar)
        if autoPays, kind != .warranty {
            let past = due < calendar.startOfDay(for: now)
            return (due, past ? .paid : DueStatus.of(kind: kind, due: due, paidFor: nil, now: now, calendar: calendar))
        }
        return (due, DueStatus.of(kind: kind, due: due, paidFor: isPaid(due, by: paidFor, calendar: calendar) ? due : nil, now: now, calendar: calendar))
    }

    /// Clamp a day-of-month to the month's length (31 → 28/29/30).
    static func day(_ day: Int, inMonthOf ref: Date, calendar: Calendar) -> Date {
        let range = calendar.range(of: .day, in: .month, for: ref)!
        var c = calendar.dateComponents([.year, .month], from: ref)
        c.day = min(max(day, 1), range.count)
        return calendar.date(from: c)!
    }

    static func daysUntil(_ date: Date, from now: Date, calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }
}

/// The second tap of a double tap on "Mark paid" lands on whatever the list moved under the finger,
/// so no bill counts right after another; the same bill waits longer.
struct PaidTaps {
    static let anyBill: TimeInterval = 0.45
    static let sameBill: TimeInterval = 1
    private var last: (id: UUID, at: Date)?

    /// False for a tap that may belong to the one before it.
    mutating func counts(_ id: UUID, now: Date = .now) -> Bool {
        if let last, abs(now.timeIntervalSince(last.at)) < (last.id == id ? Self.sameBill : Self.anyBill) { return false }
        last = (id, now)
        return true
    }
}

enum DueStatus: Equatable {
    case paid, overdue(days: Int), dueToday, dueSoon(days: Int), later(days: Int), expired

    var isOverdue: Bool {
        if case .overdue = self { return true }
        return false
    }

    /// - Parameters:
    ///   - paidFor: the due date already marked paid, if any.
    static func of(kind: DueKind, due: Date, paidFor: Date?, now: Date = .now, calendar: Calendar = .current) -> DueStatus {
        if kind != .warranty, let paidFor, calendar.isDate(paidFor, inSameDayAs: due) { return .paid }
        let days = DueRule.daysUntil(due, from: now, calendar: calendar)
        if kind == .warranty { return days < 0 ? .expired : (days <= 30 ? .dueSoon(days: days) : .later(days: days)) }
        if days < 0 { return .overdue(days: -days) }
        if days == 0 { return .dueToday }
        if days <= 7 { return .dueSoon(days: days) }
        return .later(days: days)
    }
}

extension DueRule {
    /// Nothing left to do: a one-off bill or renewal that's paid, or a warranty that ended over a month ago.
    static func isFinished(kind: DueKind, repeats: Repeat, date: Date, status: DueStatus, now: Date = .now) -> Bool {
        switch kind {
        case .bill, .renewal: return repeats == .none && status == .paid
        case .warranty: return daysUntil(date, from: now) < -30
        }
    }

    /// Whether "Last One Isn't Paid" can take the previous payment back and show it as owed.
    /// Overdue rows already have an unpaid cycle in front, so stepping back would only clear "Last paid".
    static func canTakeBack(status: DueStatus, lastPaid: Date?, paidCycle: Date?) -> Bool {
        status != .paid && !status.isOverdue && lastPaid != nil && paidCycle != nil
    }
}

/// A renewal handed over by another app or server in a link: `ironloop://dues/add?items=<base64url JSON>`.
/// Anything can open a link, so nothing is added until you confirm it.
struct DueDraft: Codable, Hashable, Identifiable {
    var name: String
    /// yyyy-MM-dd
    var date: String
    var repeats: Repeat
    var amount: Double?
    var autoPays: Bool?
    var notes: String?

    var id: String { name + date }

    static let limit = 50

    static func decode(_ text: String, calendar: Calendar = .current) -> [DueDraft]? {
        var b64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64), let list = try? JSONDecoder().decode([DueDraft].self, from: data),
              !list.isEmpty, list.count <= limit else { return nil }
        let fine = list.allSatisfy {
            !$0.name.trimmingCharacters(in: .whitespaces).isEmpty && $0.name.count <= 80 && ($0.notes?.count ?? 0) <= 500
                && ($0.amount ?? 0) >= 0 && ($0.amount ?? 0) < 1e9 && $0.day(calendar) != nil
        }
        return fine && Set(list.map(\.id)).count == list.count ? list : nil
    }

    func day(_ calendar: Calendar = .current) -> Date? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: date)
    }

    /// The ones not already in the list, by name.
    static func new(_ drafts: [DueDraft], existing: [String]) -> [DueDraft] {
        let have = Set(existing.map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        return drafts.filter { !have.contains($0.name.trimmingCharacters(in: .whitespaces).lowercased()) }
    }
}
