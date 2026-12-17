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
        Task {
            if let current = Activity<RestAttributes>.activities.first {
                await current.update(content)
                return
            }
            _ = try? Activity.request(attributes: RestAttributes(workout: workout), content: content)
        }
    }

    static func end() {
        Task {
            for activity in Activity<RestAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
