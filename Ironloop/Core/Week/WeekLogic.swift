import Foundation

/// Everything the Sunday check-in counts, as plain values: this week, and enough before it to say
/// what changed.
struct WeekLook {
    struct Workout: Equatable {
        var date: Date
        var minutes: Double
        var sets: Int
        var km: Double = 0
        /// Heaviest weight lifted, by exercise name.
        var tops: [String: Double] = [:]
    }

    struct Dose: Equatable {
        var at: Date
        var taken: Bool
        var skipped = false
    }

    struct Habit: Equatable {
        var name: String
        var weekdays: [Int]
        var created: Date
        var done: Set<Date>
    }

    struct Bill: Equatable {
        var name: String
        var due: Date
        var amount: Double?
        var autoPays = false
        var overdue = false
    }

    struct Weight: Equatable {
        var date: Date
        var kg: Double
    }

    /// Hours asleep, by the day you woke up on.
    typealias Nights = [Date: Double]

    /// The week's Monday.
    var monday: Date
    var workouts: [Workout] = []
    var weights: [Weight] = []
    var meals: [MealFacts] = []
    var proteinTarget: Int?
    /// Nil when Apple Health gives nothing.
    var nights: Nights?
    var doses: [Dose] = []
    var habits: [Habit] = []
    /// For the week after, and only while it is still ahead.
    var bills: [Bill] = []
    var ahead = WeekAhead()
}

/// What could be done next, counted from the modules.
struct WeekAhead: Equatable {
    var gymChanges = 0
    /// Medicines that run out within a week.
    var medsLow = 0
    /// Things at home that go off within a week.
    var expiring = 0
    var plannedMeals = 0
    /// Meals have been planned lately, so an empty week is worth a word.
    var plansMeals = false
}

/// One number of the week, with what changed, and the place it comes from.
struct WeekLine: Equatable, Identifiable {
    /// `Module` raw value: where a tap leads.
    var area: String
    var title: String
    var value: String
    var detail = ""
    /// What the assistant gets instead of the line itself.
    var fact: String?

    var id: String { area + title }
    var told: String { fact ?? "\(title): \(value)" + (detail.isEmpty ? "" : ". \(detail)") }
}

struct WeekStep: Equatable, Identifiable {
    var area: String
    var title: String
    var reason: String
    var id: String { area + title }
}

struct WeekPage: Equatable {
    var monday: Date
    var lines: [WeekLine] = []
    var steps: [WeekStep] = []

    /// Bills alone are no week to look back on.
    var isEmpty: Bool { !lines.contains { $0.area != "dues" } }
    var facts: [String] { ["Week: \(WeekLogic.span(monday))"] + lines.map(\.told) }
}

enum WeekLogic {
    // MARK: Which week

    /// The week to look back on: on Sunday the one that ends today, else the last whole one.
    static func reported(_ now: Date, calendar: Calendar = .current) -> Date {
        let this = WeekClock.monday(of: now, calendar: calendar)
        return calendar.component(.weekday, from: now) == 1 ? this : WeekClock.after(this, weeks: -1, calendar: calendar)
    }

    /// The way the region writes it: "21–27 December", "December 21 – 27".
    /// Over New Year it names both years, and the months shorter for it.
    static func span(_ monday: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let sunday = calendar.date(byAdding: .day, value: 6, to: monday) ?? monday
        var style = Date.IntervalFormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        let oneYear = calendar.isDate(monday, equalTo: sunday, toGranularity: .year)
        style = style.day().month(oneYear ? .wide : .abbreviated)
        return (monday..<sunday).formatted(style)
    }

    /// The doses to count for a medicine: those its schedule has now, day by day, without the ones that
    /// had another time then. Marks of a day all at other times mean another schedule: only they count.
    static func due(_ days: [[Date]], marked: [Date], calendar: Calendar = .current) -> [Date] {
        days.flatMap { slots -> [Date] in
            guard let first = slots.first else { return [] }
            let then = marked.filter { calendar.isDate($0, inSameDayAs: first) }
            guard then.isEmpty || then.contains(where: slots.contains) else { return [] }
            var left = slots
            for mark in then.sorted() where !slots.contains(mark) {
                // Moved since: this mark is of the nearest one that has none.
                guard let near = left.filter({ !then.contains($0) }).min(by: { abs($0.timeIntervalSince(mark)) < abs($1.timeIntervalSince(mark)) }) else { break }
                left.removeAll { $0 == near }
            }
            return left
        }
    }

    /// When the quiet reminder comes next: this Sunday at that time, unless that is over or the week
    /// was already looked at. `seen`: the key of the last week looked at.
    static func reminder(minutes: Int, seen: String?, now: Date, calendar: Calendar = .current) -> Date? {
        let this = WeekClock.monday(of: now, calendar: calendar)
        for week in [this, WeekClock.after(this, calendar: calendar)] {
            guard seen != WeekClock.key(week, calendar: calendar), let sunday = calendar.date(byAdding: .day, value: 6, to: week),
                  let at = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: sunday), at > now else { continue }
            return at
        }
        return nil
    }

    // MARK: The page

    static func page(_ l: WeekLook, now: Date = .now, unit: WeightUnit = .current, calendar: Calendar = .current, locale: Locale = .current) -> WeekPage {
        let span = Span(l.monday, now: now, calendar: calendar, locale: locale)
        var page = WeekPage(monday: l.monday)
        page.lines = [training(l, span, unit), weight(l, span), food(l, span), sleep(l, span), medicines(l, span), habits(l, span), bills(l, span)].compactMap { $0 }
        if l.monday == reported(now, calendar: calendar) { page.steps = steps(l, page, span) }
        return page
    }

    /// The week's edges, and the week before.
    private struct Span {
        let start: Date, end: Date, before: Date
        let now: Date
        let calendar: Calendar
        let locale: Locale

        init(_ monday: Date, now: Date, calendar: Calendar, locale: Locale) {
            start = monday
            end = WeekClock.after(monday, calendar: calendar)
            before = WeekClock.after(monday, weeks: -1, calendar: calendar)
            self.now = now
            self.calendar = calendar
            self.locale = locale
        }

        func has(_ d: Date) -> Bool { d >= start && d < end && d <= now }
        func hadBefore(_ d: Date) -> Bool { d >= before && d < start }
        var days: [Date] { (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }.filter { $0 <= now } }
    }

    private static func training(_ l: WeekLook, _ s: Span, _ unit: WeightUnit) -> WeekLine? {
        let mine = l.workouts.filter { s.has($0.date) }, earlier = l.workouts.filter { $0.date < s.start }
        let from = WeekClock.after(s.start, weeks: -4, calendar: s.calendar)
        let recent = earlier.filter { $0.date >= from }
        guard !mine.isEmpty || !recent.isEmpty else { return nil }
        var parts: [String] = []
        // Against the four weeks before, once there are at least two of them.
        if let first = earlier.map(\.date).min(), first < WeekClock.after(s.start, weeks: -2, calendar: s.calendar) {
            let weeks = min(4, max(1, (s.start.timeIntervalSince(first) / 604_800).rounded(.up)))
            let usual = Int((Double(recent.count) / weeks).rounded())
            if usual > 0 { parts.append(usual == mine.count ? "As usual" : "Usually about \(usual)") }
        }
        let minutes = mine.map(\.minutes).filter { $0 > 0 && $0 <= 240 }.reduce(0, +)
        if minutes >= 5 { parts.append("\(duration(minutes)) in all") }
        let km = mine.map(\.km).reduce(0, +)
        if km >= 0.1 { parts.append("\(LabLogic.format((km * 10).rounded() / 10)) km on the machines") }
        var best: [String: Double] = [:]
        for w in earlier { best.merge(w.tops, uniquingKeysWith: max) }
        var new: [String: Double] = [:]
        for w in mine { new.merge(w.tops, uniquingKeysWith: max) }
        // Lighter weights done for the first time are no record.
        let records = new.filter { name, w in best[name].map { w > $0 + 0.01 } ?? false }.sorted { ($0.value - (best[$0.key] ?? 0), $1.key) > ($1.value - (best[$1.key] ?? 0), $0.key) }
        if !records.isEmpty {
            parts.append("Heaviest so far: " + records.prefix(2).map { "\($0.key) \(unit.format($0.value))" }.joined(separator: ", "))
        }
        return WeekLine(area: "gym", title: "Training", value: mine.isEmpty ? "No workout" : count(mine.count, "workout"), detail: parts.joined(separator: " · "))
    }

    private static func weight(_ l: WeekLook, _ s: Span) -> WeekLine? {
        let sorted = l.weights.sorted { $0.date < $1.date }
        guard let last = sorted.last(where: { s.has($0.date) }) else { return nil }
        func kg(_ v: Double) -> String { LabLogic.format((v * 10).rounded() / 10) }
        var detail = ""
        if let before = sorted.last(where: { $0.date < s.start }), s.start.timeIntervalSince(before.date) < 60 * 86400 {
            let diff = ((last.kg * 10).rounded() - (before.kg * 10).rounded()) / 10
            var style = Date.FormatStyle(locale: s.locale).day().month(.abbreviated)
            style.timeZone = s.calendar.timeZone
            let day = before.date.formatted(style)
            detail = abs(diff) < 0.05 ? "The same as on \(day)" : "\(kg(abs(diff))) kg \(diff < 0 ? "less" : "more") than on \(day)"
        }
        return WeekLine(area: "body", title: "Weight", value: "\(kg(last.kg)) kg", detail: detail)
    }

    private static func food(_ l: WeekLook, _ s: Span) -> WeekLine? {
        func days(_ inside: (Date) -> Bool) -> [MealLogic.DayTotal] {
            Dictionary(grouping: l.meals.filter { $0.eaten && inside($0.date) }) { s.calendar.startOfDay(for: $0.date) }
                .map { .init(day: $0.key, nutrition: MealLogic.totals($0.value), meals: $0.value.count) }
        }
        let mine = days(s.has), before = days(s.hadBefore)
        let meals = mine.map(\.meals).reduce(0, +)
        guard meals > 0 else { return nil }
        // An average of one day, or of coffees, says nothing.
        guard mine.filter({ $0.meals >= 2 }).count >= 2, let kcal = MealLogic.average(mine, \.kcal) else {
            return WeekLine(area: "meals", title: "Food", value: "\(count(meals, "meal")) logged", detail: "Too few for an average")
        }
        var parts: [String] = []
        if let p = MealLogic.average(mine, \.protein) { parts.append("About \(whole(p)) g protein" + (l.proteinTarget.map { " of \($0)" } ?? "")) }
        if before.filter({ $0.meals >= 2 }).count >= 2, let was = MealLogic.average(before, \.kcal) { parts.append("\(tens(was)) kcal the week before") }
        parts.append("\(mine.count) of \(s.days.count) days logged")
        return WeekLine(area: "meals", title: "Food", value: "About \(tens(kcal)) kcal a day", detail: parts.joined(separator: " · "))
    }

    private static func sleep(_ l: WeekLook, _ s: Span) -> WeekLine? {
        guard let nights = l.nights else { return nil }
        let mine = nights.filter { s.has($0.key) }.map(\.value), before = nights.filter { s.hadBefore($0.key) }.map(\.value)
        guard mine.count >= 2 else { return nil }
        let average = mine.reduce(0, +) / Double(mine.count) * 60
        var parts = [count(mine.count, "night")]
        if before.count >= 2 {
            // Compared as shown, so the two numbers and the difference always add up.
            let diff = fives(average) - fives(before.reduce(0, +) / Double(before.count) * 60)
            parts.append(diff == 0 ? "The same as the week before" : "\(duration(Double(abs(diff)))) \(diff < 0 ? "less" : "more") than the week before")
        }
        return WeekLine(area: "sleep", title: "Sleep", value: "\(duration(Double(fives(average)))) a night", detail: parts.joined(separator: " · "))
    }

    /// Counts only: which medicine it was stays in Meds.
    private static func medicines(_ l: WeekLook, _ s: Span) -> WeekLine? {
        let due = l.doses.filter { $0.at >= s.start && $0.at < s.end && ($0.taken || $0.skipped || $0.at.addingTimeInterval(MedLogic.grace) <= s.now) }
        let taken = due.filter(\.taken).count, skipped = due.filter { $0.skipped && !$0.taken }.count
        // Never ticked: not kept here, which isn't the same as not taken.
        guard taken + skipped > 0 else { return nil }
        let open = due.count - taken - skipped
        return WeekLine(area: "meds", title: "Medicines", value: "\(taken) of \(count(due.count, "dose")) taken",
                        detail: [skipped > 0 ? "\(skipped) skipped" : "", open > 0 ? "\(open) not marked" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
    }

    private static func habitCounts(_ l: WeekLook, _ s: Span) -> [(name: String, done: Int, due: Int)] {
        l.habits.compactMap { h in
            let first = s.calendar.startOfDay(for: h.created)
            // Today is only open, not missed.
            let days = s.days.filter { d in
                let ticked = h.done.contains(d)
                return ticked || (d >= first && HabitLogic.isScheduled(h.weekdays, on: d, calendar: s.calendar) && !s.calendar.isDate(d, inSameDayAs: s.now))
            }
            return days.isEmpty ? nil : (h.name, days.filter { h.done.contains($0) }.count, days.count)
        }
    }

    private static func habits(_ l: WeekLook, _ s: Span) -> WeekLine? {
        let all = habitCounts(l, s)
        guard !all.isEmpty else { return nil }
        let done = all.map(\.done).reduce(0, +), due = all.map(\.due).reduce(0, +)
        let shown = all.count == 1 ? [all[0].name] : all.prefix(3).map { "\($0.name) \($0.done) of \($0.due)" }
        return WeekLine(area: "habits", title: "Habits", value: "\(done) of \(due) done", detail: shown.joined(separator: " · "))
    }

    private static func bills(_ l: WeekLook, _ s: Span) -> WeekLine? {
        guard !l.bills.isEmpty else { return nil }
        let sorted = l.bills.sorted { ($0.due, $0.name) < ($1.due, $1.name) }
        let names = sorted.prefix(3).map { b in
            [b.name, b.overdue ? "overdue" : weekday(b.due, s), b.amount.map(rupees) ?? "", b.autoPays ? "pays itself" : ""].filter { !$0.isEmpty }.joined(separator: " ")
        } + (sorted.count > 3 ? ["\(sorted.count - 3) more"] : [])
        return WeekLine(area: "dues", title: "Coming week", value: count(sorted.count, "bill"), detail: names.joined(separator: " · "),
                        fact: "Coming week: \(count(sorted.count, "bill")) due")
    }

    // MARK: Worth doing next

    /// One or two, the most pressing first, each from another place. None is fine too.
    private static func steps(_ l: WeekLook, _ page: WeekPage, _ s: Span) -> [WeekStep] {
        var out: [WeekStep] = []
        let toPay = l.bills.filter { !$0.autoPays }.sorted { ($0.due, $0.name) < ($1.due, $1.name) }
        func pay(_ b: WeekLook.Bill) -> WeekStep {
            let more = toPay.count - 1
            return WeekStep(area: "dues", title: "Pay \(b.name)", reason: (b.overdue ? "Overdue" : "Due \(weekday(b.due, s, wide: true))")
                + (b.amount.map { " · \(rupees($0))" } ?? "") + (more > 0 ? " · \(more) more this week" : ""))
        }
        let pressing = toPay.first { $0.overdue || $0.due.timeIntervalSince(s.now) < 3 * 86400 }
        if let pressing { out.append(pay(pressing)) }
        if l.ahead.medsLow > 0 { out.append(.init(area: "meds", title: "Refill \(count(l.ahead.medsLow, "medicine"))", reason: "\(l.ahead.medsLow == 1 ? "It runs" : "They run") out within a week")) }
        if l.ahead.gymChanges > 0 { out.append(.init(area: "gym", title: "Look at the gym plan", reason: "\(count(l.ahead.gymChanges, "change")) proposed for the week")) }
        if pressing == nil, let first = toPay.first { out.append(pay(first)) }
        if l.ahead.expiring > 0 { out.append(.init(area: "homeCabinet", title: "Use up what goes off", reason: "\(count(l.ahead.expiring, "thing")) at home within a week")) }
        if l.ahead.plansMeals, l.ahead.plannedMeals == 0 { out.append(.init(area: "meals", title: "Plan the week's dinners", reason: "Nothing is planned yet")) }
        if let rare = habitCounts(l, s).filter({ $0.due >= 3 && $0.done * 3 <= $0.due }).min(by: { ($0.done, $0.name) < ($1.done, $1.name) }) {
            out.append(.init(area: "habits", title: rare.name, reason: "\(rare.done) of \(rare.due) days. Other days may suit it better"))
        }
        return Array(out.prefix(2))
    }

    // MARK: Words

    static func duration(_ minutes: Double) -> String {
        let m = Int(safe: minutes.rounded())
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    private static func fives(_ minutes: Double) -> Int { Int(safe: (minutes / 5).rounded()) * 5 }
    private static func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
    private static func whole(_ v: Double) -> String { grouped(Int(safe: v.rounded())) }
    /// Estimates: the last digit would only pretend to be known.
    private static func tens(_ v: Double) -> String { grouped(Int(safe: (v / 10).rounded()) * 10) }
    static func rupees(_ v: Double) -> String { "₹" + grouped(Int(safe: v.rounded())) }
    private static func grouped(_ n: Int) -> String { n.formatted(.number.locale(Locale(identifier: "en_IN"))) }

    private static func weekday(_ d: Date, _ s: Span, wide: Bool = false) -> String {
        var style = Date.FormatStyle(locale: s.locale).weekday(wide ? .wide : .abbreviated)
        style.timeZone = s.calendar.timeZone
        return d.formatted(style)
    }
}

// MARK: - Sleep

enum SleepLogic {
    /// Hours asleep for each night, by the day you woke up on. A watch and a phone both write one
    /// night, so what overlaps counts once; a night of less than two hours is a watch left on the table.
    static func nights(_ asleep: [(start: Date, end: Date)], calendar: Calendar = .current) -> WeekLook.Nights {
        var byDay: [Date: [(Date, Date)]] = [:]
        for s in asleep where s.end > s.start && s.end.timeIntervalSince(s.start) < 86400 {
            // From six in the evening on it is the next day's night.
            let day = calendar.startOfDay(for: s.start.addingTimeInterval(6 * 3600))
            byDay[day, default: []].append((s.start, s.end))
        }
        var out: WeekLook.Nights = [:]
        for (day, parts) in byDay {
            var total: TimeInterval = 0, open: (Date, Date)?
            for p in parts.sorted(by: { $0.0 < $1.0 }) {
                if let o = open, p.0 <= o.1 {
                    open = (o.0, max(o.1, p.1))
                } else {
                    if let o = open { total += o.1.timeIntervalSince(o.0) }
                    open = p
                }
            }
            if let o = open { total += o.1.timeIntervalSince(o.0) }
            if total >= 2 * 3600 { out[day] = total / 3600 }
        }
        return out
    }
}
