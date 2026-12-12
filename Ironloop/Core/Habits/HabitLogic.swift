import Foundation

enum HabitLogic {
    static func isScheduled(_ weekdays: [Int], on day: Date, calendar: Calendar = .current) -> Bool {
        weekdays.isEmpty || weekdays.contains(calendar.component(.weekday, from: day))
    }

    /// Consecutive scheduled days done, counting back from today. Today only breaks the
    /// streak once it is over, so an unticked today still shows yesterday's streak.
    static func streak(done: Set<Date>, weekdays: [Int], created: Date, today: Date = .now, calendar: Calendar = .current) -> Int {
        var day = calendar.startOfDay(for: today)
        let start = calendar.startOfDay(for: created)
        var count = 0
        var first = true
        while day >= start {
            if isScheduled(weekdays, on: day, calendar: calendar) {
                if done.contains(day) {
                    count += 1
                } else if !first {
                    break
                }
            }
            first = false
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
        return count
    }

    /// Share of scheduled days done over the last `days` days (today included), since creation.
    static func rate(done: Set<Date>, weekdays: [Int], created: Date, days: Int = 30, today: Date = .now, calendar: Calendar = .current) -> Double? {
        let end = calendar.startOfDay(for: today)
        let start = max(calendar.startOfDay(for: created), calendar.date(byAdding: .day, value: -(days - 1), to: end)!)
        var scheduled = 0, hit = 0
        var day = start
        while day <= end {
            if isScheduled(weekdays, on: day, calendar: calendar) {
                scheduled += 1
                if done.contains(day) { hit += 1 }
            }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        return scheduled == 0 ? nil : Double(hit) / Double(scheduled)
    }
}
