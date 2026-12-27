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
    /// Where `date` and `paidCycle` were written, see `DayZone`. Nil from older versions.
    var zone: String?

    init(kind: DueKind, name: String) {
        self.kindRaw = kind.rawValue
        self.name = name
        self.zone = DayZone.current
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
        DueRule(kind: kind, dueDay: dueDay, date: dueDate, repeatRule: repeatRule, autoPays: autoPays, since: DayZone.here(createdAt, from: datesIn))
    }

    func current(now: Date = .now) -> (due: Date, status: DueStatus) { rule.current(now: now, paidFor: paidFor) }

    private var datesIn: String? { zone ?? DayZone.remembered(before: createdAt) }

    /// An old bill gets its zone when it is written to: the one it was made in, or home if you are there and its days
    /// begin at midnight. Otherwise it is left open until that is known: this can be a trip, and what was paid on it.
    private func settleZone() {
        guard zone == nil else { return }
        zone = datesIn ?? (DayZone.home == DayZone.current && paidCycle.map { DayZone.isMidnight($0, in: DayZone.current) } == true ? DayZone.current : nil)
    }

    /// The day in `date`, wherever you are now.
    var dueDate: Date {
        get { DayZone.here(date, from: datesIn) }
        set {
            guard newValue != dueDate else { return }
            settleZone()
            date = DayZone.day(newValue, in: zone)
        }
    }

    /// The day in `paidCycle`, wherever you are now.
    var paidFor: Date? {
        get { paidCycle.map { DayZone.here($0, from: DayZone.zone(ofMidnight: $0, in: datesIn)) } }
        set {
            guard newValue != paidFor else { return }
            settleZone()
            paidCycle = newValue.map { DayZone.day($0, in: zone) }
        }
    }
}

extension DueItem {
    /// A card or power bill is another amount each time; a renewal costs what it costs.
    var varies: Bool { kind == .bill && !autoPays }
    /// When you last marked it paid, where that is yours to do.
    var lastPaid: Date? { kind == .warranty || autoPays ? nil : paidAt }
}

/// What marking a bill paid changed, so that Undo puts back exactly that.
struct DuePayment: Equatable {
    var id: UUID
    var name: String
    var varies: Bool
    /// As it is on the bill, like `oldCycle`.
    var cycle: Date?
    var at: Date
    var oldCycle: Date?
    var oldAt: Date?
    var oldAmount: Double?
    /// Typed right after, for a bill that varies.
    var amount: Double?
}

/// Marking a bill paid, and taking that back, from every place that can. The calendar is brought in
/// line afterwards with `DueCalendar.sync`.
@MainActor
enum DueActions {
    @discardableResult
    static func markPaid(_ item: DueItem, due: Date, at: Date = .now, context: ModelContext) -> DuePayment {
        var payment = DuePayment(id: item.id, name: item.name, varies: item.varies, at: at,
                                 oldCycle: item.paidCycle, oldAt: item.paidAt, oldAmount: item.amount)
        item.paidFor = due
        item.paidAt = at
        payment.cycle = item.paidCycle
        try? context.save()
        return payment
    }

    private static func item(_ p: DuePayment, _ context: ModelContext) -> DueItem? {
        let id = p.id
        // Marked or changed otherwise since, here or on another device: that stands.
        return (try? context.fetch(FetchDescriptor<DueItem>(predicate: #Predicate { $0.id == id })))?.first { $0.paidCycle == p.cycle && $0.paidAt == p.at }
    }

    /// What it came to this time, shown as its usual amount from then on. Nil when the payment was
    /// changed since.
    static func note(_ amount: Double, for p: DuePayment, context: ModelContext) -> DuePayment? {
        guard p.varies, amount > 0 else { return p }
        guard let item = item(p, context) else { return nil }
        item.amount = amount
        try? context.save()
        var p = p
        p.amount = amount
        return p
    }

    /// False when it was changed since: then there is nothing of this left to undo.
    static func undo(_ p: DuePayment, context: ModelContext) -> Bool {
        guard let item = item(p, context) else { return false }
        item.paidCycle = p.oldCycle
        item.paidAt = p.oldAt
        if let amount = p.amount, item.amount == amount { item.amount = p.oldAmount }
        try? context.save()
        return true
    }

    /// Only this one is unpaid again, not the ones before it.
    static func markUnpaid(_ item: DueItem, due: Date, context: ModelContext) {
        item.paidFor = item.repeatRule == .none ? nil : item.rule.occurrence(before: due)
        item.paidAt = nil
        try? context.save()
    }
}
