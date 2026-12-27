import Foundation

enum MealSlot: String, CaseIterable, Identifiable, Codable {
    case breakfast, lunch, snack, dinner

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .breakfast: "sunrise.fill"
        case .lunch: "sun.max.fill"
        case .snack: "cup.and.saucer.fill"
        case .dinner: "moon.stars.fill"
        }
    }

    /// Usual time, used when a meal is planned rather than logged as it happens.
    var hour: Int {
        switch self {
        case .breakfast: 9
        case .lunch: 13
        case .snack: 17
        case .dinner: 20
        }
    }

    var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    /// The meal it most likely is at this time of day.
    static func at(_ date: Date, calendar: Calendar = .current) -> MealSlot {
        switch calendar.component(.hour, from: date) {
        case 4..<11: .breakfast
        case 11..<16: .lunch
        case 16..<19: .snack
        default: .dinner
        }
    }

    /// 11:00–12:00 is Breakfast when today has none yet; otherwise follows the clock.
    static func at(_ date: Date, hasBreakfast: Bool, calendar: Calendar = .current) -> MealSlot {
        if !hasBreakfast, calendar.component(.hour, from: date) == 11 { return .breakfast }
        return at(date, calendar: calendar)
    }
}

/// One food within a meal. Numbers are for the whole amount eaten; nil means unknown.
struct MealItem: Codable, Hashable {
    var name: String
    var amount: String = ""
    var kcal: Double?
    var protein: Double?
    var carbs: Double?
    var fat: Double?
}

/// Something a planned meal needs that isn't from a saved recipe.
struct MealIngredient: Codable, Hashable {
    var name: String
    var quantity: Double?
    var unit: String = ""
}

struct MealNutrition: Equatable {
    var kcal: Double?
    var protein: Double?
    var carbs: Double?
    var fat: Double?

    /// As the server gave them, without what no plate holds.
    static func read(kcal: Double?, protein: Double?, carbs: Double? = nil, fat: Double? = nil) -> MealNutrition {
        MealNutrition(kcal: SafeNumber.sane(kcal, in: 0...20_000), protein: SafeNumber.sane(protein, in: 0...2000),
                      carbs: SafeNumber.sane(carbs, in: 0...5000), fat: SafeNumber.sane(fat, in: 0...2000))
    }

    /// Adds up what's known. A total is nil only when nothing in it is known.
    static func sum(_ parts: [MealNutrition]) -> MealNutrition {
        func add(_ key: (MealNutrition) -> Double?) -> Double? {
            let known = parts.compactMap(key)
            return known.isEmpty ? nil : known.reduce(0, +)
        }
        return MealNutrition(kcal: add(\.kcal), protein: add(\.protein), carbs: add(\.carbs), fat: add(\.fat))
    }

    /// Half a portion, a double one.
    func scaled(_ f: Double) -> MealNutrition {
        MealNutrition(kcal: kcal.map { $0 * f }, protein: protein.map { $0 * f }, carbs: carbs.map { $0 * f }, fat: fat.map { $0 * f })
    }

    static func of(_ items: [MealItem]) -> MealNutrition {
        sum(items.map { MealNutrition(kcal: $0.kcal, protein: $0.protein, carbs: $0.carbs, fat: $0.fat) })
    }
}

/// A plain copy of a stored meal, so everything below can be tested without a database.
struct MealFacts: Equatable, Identifiable {
    var id: UUID = UUID()
    var date: Date
    var slot: MealSlot
    var title: String
    var eaten: Bool = true
    var nutrition = MealNutrition()
    var recipeID: UUID?
    var servings: Int = 1
    var ingredients: [MealIngredient] = []
}

/// What you cook with. Suggestions, plans and recipes use only that.
enum Kitchen {
    static let choices: [(name: String, symbol: String)] = [
        ("Gas stove", "flame"), ("Induction hob", "bolt"), ("Pressure cooker", "gauge.with.dots.needle.67percent"),
        ("Instant Pot", "timer"), ("Air fryer", "fan"), ("Oven or OTG", "oven"), ("Microwave", "microwave"),
        ("Rice cooker", "cooktop"), ("Mixer grinder", "tornado"), ("Grill or tandoor", "flame.circle"), ("Sandwich maker", "square.split.diagonal"),
    ]

    /// In the order they are shown, whatever order they were tapped in.
    static func sorted(_ picked: Set<String>) -> [String] {
        let known = choices.map(\.name)
        return known.filter(picked.contains) + others(than: picked)
    }

    /// Those of `picked` this version doesn't know.
    static func others(than picked: Set<String>) -> [String] { picked.subtracting(choices.map(\.name)).sorted() }

    static func line(_ picked: [String], notes: String) -> String {
        let all = picked + (picked.isEmpty && !notes.isEmpty ? [notes] : [])
        return all.isEmpty ? "Gas, induction, Instant Pot: say what you have" : all.joined(separator: ", ")
    }
}

enum MealLogic {
    /// "35 min · about 480 kcal · 23 g protein"
    static func line(minutes: Int?, _ n: MealNutrition) -> String {
        [RecipeLogic.duration(minutes), line(n)].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: Days

    static func day(_ date: Date, calendar: Calendar = .current) -> Date { calendar.startOfDay(for: date) }

    /// Tomorrow or later: can't have been eaten yet.
    static func isAfterToday(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> Bool {
        date > now && !calendar.isDate(date, inSameDayAs: now)
    }

    static func on(_ day: Date, _ meals: [MealFacts], calendar: Calendar = .current) -> [MealFacts] {
        meals.filter { calendar.isDate($0.date, inSameDayAs: day) }
            .sorted { ($0.slot.order, $0.date) < ($1.slot.order, $1.date) }
    }

    /// Default slot when tapping "Log a meal" / "Plan a meal" on `day`.
    static func defaultSlot(day: Date, meals: [MealFacts], now: Date = .now, calendar: Calendar = .current) -> MealSlot {
        guard calendar.isDate(day, inSameDayAs: now) else { return .dinner }
        let hasBreakfast = meals.contains { $0.slot == .breakfast && calendar.isDate($0.date, inSameDayAs: now) }
        return MealSlot.at(now, hasBreakfast: hasBreakfast, calendar: calendar)
    }

    /// Seven days starting on the calendar's first weekday, containing `date`.
    static func week(of date: Date, calendar: Calendar = .current) -> [Date] {
        let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    /// When a meal happened or will: now for something logged today in its usual hours,
    /// otherwise the slot's usual time on that day.
    static func time(slot: MealSlot, day: Date, now: Date = .now, calendar: Calendar = .current) -> Date {
        if calendar.isDate(day, inSameDayAs: now), MealSlot.at(now, calendar: calendar) == slot { return now }
        let start = calendar.startOfDay(for: day)
        return calendar.date(bySettingHour: slot.hour, minute: 0, second: 0, of: start) ?? start
    }

    /// When a meal logged as eaten was, once its words turn out to name another meal: worked out
    /// from when it was written down (`created`), on the day it was put on. Never later than that:
    /// "pasta for dinner" typed at nine in the morning was not eaten tonight.
    static func adoptedTime(slot: MealSlot, date: Date, created: Date, calendar: Calendar = .current) -> Date {
        min(time(slot: slot, day: date, now: created, calendar: calendar), max(created, date))
    }

    /// Whether an answer may still move a meal to the slot it names: only while its slot and time are
    /// the ones it was logged with. Moved by hand meanwhile, or not known: it stays put.
    static func mayMove(slot: MealSlot, date: Date, loggedSlot: MealSlot?, loggedDate: Date?) -> Bool {
        guard let loggedSlot, let loggedDate else { return false }
        return slot == loggedSlot && abs(date.timeIntervalSince(loggedDate)) < 1
    }

    /// When a new entry is for, and whether it could be either: today, ahead of the meal's usual
    /// time. Dinner at half past six is most likely the one you just had; at noon it is a plan.
    static func intent(slot: MealSlot, day: Date, now: Date = .now, calendar: Calendar = .current) -> (planned: Bool, unsure: Bool) {
        let at = time(slot: slot, day: day, now: now, calendar: calendar)
        guard at > now.addingTimeInterval(60) else { return (false, false) }
        guard calendar.isDate(at, inSameDayAs: now) else { return (true, false) }
        return (at.timeIntervalSince(now) > 2.5 * 3600, true)
    }

    /// Only what was eaten counts towards a day.
    static func totals(_ meals: [MealFacts]) -> MealNutrition {
        .sum(meals.filter(\.eaten).map(\.nutrition))
    }

    /// A planned meal whose time has passed and was never marked either way.
    static func isUnanswered(_ m: MealFacts, now: Date = .now) -> Bool {
        !m.eaten && m.date.addingTimeInterval(3600) < now
    }

    // MARK: Repeats and trends

    static func key(_ title: String) -> String {
        title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    struct Repeat: Equatable, Identifiable {
        var latest: MealFacts
        var count: Int
        var id: UUID { latest.id }
    }

    /// Meals worth offering again for this slot: what you have often and lately, newest copy of each.
    static func repeats(_ meals: [MealFacts], slot: MealSlot, now: Date = .now, limit: Int = 8) -> [Repeat] {
        let recent = meals.filter { $0.eaten && $0.slot == slot && $0.date <= now && now.timeIntervalSince($0.date) < 90 * 86400 }
        let groups = Dictionary(grouping: recent) { key($0.title) }.filter { !$0.key.isEmpty }
        let scored = groups.values.map { g -> (Repeat, Double) in
            let latest = g.max { $0.date < $1.date }!
            // Each time counts, halving every three weeks.
            let score = g.reduce(0.0) { $0 + pow(0.5, now.timeIntervalSince($1.date) / (21 * 86400)) }
            return (Repeat(latest: latest, count: g.count), score)
        }
        return scored.sorted { ($0.1, $0.0.latest.date) > ($1.1, $1.0.latest.date) }.prefix(limit).map(\.0)
    }

    /// Most eaten over a period, ignoring one-offs.
    static func favourites(_ meals: [MealFacts], since: Date, limit: Int = 5) -> [Repeat] {
        Dictionary(grouping: meals.filter { $0.eaten && $0.date >= since }) { key($0.title) }
            .filter { !$0.key.isEmpty && $0.value.count > 1 }
            .values.map { g in Repeat(latest: g.max { $0.date < $1.date }!, count: g.count) }
            .sorted { ($0.count, $0.latest.date) > ($1.count, $1.latest.date) }
            .prefix(limit).map { $0 }
    }

    struct DayTotal: Equatable, Identifiable {
        var day: Date
        var nutrition: MealNutrition
        var meals: Int
        var id: Date { day }
    }

    /// One entry per day that has something logged. Empty days are left out rather than shown as
    /// zero, because "not logged" isn't "didn't eat".
    static func daily(_ meals: [MealFacts], days: Int, now: Date = .now, calendar: Calendar = .current) -> [DayTotal] {
        guard let from = calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: now)) else { return [] }
        let eaten = meals.filter { $0.eaten && $0.date >= from && $0.date <= now }
        return Dictionary(grouping: eaten) { calendar.startOfDay(for: $0.date) }
            .map { DayTotal(day: $0.key, nutrition: totals($0.value), meals: $0.value.count) }
            .sorted { $0.day < $1.day }
    }

    /// Average over days with at least two meals logged; a day with only a coffee would drag it down.
    static func average(_ days: [DayTotal], _ key: (MealNutrition) -> Double?) -> Double? {
        let v = days.filter { $0.meals >= 2 }.compactMap { key($0.nutrition) }
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }

    // MARK: Planning

    struct Place: Hashable, Identifiable {
        var day: Date
        var slot: MealSlot
        var id: String { "\(day.timeIntervalSince1970)|\(slot.rawValue)" }
    }

    /// The days a plan or its shopping is about. Weeks begun on a Sunday go on to the next one: that
    /// is the rest of today, and all of the week you are planning.
    static func days(_ count: Int, from start: Date, calendar: Calendar = .current) -> [Date] {
        let first = calendar.startOfDay(for: start)
        let more = count % 7 == 0 && calendar.component(.weekday, from: first) == 1 ? 1 : 0
        return (0..<(count + more)).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }

    /// Slots with nothing planned or eaten, from now on.
    static func empty(days: [Date], slots: [MealSlot], meals: [MealFacts], now: Date = .now, calendar: Calendar = .current) -> [Place] {
        days.flatMap { d -> [Place] in
            slots.compactMap { s -> Place? in
                let at = calendar.date(bySettingHour: s.hour, minute: 0, second: 0, of: d) ?? d
                guard at > now, !meals.contains(where: { $0.slot == s && calendar.isDate($0.date, inSameDayAs: d) }) else { return nil }
                return Place(day: calendar.startOfDay(for: d), slot: s)
            }
        }
    }

    /// One thing to buy, with what it's for.
    struct ShopLine: Equatable, Identifiable {
        var name: String
        /// "2 cup", or "1 cup + 200 g" when units don't add up; empty when no amount is known.
        var amount: String
        var meals: [String]
        var id: String { MealLogic.key(name) }

        /// "Paneer (400 g)". Spoons and cups aren't how anything is sold, so those are left off.
        var entry: String {
            let kitchen = ["tsp", "tbsp", "cup", "cups", "teaspoon", "teaspoons", "tablespoon", "tablespoons", "pinch", "pinches", "sprig", "sprigs"]
            let words = amount.lowercased().split { !$0.isLetter }.map(String.init)
            return amount.isEmpty || words.contains(where: kitchen.contains) ? name : "\(name) (\(amount))"
        }
    }

    struct RecipeInfo {
        var id: UUID
        var servings: Int
        var ingredients: [RecipeIngredient]
    }

    /// Everything the planned meals need that isn't at home or already on the shopping list.
    static func shopping(_ planned: [MealFacts], recipes: [RecipeInfo], stock: [String], listed: [String]) -> [ShopLine] {
        struct Need { var name: String; var amounts: [(String, Double)]; var meals: [String] }
        var needs: [String: Need] = [:]
        var order: [String] = []
        func add(_ name: String, _ quantity: Double?, _ unit: String, _ meal: String) {
            let n = name.trimmingCharacters(in: .whitespaces)
            // "tomato" and "tomatoes" are one line.
            let k = key(n).split(separator: " ").map { NameMatch.forms(String($0)).min { ($0.count, $0) < ($1.count, $1) }! }.joined(separator: " ")
            guard !k.isEmpty, !RecipeLogic.staples.contains(n.lowercased()) else { return }
            if needs[k] == nil { needs[k] = Need(name: n, amounts: [], meals: []); order.append(k) }
            if let quantity, quantity > 0 {
                var u = unit.trimmingCharacters(in: .whitespaces).lowercased()
                // "2 pcs onions" and "2 onions" are the same amount.
                if ["pc", "pcs", "piece", "pieces", "nos", "whole", "unit", "units"].contains(u) { u = "" }
                if let i = needs[k]!.amounts.firstIndex(where: { $0.0 == u }) { needs[k]!.amounts[i].1 += quantity } else { needs[k]!.amounts.append((u, quantity)) }
            }
            if !needs[k]!.meals.contains(meal) { needs[k]!.meals.append(meal) }
        }
        for m in planned where !m.eaten {
            if let r = recipes.first(where: { $0.id == m.recipeID }) {
                for i in r.ingredients {
                    add(i.name, RecipeLogic.scaled(i.quantity, from: r.servings, to: max(1, m.servings)), i.unit, m.title)
                }
            } else {
                for i in m.ingredients { add(i.name, i.quantity, i.unit, m.title) }
            }
        }
        return order.compactMap { k in
            let n = needs[k]!
            if stock.contains(where: { RecipeLogic.matches(ingredient: n.name, item: $0) }) { return nil }
            if ShoppingLogic.alreadyListed(n.name, in: listed) { return nil }
            let amount = n.amounts.map { u, q in
                let f = RecipeLogic.fraction(q)
                return u.isEmpty ? f : "\(f) \(RecipeLogic.unit(u, for: q))"
            }.joined(separator: " + ")
            return ShopLine(name: n.name, amount: amount, meals: n.meals)
        }
    }

    // MARK: Text

    static func number(_ v: Double?) -> String { v.map { String(Int(safe: $0.rounded())) } ?? "–" }

    /// "about 520 kcal · 18 g protein", or whichever is known.
    static func line(_ n: MealNutrition) -> String {
        var parts: [String] = []
        if let k = n.kcal { parts.append("\(number(k)) kcal") }
        if let p = n.protein { parts.append("\(number(p)) g protein") }
        return parts.isEmpty ? "" : "about " + parts.joined(separator: " · ")
    }

    /// The Home tile's status.
    static func tile(_ meals: [MealFacts], now: Date = .now, calendar: Calendar = .current) -> String {
        let today = on(now, meals, calendar: calendar)
        if let next = today.first(where: { !$0.eaten && !isUnanswered($0, now: now) }) { return "\(next.slot.title): \(next.title)" }
        let eaten = today.filter(\.eaten)
        if eaten.isEmpty { return meals.isEmpty ? "Log what you eat" : "Nothing logged today" }
        let count = "\(eaten.count) meal\(eaten.count == 1 ? "" : "s") today"
        guard let k = totals(today).kcal else { return count }
        return "\(count) · \(number(k)) kcal"
    }
}

// MARK: - Breakdowns

/// One of the numbers a meal carries.
enum Nutrient: String, CaseIterable, Identifiable {
    case kcal, protein, carbs, fat

    var id: String { rawValue }
    var title: String {
        switch self {
        case .kcal: "Calories"
        case .protein: "Protein"
        case .carbs: "Carbs"
        case .fat: "Fat"
        }
    }
    var unit: String { self == .kcal ? "kcal" : "g" }

    func of(_ n: MealNutrition) -> Double? {
        switch self {
        case .kcal: n.kcal
        case .protein: n.protein
        case .carbs: n.carbs
        case .fat: n.fat
        }
    }

    func of(_ i: MealItem) -> Double? {
        switch self {
        case .kcal: i.kcal
        case .protein: i.protein
        case .carbs: i.carbs
        case .fat: i.fat
        }
    }

    func text(_ v: Double?) -> String { v.map { "\(MealLogic.number($0)) \(unit)" } ?? "–" }
}

/// A meal with its foods, for breakdowns.
struct MealParts: Equatable {
    var facts: MealFacts
    var items: [MealItem]
}

extension MealLogic {
    /// Where a day's total came from: each eaten meal, and inside it each food. A meal's own
    /// number is its total; when you edited or scaled it and the foods no longer add up, the
    /// difference shows as "Adjusted by you" instead of being spread over the foods.
    static func breakdown(_ n: Nutrient, meals: [MealParts], title: String) -> Breakdown {
        let eaten = meals.filter(\.facts.eaten)
            .sorted { ($0.facts.slot.order, $0.facts.date) < ($1.facts.slot.order, $1.facts.date) }
        let total = MealNutrition.sum(eaten.map(\.facts.nutrition))
        var sections: [Breakdown.Section] = []
        var noEstimate = 0
        for m in eaten {
            let v = n.of(m.facts.nutrition)
            var s = Breakdown.Section(title: "\(m.facts.slot.title) · \(m.facts.title)", shown: n.text(v))
            s.rows = m.items
                .map { Breakdown.Row(title: $0.name, detail: $0.amount, value: n.of($0), shown: n.text(n.of($0))) }
                .sorted { ($0.value ?? -1) > ($1.value ?? -1) }
            let known = m.items.compactMap { n.of($0) }
            if let v, !known.isEmpty {
                let diff = v - known.reduce(0, +)
                if abs(diff) >= (n == .kcal ? 5 : 1) {
                    s.rows.append(.init(title: "Adjusted by you", detail: "The meal's total differs from its foods",
                                        value: diff, shown: (diff > 0 ? "+" : "−") + n.text(abs(diff)), isAdjustment: true))
                }
            }
            if v == nil {
                noEstimate += 1
                s.detail = "No estimate yet, so it isn't in the total."
            } else if m.items.isEmpty {
                s.detail = "No foods listed: the whole meal was estimated at once."
                s.rows = [.init(title: m.facts.title, value: v, shown: n.text(v))]
            }
            sections.append(s)
        }
        var notes: [String] = []
        let planned = meals.count - eaten.count
        if planned > 0 { notes.append("\(planned) planned meal\(planned == 1 ? " isn't" : "s aren't") counted until marked eaten.") }
        if noEstimate > 0 { notes.append("\(noEstimate) meal\(noEstimate == 1 ? " has" : "s have") no estimate, so the real total is higher.") }
        notes.append("All numbers are estimates.")
        return Breakdown(title: title, total: n.text(n.of(total)), sections: sections, notes: notes)
    }

    /// Where an average came from: each day that counted, and the days left out.
    static func averageBreakdown(_ n: Nutrient, days: [DayTotal], period: Int) -> Breakdown {
        let counted = days.filter { $0.meals >= 2 && n.of($0.nutrition) != nil }
        let avg = average(days, { n.of($0) })
        let rows = counted.sorted { $0.day > $1.day }.map { d in
            Breakdown.Row(title: d.day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)),
                          detail: "\(d.meals) meals", value: n.of(d.nutrition), shown: n.text(n.of(d.nutrition)))
        }
        var notes = ["Average of \(counted.count) day\(counted.count == 1 ? "" : "s") in the last \(period)."]
        let short = days.filter { $0.meals < 2 }.count
        if short > 0 { notes.append("\(short) day\(short == 1 ? "" : "s") with only one meal logged \(short == 1 ? "is" : "are") left out.") }
        notes.append("Days with nothing logged are left out, not counted as zero.")
        return Breakdown(title: "\(n.title) a day", total: n.text(avg),
                         sections: [.init(title: "Days counted", rows: rows)], notes: notes)
    }
}

// MARK: - Apple Health

extension MealLogic {
    /// What Apple Health should get: eaten meals, up to now, with at least one number.
    /// `sent` maps meal id to the fingerprint last saved; a changed fingerprint is saved again
    /// (replacing the old entry), and ids no longer wanted are removed from Health.
    static func healthPlan(_ meals: [MealFacts], sent: [String: String], now: Date = .now) -> (save: [MealFacts], remove: [String]) {
        let wanted = meals.filter { m in
            let n = m.nutrition
            return m.eaten && m.date <= now && (n.kcal != nil || n.protein != nil || n.carbs != nil || n.fat != nil)
        }
        let save = wanted.filter { sent[$0.id.uuidString] != healthFingerprint($0) }
        let keep = Set(wanted.map(\.id.uuidString))
        return (save, sent.keys.filter { !keep.contains($0) }.sorted())
    }

    /// Changes when anything Health shows for the meal changes.
    static func healthFingerprint(_ m: MealFacts) -> String {
        let n = m.nutrition
        let parts = [n.kcal, n.protein, n.carbs, n.fat].map { $0.map { String(format: "%.1f", $0) } ?? "-" }
        return ([m.title, String(Int(m.date.timeIntervalSince1970))] + parts).joined(separator: "|")
    }
}
