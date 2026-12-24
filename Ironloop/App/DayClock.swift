import SwiftUI
import UIKit

/// Moves on when the app comes back to the front, at midnight, and when the clock or time zone
/// changes. A screen that shows anything relative to today reads `now` in its body, which
/// redraws it then: iOS keeps screens as they were, so one left open overnight would still say
/// yesterday.
@MainActor
@Observable
final class DayClock {
    static let shared = DayClock()

    private(set) var now = Date()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private init() {
        observers = [UIApplication.didBecomeActiveNotification, UIApplication.significantTimeChangeNotification, .NSCalendarDayChanged].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    DayClock.shared.now = Date()
                    Permissions.shared.refresh()
                }
            }
        }
    }
}
