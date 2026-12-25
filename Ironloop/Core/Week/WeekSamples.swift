import Foundation

/// Made-up nights and words for UI tests.
enum WeekSamples {
    static func nights(from: Date, to: Date, calendar: Calendar = .current) -> WeekLook.Nights {
        var out: WeekLook.Nights = [:], day = calendar.startOfDay(for: from), i = 0
        while day < to, day <= .now {
            out[day] = [7.2, 6.6, 7.9, 6.9, 7.4, 8.1, 7.0][i % 7] + (i < 7 ? 0.3 : 0)
            i += 1
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? to
        }
        return out
    }

    static let words = "Training, meals and sleep are in for this week. You slept a little less than the week before."
}
