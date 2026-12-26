import ActivityKit
import Foundation

/// Starts and ends the rest timer Live Activity alongside the rest notification.
@MainActor
enum RestLive {
    static func start(ends: Date, workout: String, next: String) {
        guard !ProcessInfo.processInfo.arguments.contains("-uiTesting"),
              ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = RestAttributes.ContentState(ends: ends, next: next)
        // Once the rest is over it stays up, marked stale, until the next set or the workout ends.
        let content = ActivityContent(state: state, staleDate: ends)
        enqueue {
            // One swiped away is still listed for a while: that one can't show anything any more.
            if let current = running {
                await current.update(content)
                return
            }
            _ = try? Activity.request(attributes: RestAttributes(workout: workout), content: content)
        }
    }

    static func end() {
        enqueue {
            for activity in Activity<RestAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    static var running: Activity<RestAttributes>? {
        Activity<RestAttributes>.activities.first { $0.activityState == .active || $0.activityState == .stale }
    }

    /// Until everything asked for so far is on the Lock Screen: iOS may stop the app right after a button there.
    static func settle() async { await queue?.value }

    private static var queue: Task<Void, Never>?

    /// One after the other, so an end never overtakes the start before it.
    private static func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = queue
        queue = Task { @MainActor in
            await previous?.value
            await work()
        }
    }
}
