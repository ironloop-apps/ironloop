import EventKit
import Foundation
import SwiftData

/// Writes each unpaid due date into the iOS calendar with alarms, so reminders keep
/// working even if this app is deleted or stops opening. Paying removes them.
@MainActor
enum DueCalendar {
    private static let store = EKEventStore()

    static var isUITesting: Bool { ProcessInfo.processInfo.arguments.contains("-uiTesting") }

    /// Re-creates calendar events for every item. Safe to call after any change.
    static func sync(context: ModelContext) async {
        guard !isUITesting, await requestAccess() else { return }
        let items = (try? context.fetch(FetchDescriptor<DueItem>())) ?? []
        for item in items { sync(item) }
        try? context.save()
    }

    /// Removes an item's calendar events (used before deleting it).
    static func remove(_ item: DueItem) async {
        guard !isUITesting, !item.eventIDs.isEmpty, await requestAccess() else { return }
        for id in item.eventIDs {
            if let e = store.event(withIdentifier: id) { try? store.remove(e, span: .thisEvent, commit: false) }
        }
        try? store.commit()
        item.eventIDs = []
    }

    private static func requestAccess() async -> Bool {
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess { return true }
        return (try? await store.requestFullAccessToEvents()) ?? false
    }

    private static func sync(_ item: DueItem) {
        for id in item.eventIDs {
            if let e = store.event(withIdentifier: id) { try? store.remove(e, span: .thisEvent, commit: false) }
        }
        item.eventIDs = []

        let due = item.rule.currentDue(now: .now, paidFor: item.paidCycle)
        let status = DueStatus.of(kind: item.kind, due: due, paidFor: item.paidCycle)
        guard status != .paid, status != .expired, let calendar = store.defaultCalendarForNewEvents else {
            try? store.commit()
            return
        }

        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.isAllDay = true
        event.startDate = due
        event.endDate = due
        event.title = title(for: item)
        var notes = ["Added by Ironloop. Mark it paid in the app and this reminder disappears."]
        if let amount = item.amount { notes.insert("Usual amount: ₹\(Int(amount))", at: 0) }
        event.notes = notes.joined(separator: "\n")
        // All-day alarms are relative to midnight; fire at 10:00.
        let offsets: [Int] = item.kind == .warranty ? [-30, 0] : [-5, -2, 0]
        event.alarms = offsets.map { EKAlarm(relativeOffset: TimeInterval($0 * 86400 + 10 * 3600)) }
        if (try? store.save(event, span: .thisEvent, commit: false)) != nil, let id = event.eventIdentifier {
            item.eventIDs = [id]
        }
        try? store.commit()
    }

    private static func title(for item: DueItem) -> String {
        switch item.kind {
        case .bill: "\(item.name) bill due"
        case .renewal: "\(item.name) renews"
        case .warranty: "\(item.name) warranty ends"
        }
    }
}
