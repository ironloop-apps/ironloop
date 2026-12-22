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

enum MealLogic {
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
            let kitchen = ["tsp", "tbsp", "cup", "cups", "teaspoon", "tablespoon", "pinch", "sprig"]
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
                return u.isEmpty ? f : "\(f) \(u)"
            }.joined(separator: " + ")
            return ShopLine(name: n.name, amount: amount, meals: n.meals)
        }
    }

    // MARK: Text

    static func number(_ v: Double?) -> String { v.map { String(Int($0.rounded())) } ?? "–" }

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
