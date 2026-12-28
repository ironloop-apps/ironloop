import Foundation

enum CountdownLogic {
    /// Whole days between today and the date: positive in the future.
    static func days(to date: Date, from now: Date = .now, calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }

    /// A yearly date that has passed moves to its next occurrence. 29 Feb lands on 28 Feb in a year without it, and
    /// on 29 Feb again in the next leap year: `anchor` (see `anchor(of:)`) remembers the day it began on.
    /// - Parameter date: the day as it is here, see `DayZone`; compared as a day, not as a moment.
    static func nextYearly(_ date: Date, anchor: Int? = nil, now: Date = .now, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        var d = date
        // An older version on another device rolls 29 Feb to the 28th, also in a leap year: put right here.
        if anchor == 229, calendar.dateComponents([.month, .day], from: d) == DateComponents(month: 2, day: 28) {
            var c = calendar.dateComponents([.year, .hour, .minute, .second], from: d)
            (c.month, c.day) = (2, 29)
            if let leap = calendar.date(from: c), calendar.component(.month, from: leap) == 2 { d = leap }
        }
        var n = 0
        while calendar.startOfDay(for: d) < today, n < 200,
              let next = yearLater(d, anchor: anchor, calendar: calendar) {
            d = next
            n += 1
        }
        return d
    }

    /// 29 February as `month * 100 + day`: the only yearly date that can't keep its day every year. Nil for any other.
    static func anchor(of date: Date, calendar: Calendar = .current) -> Int? {
        let c = calendar.dateComponents([.month, .day], from: date)
        return c.month == 2 && c.day == 29 ? 229 : nil
    }

    private static func yearLater(_ d: Date, anchor: Int?, calendar: Calendar) -> Date? {
        guard let next = calendar.date(byAdding: .year, value: 1, to: d) else { return nil }
        // Only a date that sits on the 28th or 29th of February is on its way to or from the leap day: anything
        // else was changed since by another version of the app, and the anchor no longer means it.
        let now = calendar.dateComponents([.month, .day], from: d)
        guard let anchor, now.month == 2, now.day == 28 || now.day == 29 else { return next }
        var c = calendar.dateComponents([.year, .hour, .minute, .second], from: next)
        (c.month, c.day) = (anchor / 100, anchor % 100)
        // A year without 29 February would give 1 March: the 28th stays.
        guard let exact = calendar.date(from: c), calendar.component(.month, from: exact) == c.month else { return next }
        return exact
    }

    /// Titles that are almost always yearly.
    static func looksYearly(_ title: String) -> Bool {
        let t = title.lowercased()
        return ["birthday", "bday", "anniversary", "diwali", "holi", "christmas", "new year"].contains { t.contains($0) }
    }

    /// An icon that fits, out of those the form offers.
    static func symbol(for title: String) -> String {
        let words = Set(title.lowercased().split { !$0.isLetter }.map(String.init))
        let known: [(Set<String>, String)] = [
            (["birthday", "bday"], "birthday.cake.fill"), (["wedding", "anniversary", "shaadi"], "heart.fill"),
            (["trip", "flight", "holiday", "vacation", "travel"], "airplane"), (["exam", "exams", "graduation", "result", "results"], "graduationcap.fill"),
            (["haircut", "hair"], "scissors"), (["gym", "marathon", "race"], "dumbbell.fill"), (["car", "bike", "service"], "car.fill"),
            (["party", "diwali", "holi", "christmas"], "party.popper.fill"), (["home", "house", "filter", "bedsheet", "bedsheets"], "house.fill"),
        ]
        return known.first { !$0.0.isDisjoint(with: words) }?.1 ?? "star.fill"
    }

    static func label(days: Int, since: Bool) -> String {
        if since { return days == 0 ? "Today" : "\(abs(days)) day\(abs(days) == 1 ? "" : "s") ago" }
        switch days {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case ..<0: return "\(-days) day\(days == -1 ? "" : "s") ago"
        default: return "in \(days) days"
        }
    }
}
