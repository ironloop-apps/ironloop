import ActivityKit
import AppIntents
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
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Color.orange.opacity(0.2))
                Image(systemName: over ? "bell.fill" : "timer")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.orange)
            }
            .frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(over ? "Rest over" : "Rest · \(workout)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if over {
                    Text("Next set").font(.title2.bold())
                } else {
                    Text(timerInterval: (started ?? .now)...max(state.ends, (started ?? .now)), countsDown: true)
                        .font(.title2.bold().monospacedDigit())
                }
                Text(state.next)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                if !over {
                    Button(intent: RestAddTimeIntent(seconds: 15)) {
                        Text("+15")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .fixedSize()
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(.orange)
                    .accessibilityLabel("Add 15 seconds")
                    .accessibilityIdentifier("rest.live.more")
                }
                Button(intent: RestSkipIntent()) {
                    Text(over ? "Done" : "Skip")
                        .font(.subheadline.weight(.semibold))
                        .fixedSize()
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(.orange)
                .accessibilityIdentifier("rest.live.skip")
            }
        }
        .padding(16)
    }
}
