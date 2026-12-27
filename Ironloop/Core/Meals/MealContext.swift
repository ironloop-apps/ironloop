import Foundation
import SwiftData

/// What Claude gets to know when it helps you choose or plan: recent and planned meals, your
/// targets, recipes, kitchen stock, allergies and conditions from the Emergency card, and
/// current medicines (some don't go with some foods).
@MainActor
enum MealContext {
    static func build(_ context: ModelContext, places: [MealLogic.Place]? = nil, now: Date = .now) -> [String: Any] {
        func all<T: PersistentModel>(_ d: FetchDescriptor<T>) -> [T] { (try? context.fetch(d)) ?? [] }
        let cal = Calendar.current
        let from = cal.date(byAdding: .day, value: -10, to: cal.startOfDay(for: now)) ?? now
        let meals = all(FetchDescriptor<Meal>(predicate: #Predicate { $0.date >= from }, sortBy: [SortDescriptor(\.date)])).map(\.facts)
        let today = MealLogic.on(now, meals)
        let stock = all(FetchDescriptor<CabinetItem>()).filter { $0.kind == .home && $0.quantity > 0 && ($0.expiry.map { $0 >= cal.startOfDay(for: now) } ?? true) }
        let total = MealLogic.totals(today)

        func line(_ m: MealFacts) -> String {
            let n = MealLogic.line(m.nutrition)
            return "\(AskStamp.day(m.date)) \(m.slot.rawValue): \(m.title)" + (n.isEmpty ? "" : " (\(n))")
        }

        var out: [String: Any] = [
            "now": AskStamp.time(now),
            "weekday": now.formatted(.dateTime.weekday(.wide)),
            "eaten_today": today.filter(\.eaten).map(line),
            "recent_meals": meals.filter { $0.eaten && !cal.isDate($0.date, inSameDayAs: now) }.suffix(40).map(line),
            "already_planned": meals.filter { !$0.eaten && $0.date > now }.prefix(40).map(line),
            "recipes": all(FetchDescriptor<Recipe>(sortBy: [SortDescriptor(\.title)])).prefix(80).map { r -> [String: Any] in
                var d: [String: Any] = ["id": r.id.uuidString, "title": r.title, "favourite": r.favourite]
                if let m = r.minutes { d["minutes"] = m }
                if !r.ahead.isEmpty { d["ahead"] = r.ahead }
                d["main_ingredients"] = r.ingredients.prefix(8).map(\.name)
                return d
            },
            "kitchen_stock": stock.prefix(120).map(\.name),
            // Worth using up first; anything already past its date is left out.
            "use_up_soon": stock.filter { $0.expiry.map { $0 >= cal.startOfDay(for: now) && $0 < now.addingTimeInterval(10 * 86400) } ?? false }
                .map { "\($0.name), by \(AskStamp.day($0.expiry ?? now))" },
        ]
        var totals: [String: Any] = [:]
        if let k = total.kcal { totals["kcal"] = Int(safe: k.rounded()) }
        if let p = total.protein { totals["protein_g"] = Int(safe: p.rounded()) }
        out["today_so_far"] = totals

        if let p = all(FetchDescriptor<MealProfile>()).first {
            out["diet"] = p.diet
            out["dislikes"] = p.dislikes
            out["people"] = p.people
            out["kitchen"] = p.kitchenRaw
            out["kitchen_notes"] = String(p.kitchenNotes.prefix(500))
            var t: [String: Any] = [:]
            if let k = p.kcalTarget { t["kcal"] = k }
            if let g = p.proteinTarget { t["protein_g"] = g }
            out["daily_targets"] = t
        }
        if let card = EmergencyInfo.merged(all(FetchDescriptor<EmergencyInfo>())) {
            out["allergies"] = card.allergies
            out["conditions"] = card.conditions
        }
        out["medicines"] = all(FetchDescriptor<Medication>(predicate: #Predicate { $0.isActive })).map(\.name)
        if let s = all(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.startedAt >= from })).filter({ $0.isFinished && cal.isDate($0.startedAt, inSameDayAs: now) }).first {
            out["workout_today"] = s.title
        }
        if let places { out["slots"] = places.map { ["date": AskStamp.day($0.day), "slot": $0.slot.rawValue] } }
        return out
    }
}

/// Saving and changing meals, shared by the screens and Siri.
@MainActor
enum MealActions {
    /// Marks a planned meal eaten: today at the current time when it's being had now.
    static func markEaten(_ meal: Meal, context: ModelContext, now: Date = .now) {
        meal.eaten = true
        if Calendar.current.isDate(meal.date, inSameDayAs: now), meal.date > now { meal.date = now }
        if let id = meal.recipeID, let r = try? context.fetch(FetchDescriptor<Recipe>(predicate: #Predicate { $0.id == id })).first {
            // Cook mode counts it too; only once a day.
            if r.lastCooked.map({ !Calendar.current.isDate($0, inSameDayAs: now) }) ?? true {
                r.timesCooked += 1
                r.lastCooked = now
            }
        }
        try? context.save()
    }

    /// Back to how it was planned.
    static func markNotEaten(_ meal: Meal, planned: Date, context: ModelContext) {
        meal.eaten = false
        meal.date = planned
        try? context.save()
    }

    static func meal(from read: ServerAPI.MealRead, slot: MealSlot, date: Date) -> Meal {
        let m = Meal(title: read.title, slot: slot, date: date)
        m.items = read.items.map {
            let n = MealNutrition.read(kcal: $0.kcal, protein: $0.protein_g, carbs: $0.carbs_g, fat: $0.fat_g)
            return MealItem(name: $0.name, amount: $0.amount, kcal: n.kcal, protein: n.protein, carbs: n.carbs, fat: n.fat)
        }
        m.nutrition = .of(m.items)
        m.assumed = read.assumed
        return m
    }

    /// A drafted meal as a planned one; nil when it isn't for one of the places asked for.
    static func meal(from p: ServerAPI.PlannedMeal, places: [MealLogic.Place], people: Int, recipes: [Recipe]) -> Meal? {
        guard let slot = MealSlot(rawValue: p.slot), let day = AskStamp.parse(day: p.date),
              places.contains(where: { $0.slot == slot && Calendar.current.isDate($0.day, inSameDayAs: day) }) else { return nil }
        let m = Meal(title: p.title, slot: slot, date: MealLogic.time(slot: slot, day: day), eaten: false)
        m.nutrition = .read(kcal: p.kcal, protein: p.protein_g)
        m.notes = [p.ahead ?? "", p.note, p.caution].filter { !$0.isEmpty }.joined(separator: "\n")
        m.servings = max(1, people)
        let recipe = recipes.first { $0.id.uuidString.caseInsensitiveCompare(p.recipe_id) == .orderedSame }
        m.recipeID = recipe?.id
        m.minutes = recipe?.minutes ?? p.minutes
        m.ingredients = p.ingredients.map { MealIngredient(name: $0.name, quantity: $0.quantity, unit: $0.unit) }
        return m
    }

    /// The recipe takes another time now: so do the meals still planned with it.
    static func retime(_ recipe: Recipe, context: ModelContext) {
        guard let minutes = recipe.minutes else { return }
        let id: UUID? = recipe.id
        for m in (try? context.fetch(FetchDescriptor<Meal>(predicate: #Predicate { $0.recipeID == id && !$0.eaten }))) ?? [] where m.minutes != minutes {
            m.minutes = minutes
        }
    }

    /// What Claude wrote or read, put into a recipe.
    static func fill(_ recipe: Recipe, from r: ServerAPI.RecipeScan) {
        recipe.minutes = r.minutes
        recipe.activeMinutes = r.active_minutes
        recipe.ahead = r.ahead ?? ""
        recipe.ingredients = r.ingredients
        recipe.steps = r.steps
    }

    static func shopping(for meals: [Meal], context: ModelContext) -> [MealLogic.ShopLine] {
        let recipes = ((try? context.fetch(FetchDescriptor<Recipe>())) ?? [])
            .map { MealLogic.RecipeInfo(id: $0.id, servings: $0.servings, ingredients: $0.ingredients) }
        let stock = ((try? context.fetch(FetchDescriptor<CabinetItem>())) ?? []).filter { $0.kind == .home && $0.quantity > 0 }.map(\.name)
        let listed = ((try? context.fetch(FetchDescriptor<CaptureItem>(predicate: #Predicate { !$0.done }))) ?? [])
            .filter { ShoppingLogic.isShopping($0.text, onShoppingList: $0.bucketRaw == Shopping.listKey) }.map(\.text)
        return MealLogic.shopping(meals.map(\.facts), recipes: recipes, stock: stock, listed: listed)
    }
}
