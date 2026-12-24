import Foundation
import SwiftData

/// Anything with a date you must not miss.
@Model
final class DueItem {
    var id: UUID = UUID()
    var kindRaw: String = DueKind.bill.rawValue
    var name: String = ""
    /// Monthly bills: day of month the payment is due (1...31).
    var dueDay: Int = 5
    /// Other bills, renewals and warranties: the next (or only) date.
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

    /// False for bills saved before bills had a repeat choice: those are monthly.
    var repeatChosen: Bool = false

    var repeatRule: Repeat {
        get {
            if kind == .bill && !repeatChosen { return .monthly }
            return Repeat(rawValue: repeatRaw) ?? .none
        }
        set {
            repeatRaw = newValue.rawValue
            repeatChosen = true
        }
    }

    /// Charged by itself (card autopay, App Store): never overdue, nothing to mark paid.
    var autoPays: Bool = false

    var rule: DueRule {
        DueRule(kind: kind, dueDay: dueDay, date: date, repeatRule: repeatRule, autoPays: autoPays, since: createdAt)
    }

    func current(now: Date = .now) -> (due: Date, status: DueStatus) { rule.current(now: now, paidFor: paidCycle) }
}
