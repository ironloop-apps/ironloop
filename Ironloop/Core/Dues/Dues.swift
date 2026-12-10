import Foundation
import SwiftData

enum DueKind: String, Codable, CaseIterable, Identifiable {
    /// Credit card or other monthly bill on a fixed day of the month.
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
    case none, monthly, quarterly, yearly

    var id: String { rawValue }
    var title: String { self == .none ? "Doesn't repeat" : rawValue.capitalized }

    var months: Int? {
        switch self {
        case .none: nil
        case .monthly: 1
        case .quarterly: 3
        case .yearly: 12
        }
    }
}

/// Anything with a date you must not miss.
@Model
final class DueItem {
    var id: UUID = UUID()
    var kindRaw: String = DueKind.bill.rawValue
    var name: String = ""
    /// Bills: day of month the payment is due (1...31).
    var dueDay: Int = 5
    /// Renewals and warranties: the next (or only) date.
    var date: Date = Date()
    var repeatRaw: String = Repeat.yearly.rawValue
    /// Typical amount in rupees; nil when it varies or doesn't apply.
    var amount: Double?
    var notes: String = ""
    /// Start of the cycle (first day of the month for bills, the due date for renewals) last marked paid.
    var paidCycle: Date?
    var paidAt: Date?
    /// Calendar event identifiers created for the current cycle.
    var eventIDs: [String] = []
    var createdAt: Date = Date()

    init(kind: DueKind, name: String) {
        self.kindRaw = kind.rawValue
        self.name = name
    }

    var kind: DueKind { DueKind(rawValue: kindRaw) ?? .bill }

    var repeatRule: Repeat {
        get { Repeat(rawValue: repeatRaw) ?? .none }
        set { repeatRaw = newValue.rawValue }
    }

    var rule: DueRule {
        DueRule(kind: kind, dueDay: dueDay, date: date, repeatRule: repeatRule)
    }
}

/// Pure date logic for dues, unit tested.
struct DueRule: Hashable {
    let kind: DueKind
    let dueDay: Int
    let date: Date
    let repeatRule: Repeat

    /// The due date that currently matters: an unpaid past one (overdue) or else the next upcoming one.
    /// - Parameter paidFor: the due date last marked paid.
    func currentDue(now: Date, paidFor: Date?, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        let paid = paidFor.map { calendar.startOfDay(for: $0) }
        switch kind {
        case .bill:
            let thisMonth = Self.day(dueDay, inMonthOf: today, calendar: calendar)
            if thisMonth >= today || thisMonth != paid {
                return thisMonth
            }
            let next = calendar.date(byAdding: .month, value: 1, to: today)!
            return Self.day(dueDay, inMonthOf: next, calendar: calendar)
        case .warranty:
            return calendar.startOfDay(for: date)
        case .renewal:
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
