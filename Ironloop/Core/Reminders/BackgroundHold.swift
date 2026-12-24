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

    static func replace(prefix: String, with requests: [UNNotificationRequest]) {
        let turn = next(prefix)
        let hold = BackgroundHold("Reminders")
        Task {
            defer { hold.end() }
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true else {
                Permissions.shared.refresh()
                return
            }
            guard latest[prefix] == turn else { return }
            let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
            guard latest[prefix] == turn else { return }
            swap(old, for: requests)
        }
    }

    /// Removes them all, for a device that has reminders turned off.
    static func clear(prefixes: [String]) {
        let turns = prefixes.map { ($0, next($0)) }
        let hold = BackgroundHold("Reminders")
        Task {
            defer { hold.end() }
            let pending = await UNUserNotificationCenter.current().pendingNotificationRequests().map(\.identifier)
            let still = turns.filter { latest[$0.0] == $0.1 }.map(\.0)
            swap(pending.filter { id in still.contains { id.hasPrefix($0) } }, for: [])
        }
    }

    private static func next(_ prefix: String) -> Int {
        latest[prefix, default: 0] += 1
        return latest[prefix, default: 0]
    }

    /// In one go, so no other swap can come in between.
    private static func swap(_ old: [String], for new: [UNNotificationRequest]) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: old)
        for r in new { center.add(r, withCompletionHandler: nil) }
    }
}
