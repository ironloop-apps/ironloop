import UIKit
import UserNotifications

/// Asks iOS for the time to finish something already started when the app is left. Always given
/// back: by `end()`, or by iOS running out of patience (about 30 seconds), which would
/// otherwise close the app.
@MainActor
final class BackgroundHold {
    private var id = UIBackgroundTaskIdentifier.invalid

    /// `onExpire` runs when the time is up and the work isn't done.
    init(_ name: String, onExpire: (@MainActor @Sendable () -> Void)? = nil) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) {
            MainActor.assumeIsolated {
                onExpire?()
                self.end()
            }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// Swaps one section's pending reminders for a new set. Every section goes through here.
///
/// "Taken" on the lock screen wakes the app for a moment only, so the swap holds on until it is
/// done; otherwise the nudge for a dose just taken could still come. And when several swaps
/// follow each other (three medicines ticked with one tap), only the last one counts.
@MainActor
enum PendingReminders {
    private static var latest: [String: Int] = [:]
    private static var queue: Task<Void, Never>?

    static func replace(prefix: String, with requests: [UNNotificationRequest]) {
        replace(prefix: prefix) { _ in requests }
    }

    /// Evaluates `build` once notification permission is granted and prior swaps have settled,
    /// passing the remaining slots out of iOS's 64-pending-notification limit.
    static func replace(prefix: String, build: @escaping @MainActor (_ availableSlots: Int) -> [UNNotificationRequest]) {
        let turn = next(prefix)
        let hold = BackgroundHold("Reminders")
        enqueue(hold: hold) {
            guard latest[prefix] == turn else { return }
            let center = UNUserNotificationCenter.current()
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true
            Permissions.shared.refresh()
            guard granted, latest[prefix] == turn else { return }
            let pending = await center.pendingNotificationRequests()
            guard latest[prefix] == turn else { return }
            let others = pending.filter { !$0.identifier.hasPrefix(prefix) }
            let hasRest = prefix == RestNotifier.id || others.contains { $0.identifier.hasPrefix(RestNotifier.id) }
            let available = ReminderPlan.availableSlots(
                limit: ReminderPlan.iosNotificationLimit,
                usedByOthers: others.count,
                hasRestTimer: hasRest
            )
            let requests = build(available)
            let plan = ReminderPlan.swapPlan(
                prefix: prefix,
                capturePrefix: CaptureNotifier.prefix,
                restID: RestNotifier.id,
                others: others.map { ReminderPlan.OtherRequest(id: $0.identifier, fireAt: nextDate($0)) },
                requestCount: requests.count
            )
            let kept = Array(requests.prefix(plan.keepCount))
            let old = pending.filter { $0.identifier.hasPrefix(prefix) }.map(\.identifier)
            await swap(ReminderPlan.stale(old, keeping: kept.map(\.identifier)) + plan.evictCaptureIDs, for: kept)
        }
    }

    /// Removes them all, for a device that has reminders turned off.
    static func clear(prefixes: [String]) {
        let turns = prefixes.map { ($0, next($0)) }
        let hold = BackgroundHold("Reminders")
        enqueue(hold: hold) {
            let pending = await UNUserNotificationCenter.current().pendingNotificationRequests().map(\.identifier)
            let still = turns.filter { latest[$0.0] == $0.1 }.map(\.0)
            let old = pending.filter { id in still.contains { id.hasPrefix($0) } }
            guard !old.isEmpty else { return }
            await swap(old, for: [])
        }
    }

    /// Removes the pending ones of a section that have become pointless, in line with the swaps, so
    /// one still on its way is seen too.
    static func drop(prefix: String, where pointless: @escaping @MainActor (UNNotificationContent) -> Bool) {
        let key = "drop " + prefix, turn = next(key)
        let hold = BackgroundHold("Reminders")
        enqueue(hold: hold) {
            guard latest[key] == turn else { return }
            let old = await UNUserNotificationCenter.current().pendingNotificationRequests()
                .filter { $0.identifier.hasPrefix(prefix) && pointless($0.content) }.map(\.identifier)
            guard !old.isEmpty, latest[key] == turn else { return }
            await swap(old, for: [])
        }
    }

    /// Until every swap asked for so far is with iOS.
    static func settle() async { await queue?.value }

    private static func enqueue(hold: BackgroundHold, _ work: @escaping @MainActor () async -> Void) {
        let previous = queue
        queue = Task { @MainActor in
            defer { hold.end() }
            await previous?.value
            await work()
        }
    }

    private static func nextDate(_ request: UNNotificationRequest) -> Date {
        if let cal = request.trigger as? UNCalendarNotificationTrigger {
            return cal.nextTriggerDate() ?? .distantFuture
        }
        if let interval = request.trigger as? UNTimeIntervalNotificationTrigger {
            return interval.nextTriggerDate() ?? .distantFuture
        }
        return .distantFuture
    }

    private static func next(_ prefix: String) -> Int {
        latest[prefix, default: 0] += 1
        return latest[prefix, default: 0]
    }

    /// `stale` goes, `new` comes. A reminder that stays is replaced in place (same identifier) and
    /// never taken out first, and everything is handed to iOS before the first wait: if the app is
    /// closed halfway, no medicine reminder is missing. Then waits for iOS, so the next swap in
    /// line counts these.
    private static func swap(_ stale: [String], for new: [UNNotificationRequest]) async {
        let center = UNUserNotificationCenter.current()
        if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }
        if !new.isEmpty {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                let all = DispatchGroup()
                for r in new {
                    all.enter()
                    center.add(r) { _ in all.leave() }
                }
                all.notify(queue: .main) { done.resume() }
            }
        } else if !stale.isEmpty {
            _ = await center.pendingNotificationRequests()
        }
    }
}
