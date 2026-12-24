import EventKit
import Foundation

/// Puts expiry dates from the (normal, not hidden) vault into your calendar with early alarms,
/// so renewing a passport or card isn't left to memory. Only the title and date go to the
/// calendar; numbers and other fields never leave the vault.
@MainActor
enum VaultReminders {
    private static let store = EKEventStore()
    private static let mapKey = "vault.calendarEvents"

    private static var isUITesting: Bool { ProcessInfo.processInfo.arguments.contains("-uiTesting") }

    private static var events: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: mapKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: mapKey) }
    }

    static func sync(_ entry: VaultEntry, tier: VaultTier) {
        guard !isUITesting else { return }
        Task {
            guard await access() else { return }
            clear(entry.id)
            guard tier == .normal, let due = VaultExpiry.date(entry), due > .now,
                  let calendar = store.defaultCalendarForNewEvents else { return }
            // After a restore on a new phone the calendar still has the old entry: use that one.
            if let old = existing(entry, due: due) {
                events[entry.id.uuidString] = old.eventIdentifier
                return
            }
            let event = EKEvent(eventStore: store)
            event.calendar = calendar
            event.isAllDay = true
            event.startDate = due
            event.endDate = due
            event.title = title(entry)
            event.notes = "\(signature) Renew it, then update the date in the Vault."
            // All-day alarms count from midnight; fire at 10:00.
            event.alarms = VaultExpiry.alarmDays(entry.kind).map { EKAlarm(relativeOffset: TimeInterval(-$0 * 86400 + 10 * 3600)) }
            if (try? store.save(event, span: .thisEvent, commit: true)) != nil, let id = event.eventIdentifier {
                events[entry.id.uuidString] = id
            }
        }
    }

    /// Adds calendar entries for any expiring items that don't have one yet.
    static func syncMissing(_ entries: [VaultEntry]) {
        let have = events
        for e in entries where have[e.id.uuidString] == nil && VaultExpiry.date(e).map({ $0 > .now }) == true {
            sync(e, tier: .normal)
        }
    }

    static func remove(_ entry: VaultEntry) {
        guard !isUITesting else { return }
        Task {
            guard await access() else { return }
            clear(entry.id)
        }
    }

    private static let signature = "Added by Ironloop."
    private static func title(_ entry: VaultEntry) -> String { "\(entry.title) expires" }

    /// The one this app made earlier for the same item and day, if no other item has it.
    private static func existing(_ entry: VaultEntry, due: Date) -> EKEvent? {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: due) ?? due
        let taken = Set(events.values)
        return store.events(matching: store.predicateForEvents(withStart: due, end: end, calendars: nil)).first {
            $0.isAllDay && $0.title == title(entry) && $0.notes?.hasPrefix(signature) == true && !taken.contains($0.eventIdentifier ?? "")
        }
    }

    private static func clear(_ id: UUID) {
        guard let eventID = events[id.uuidString] else { return }
        if let e = store.event(withIdentifier: eventID) { try? store.remove(e, span: .thisEvent, commit: true) }
        events[id.uuidString] = nil
    }

    private static func access() async -> Bool {
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess { return true }
        return (try? await store.requestFullAccessToEvents()) ?? false
    }
}

/// Reads expiry dates out of vault entries. Pure, unit tested.
enum VaultExpiry {
    /// Documents store "yyyy-MM-dd"; cards "MM/YY", good until the end of that month.
    static func date(_ entry: VaultEntry, calendar: Calendar = .current) -> Date? {
        guard let raw = entry.fields["expiry"]?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        switch entry.kind {
        case .document:
            let p = raw.split(separator: "-").compactMap { Int($0) }
            guard p.count == 3 else { return nil }
            return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
        case .card:
            let p = raw.split(separator: "/").compactMap { Int($0) }
            guard p.count == 2, (1...12).contains(p[0]) else { return nil }
            let year = p[1] < 100 ? 2000 + p[1] : p[1]
            guard let first = calendar.date(from: DateComponents(year: year, month: p[0], day: 1)),
                  let next = calendar.date(byAdding: .month, value: 1, to: first) else { return nil }
            return calendar.date(byAdding: .day, value: -1, to: next)
        case .note:
            return nil
        }
    }

    /// Days before expiry to be reminded. Documents need months: passports are often
    /// required to be valid for six months, and renewals take weeks.
    static func alarmDays(_ kind: VaultEntry.Kind) -> [Int] {
        kind == .card ? [30, 7] : [180, 60, 14]
    }
}
