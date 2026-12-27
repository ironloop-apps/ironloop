import Foundation
import SwiftData

/// A meal you had, or plan to have (`eaten` is false until you say so).
@Model
final class Meal {
    var id: UUID = UUID()
    var date: Date = Date()
    var slotRaw: String = MealSlot.lunch.rawValue
    var title: String = ""
    var eaten: Bool = true
    var itemsData: Data = Data()
    /// Totals for the meal, estimated unless you typed them. nil = unknown.
    var kcal: Double?
    var protein: Double?
    var carbs: Double?
    var fat: Double?
    /// The biggest guess behind the numbers, in Claude's words.
    var assumed: String = ""
    var notes: String = ""
    var recipeID: UUID?
    var servings: Int = 1
    /// What to buy, for planned meals without a recipe.
    var ingredientsData: Data = Data()
    /// Until it is on the table, as Claude reckons. A linked recipe knows better.
    var minutes: Int?
    var createdAt: Date = Date()

    init(title: String, slot: MealSlot, date: Date, eaten: Bool = true) {
        self.title = title
        self.slotRaw = slot.rawValue
        self.date = date
        self.eaten = eaten
    }

    var slot: MealSlot {
        get { MealSlot(rawValue: slotRaw) ?? .lunch }
        set { slotRaw = newValue.rawValue }
    }

    var items: [MealItem] {
        get { itemsData.isEmpty ? [] : (try? JSONDecoder().decode([MealItem].self, from: itemsData)) ?? [] }
        set { itemsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var ingredients: [MealIngredient] {
        get { ingredientsData.isEmpty ? [] : (try? JSONDecoder().decode([MealIngredient].self, from: ingredientsData)) ?? [] }
        set { ingredientsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var nutrition: MealNutrition {
        get { MealNutrition(kcal: kcal, protein: protein, carbs: carbs, fat: fat) }
        set { kcal = newValue.kcal; protein = newValue.protein; carbs = newValue.carbs; fat = newValue.fat }
    }

    var facts: MealFacts {
        MealFacts(id: id, date: date, slot: slot, title: title, eaten: eaten, nutrition: nutrition,
                  recipeID: recipeID, servings: servings, ingredients: ingredients)
    }

    /// The same food again, on another day.
    func copy(slot: MealSlot, date: Date, eaten: Bool) -> Meal {
        let m = Meal(title: title, slot: slot, date: date, eaten: eaten)
        m.itemsData = itemsData
        m.nutrition = nutrition
        m.assumed = assumed
        m.recipeID = recipeID
        m.servings = servings
        m.ingredientsData = ingredientsData
        m.minutes = minutes
        return m
    }
}

/// How you eat: used for suggestions and plans. One record, synced like everything else.
@Model
final class MealProfile {
    var id: UUID = UUID()
    /// "Vegetarian, eggs are fine"
    var diet: String = ""
    var dislikes: String = ""
    var people: Int = 1
    var kcalTarget: Int?
    var proteinTarget: Int?
    /// Slots to plan for; empty = lunch and dinner.
    var planSlotsRaw: [String] = []
    /// What there is to cook with, by its name in `Kitchen.choices`.
    var kitchenRaw: [String] = []
    /// "A small oven, half an hour at most on weekdays"
    var kitchenNotes: String = ""
    var updatedAt: Date = Date()

    init() {}

    /// The one record, made the first time something is saved to it.
    static func current(_ context: ModelContext) -> MealProfile {
        if let p = try? context.fetch(FetchDescriptor<MealProfile>()).first { return p }
        let p = MealProfile()
        context.insert(p)
        return p
    }

    /// Takes over what the other device's copy has and this one doesn't.
    func absorb(_ other: MealProfile) {
        diet = SyncLogic.filled(diet, other.diet)
        dislikes = SyncLogic.filled(dislikes, other.dislikes)
        if people == 1 { people = other.people }
        kcalTarget = kcalTarget ?? other.kcalTarget
        proteinTarget = proteinTarget ?? other.proteinTarget
        if planSlotsRaw.isEmpty { planSlotsRaw = other.planSlotsRaw }
        if kitchenRaw.isEmpty { kitchenRaw = other.kitchenRaw }
        kitchenNotes = SyncLogic.filled(kitchenNotes, other.kitchenNotes)
    }

    var planSlots: [MealSlot] {
        get {
            let s = MealSlot.allCases.filter { planSlotsRaw.contains($0.rawValue) }
            return s.isEmpty ? [.lunch, .dinner] : s
        }
        set { planSlotsRaw = newValue.sorted { $0.order < $1.order }.map(\.rawValue) }
    }
}
