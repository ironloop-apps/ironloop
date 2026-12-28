import Foundation

enum CountdownLogic {
    /// Whole days between today and the date: positive in the future.
    static func days(to date: Date, from now: Date = .now, calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }

    /// A yearly date that has passed moves to its next occurrence (29 Feb lands on 28 Feb).
    /// - Parameter date: the day as it is here, see `DayZone`; compared as a day, not as a moment.
    static func nextYearly(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        var d = date
        var n = 0
        while calendar.startOfDay(for: d) < today, n < 200,
              let next = calendar.date(byAdding: .year, value: 1, to: d) {
            d = next
            n += 1
        }
        return d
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
