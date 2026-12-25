import EventKit
import Foundation
import SwiftData

/// Writes each unpaid due date into the iOS calendar with alarms, so reminders keep
/// working even if this app is deleted or stops opening. Paying removes them.
@MainActor
enum DueCalendar {
    private static let store = EKEventStore()
    /// The items this device has put in the calendar.
    private static let knownKey = "dues.inCalendar"
    /// Which event is whose. Event ids hold on this device only, so they are kept here: on the bill
    /// itself they would be saved, with all of its other fields, each time the app opens.
    private static let eventsKey = "dues.eventIDs"

    private static func eventIDs(of id: String) -> [String]? {
        (UserDefaults.standard.dictionary(forKey: eventsKey) as? [String: [String]])?[id]
    }

    private static func setEventIDs(_ ids: [String]?, of id: String) {
        var all = UserDefaults.standard.dictionary(forKey: eventsKey) as? [String: [String]] ?? [:]
        guard all[id] != ids else { return }
        all[id] = ids
        UserDefaults.standard.set(all, forKey: eventsKey)
    }

    static var isUITesting: Bool { ProcessInfo.processInfo.arguments.contains("-uiTesting") }

    /// Brings calendar events in line with every item. Safe to call after any change.
    /// `ask: false` (launch and background refresh) never shows the permission prompt.
    static func sync(context: ModelContext, ask: Bool = true) async {
        // One device writes the events; your calendar's own sync shows them everywhere.
        guard !isUITesting, DeviceSettings.remindersHere else { return }
        if ask {
            guard await requestAccess() else { return Permissions.shared.refresh() }
        } else {
            guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return }
        }
        guard let items = try? context.fetch(FetchDescriptor<DueItem>()) else { return }
        var tagged: [URL: [EKEvent]]?
        for item in items { sync(item, tagged: &tagged) }
        // One deleted on another device leaves its event here, still sounding its alarms.
        let ids = items.map(\.id.uuidString)
        for id in SyncLogic.gone(known: UserDefaults.standard.stringArray(forKey: knownKey) ?? [], now: ids) {
            guard let url = URL(string: "ironloop://due/\(id)") else { continue }
            // By id first: a warranty's can be years ahead, where links aren't looked up.
            let known = (eventIDs(of: id) ?? []).compactMap { store.event(withIdentifier: $0) }
            for e in known.isEmpty ? taggedEvents(url, &tagged) : known { try? store.remove(e, span: .thisEvent, commit: true) }
            setEventIDs(nil, of: id)
        }
        UserDefaults.standard.set(ids, forKey: knownKey)
    }

    /// Removes an item's calendar events (used before deleting it).
    static func remove(_ item: DueItem) async {
        // Deleting is no moment to ask for the calendar: without access nothing was ever put there.
        guard !isUITesting, EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return }
        var tagged: [URL: [EKEvent]]?
        for e in events(for: item, tagged: &tagged) { try? store.remove(e, span: .thisEvent, commit: false) }
        try? store.commit()
        setEventIDs(nil, of: item.id.uuidString)
    }

    /// The calendar link that ties an event to its item, the same on every device.
    private static func link(for item: DueItem) -> URL? {
        URL(string: "ironloop://due/\(item.id.uuidString)")
    }

    /// An item's events: by the ids saved on this device, or, when those were saved on
    /// another device, by the link on the event. Tagged events are looked up once per pass.
    private static func events(for item: DueItem, tagged: inout [URL: [EKEvent]]?) -> [EKEvent] {
        // Events from before the ids were kept here are noted on the bill.
        let local = (eventIDs(of: item.id.uuidString) ?? item.eventIDs).compactMap { store.event(withIdentifier: $0) }
        guard local.isEmpty, let url = link(for: item) else { return local }
        let near = taggedEvents(url, &tagged)
        let due = item.rule.reminderDate(paidFor: item.paidCycle), cal = Calendar.current
        // Further ahead than the pass looks, such as a long warranty: the app was installed again, say.
        guard near.isEmpty, due > lookedUpTo, let from = cal.date(byAdding: .day, value: -1, to: due),
              let to = cal.date(byAdding: .day, value: 2, to: due) else { return near }
        return store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil)).filter { $0.url == url }
    }

    private static var lookedUpTo: Date { Calendar.current.date(byAdding: .month, value: 30, to: .now) ?? .now }

    private static func taggedEvents(_ url: URL, _ tagged: inout [URL: [EKEvent]]?) -> [EKEvent] {
        if tagged == nil {
            let cal = Calendar.current
            let start = cal.date(byAdding: .month, value: -6, to: .now) ?? .now
            let found = store.events(matching: store.predicateForEvents(withStart: start, end: lookedUpTo, calendars: nil))
            tagged = Dictionary(grouping: found.filter { $0.url?.scheme == "ironloop" }, by: { $0.url! })
        }
        return tagged?[url] ?? []
    }

    private static func requestAccess() async -> Bool {
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess { return true }
        return (try? await store.requestFullAccessToEvents()) ?? false
    }

    private static func sync(_ item: DueItem, tagged: inout [URL: [EKEvent]]?) {
        let status = item.current().status
        let due = item.rule.reminderDate(paidFor: item.paidCycle)
        // One that pays itself needs a single heads-up, in time to cancel.
        let offsets: [Int] = item.kind == .warranty ? [-30, 0] : item.autoPays ? [-2] : [-5, -2, 0]
        let wanted = status != .paid && status != .expired
        let existing = events(for: item, tagged: &tagged)
        // Already right: one event on the current due date with the current title and reminders.
        if wanted, existing.count == 1, let e = existing.first,
           Calendar.current.isDate(e.startDate, inSameDayAs: due), e.title == title(for: item),
           e.alarms?.count == offsets.count {
            // Found by its link, or by an id on the bill: known by id from now on.
            if let id = e.eventIdentifier { setEventIDs([id], of: item.id.uuidString) }
            // Older events have no link yet; add it so other devices can find them. The amount may be new too.
            let missing = e.url == nil ? link(for: item) : nil
            if missing != nil || e.notes != notes(for: item) {
                if let missing { e.url = missing }
                e.notes = notes(for: item)
                try? store.save(e, span: .thisEvent, commit: true)
            }
            return
        }
        for e in existing { try? store.remove(e, span: .thisEvent, commit: false) }
        setEventIDs([], of: item.id.uuidString)

        guard wanted, let calendar = store.defaultCalendarForNewEvents else {
            try? store.commit()
            return
        }

        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.isAllDay = true
        event.startDate = due
        event.endDate = due
        event.title = title(for: item)
        event.url = link(for: item)
        event.notes = notes(for: item)
        // All-day alarms are relative to midnight; fire at 10:00.
        event.alarms = offsets.map { EKAlarm(relativeOffset: TimeInterval($0 * 86400 + 10 * 3600)) }
        if (try? store.save(event, span: .thisEvent, commit: false)) != nil, let id = event.eventIdentifier {
            setEventIDs([id], of: item.id.uuidString)
        }
        try? store.commit()
    }

    private static func notes(for item: DueItem) -> String {
        var notes = [item.autoPays ? "Added by Ironloop. It is paid automatically."
            : "Added by Ironloop. Mark it paid in the app and this reminder disappears."]
        if let amount = item.amount { notes.insert("Usual amount: ₹\(Int(safe: amount))", at: 0) }
        return notes.joined(separator: "\n")
    }

    private static func title(for item: DueItem) -> String {
        switch item.kind {
        case .bill: "\(item.name) bill due"
        case .renewal: "\(item.name) renews"
        case .warranty: "\(item.name) warranty ends"
        }
    }
}
