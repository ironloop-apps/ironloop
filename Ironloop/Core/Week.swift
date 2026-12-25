import Foundation

/// Monday to Sunday, whatever day the calendar app starts on: a training week, and what the Sunday
/// check-in looks back on.
enum WeekClock {
    static func monday(of date: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: -((calendar.component(.weekday, from: start) + 5) % 7), to: start) ?? start
    }

    static func after(_ monday: Date, weeks: Int = 1, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: 7 * weeks, to: monday) ?? monday.addingTimeInterval(Double(weeks) * 7 * 86400)
    }

    /// The week a plan is made for: on Sunday already the next one.
    static func planned(_ now: Date, calendar: Calendar = .current) -> Date {
        let this = monday(of: now, calendar: calendar)
        return calendar.component(.weekday, from: now) == 1 ? after(this, calendar: calendar) : this
    }

    /// "2026-12-28". Always in Western digits and years, so every device writes the same.
    static func key(_ monday: Date, calendar: Calendar = .current) -> String {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = calendar.timeZone
        let p = c.dateComponents([.year, .month, .day], from: monday)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }

    static func date(_ key: String, calendar: Calendar = .current) -> Date? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        var c = Calendar(identifier: .gregorian)
        c.timeZone = calendar.timeZone
        return c.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }
}
