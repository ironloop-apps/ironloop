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

    /// The due date that currently matters: an unpaid past one (overdue) or else the next upcoming one.
    /// - Parameter paidFor: the due date last marked paid.
    func currentDue(now: Date, paidFor: Date?, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        if autoPays, kind != .warranty { return nextCharge(from: today, calendar: calendar) }
        let paid = paidFor.map { calendar.startOfDay(for: $0) }
        switch kind {
        case .bill where repeatRule == .monthly:
            let thisMonth = Self.day(dueDay, inMonthOf: today, calendar: calendar)
            if thisMonth >= today || thisMonth != paid {
                return thisMonth
            }
            let next = calendar.date(byAdding: .month, value: 1, to: today)!
            return Self.day(dueDay, inMonthOf: next, calendar: calendar)
        case .warranty:
            return calendar.startOfDay(for: date)
        case .bill, .renewal:
            var d = calendar.startOfDay(for: date)
            guard let step = repeatRule.months else { return d }
            // Move to the latest occurrence that is not in the future.
            var count = 0
            while count < 1200, let n = calendar.date(byAdding: .month, value: step, to: d), n <= today {
                d = n
                count += 1
            }
            // If that one is upcoming or unpaid, it is the current one; otherwise the next.
            if d >= today || d != paid { return d }
            return calendar.date(byAdding: .month, value: step, to: d)!
        }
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
        return (due, DueStatus.of(kind: kind, due: due, paidFor: paidFor, now: now, calendar: calendar))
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

enum DueStatus: Equatable {
    case paid, overdue(days: Int), dueToday, dueSoon(days: Int), later(days: Int), expired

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
