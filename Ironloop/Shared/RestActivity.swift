import ActivityKit
import SwiftUI
import WidgetKit

/// The rest timer on the Lock Screen and in the Dynamic Island while you rest between sets.
struct RestAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var ends: Date
        /// "Goblet Squat · set 2 of 3"
        var next: String
    }

    var workout: String
}

/// Lock Screen and banner view of the rest timer; also drawn in the app's widget gallery.
struct RestLockScreenView: View {
    let workout: String
    let state: RestAttributes.ContentState
    var started: Date?
    var over = false

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(Color.orange.opacity(0.2))
                Image(systemName: over ? "bell.fill" : "timer")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.orange)
            }
            .frame(width: 50, height: 50)
            VStack(alignment: .leading, spacing: 2) {
                Text(over ? "Rest over" : "Rest · \(workout)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if over {
                    Text("Next set").font(.title.bold())
                } else {
                    Text(timerInterval: (started ?? .now)...max(state.ends, (started ?? .now)), countsDown: true)
                        .font(.title.bold().monospacedDigit())
                }
                Text(state.next)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
    }
}
