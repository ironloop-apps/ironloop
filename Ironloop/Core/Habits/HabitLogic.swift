import Foundation

enum HabitLogic {
    static func isScheduled(_ weekdays: [Int], on day: Date, calendar: Calendar = .current) -> Bool {
        weekdays.isEmpty || weekdays.contains(calendar.component(.weekday, from: day))
    }

    /// Orders habits with what is left today first (incomplete and scheduled today), then rest-day
    /// habits, then completed habits, preserving the existing order within each group.
    static func ordered<T>(_ items: [T], weekdays: (T) -> [Int], isDoneToday: (T) -> Bool, today: Date = .now, calendar: Calendar = .current) -> [T] {
        func rank(_ item: T) -> Int {
            if isDoneToday(item) { return 2 }
            return isScheduled(weekdays(item), on: today, calendar: calendar) ? 0 : 1
        }
        return items.enumerated()
            .sorted { a, b in
                let ra = rank(a.element), rb = rank(b.element)
                return ra != rb ? ra < rb : a.offset < b.offset
            }
            .map(\.element)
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

    /// The days behind a streak, newest first, and the missed day that it started after.
    static func breakdown(name: String, done: Set<Date>, weekdays: [Int], created: Date, today: Date = .now, calendar: Calendar = .current) -> Breakdown {
        let end = calendar.startOfDay(for: today)
        let start = calendar.startOfDay(for: created)
        func text(_ d: Date) -> String { d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
        var rows: [Breakdown.Row] = []
        var missed: Date?
        var day = end
        while day >= start {
            if isScheduled(weekdays, on: day, calendar: calendar) {
                if done.contains(day) {
                    rows.append(.init(title: text(day), value: nil, shown: "Done"))
                } else if day != end {
                    missed = day
                    break
                }
            }
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
        var section = Breakdown.Section(title: "Days in a row", rows: rows)
        if rows.isEmpty { section.detail = "No days in a row yet." }
        var notes: [String] = []
        if isScheduled(weekdays, on: end, calendar: calendar), !done.contains(end) {
            notes.append("Today isn't ticked yet. It only breaks the streak once the day is over.")
        }
        if let missed { notes.append("Last missed: \(text(missed)).") }
        if !weekdays.isEmpty { notes.append("Days it isn't planned for don't count and don't break the streak.") }
        if let rate = rate(done: done, weekdays: weekdays, created: created, today: today, calendar: calendar) {
            notes.append("Done on \(Int((rate * 100).rounded()))% of planned days in the last 30 days.")
        }
        return Breakdown(title: name, total: rows.count == 1 ? "1 day" : "\(rows.count) days", sections: [section], notes: notes)
    }
}
