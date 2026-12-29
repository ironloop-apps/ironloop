import Foundation

/// Made-up replies for UI tests.
enum MealSamples {
    static let read = ServerAPI.MealRead(
        title: "Poha and chai", slot: "breakfast",
        items: [.init(name: "Poha", amount: "1 plate", kcal: 310, protein_g: 7, carbs_g: 52, fat_g: 9),
                .init(name: "Chai", amount: "1 cup", kcal: 90, protein_g: 2.5, carbs_g: 13, fat_g: 3)],
        assumed: "Assumed a medium plate with little oil.", unreadable: false)

    static let choice = ServerAPI.MealChoice(
        summary: "Go for the paneer wrap: it has the most protein, and you had dosa this morning.",
        picks: [.init(title: "Paneer wrap", why: "Most protein of the three, and it isn't too heavy for the evening.", kcal: 480, protein_g: 23, recipe_id: "", caution: "", minutes: 25, ahead: ""),
                .init(title: "Masala dosa", why: "Fine too, but you already had one today.", kcal: 390, protein_g: 9, recipe_id: "", caution: "Chutneys often contain peanut. Ask first.", minutes: 40, ahead: "Soak the rice and dal 6 hours.")],
        unreadable: false)

    static let alteredPick = ServerAPI.MealPick(title: "Paneer wrap, extra paneer", why: "Double paneer instead of the fries. Ask for no mayo to keep it light.",
                                                kcal: 520, protein_g: 34, recipe_id: "", caution: "", minutes: 30, ahead: "")

    static func altered(title: String, servings: Int, ingredients: [RecipeIngredient], steps: [RecipeStep]) -> ServerAPI.RecipeScan {
        .init(title: title, servings: servings, minutes: 30,
              ingredients: ingredients.dropLast() + [.init(name: "paneer", quantity: 150, unit: "g", note: "cubed")],
              steps: steps + [.init(text: "Stir in the paneer and warm it through.", minutes: 3)], unreadable: false)
    }

    static let recipe = ServerAPI.RecipeScan(
        title: "Vegetable pasta", servings: 2, minutes: 25,
        ingredients: [.init(name: "pasta", quantity: 200, unit: "g", note: ""), .init(name: "capsicum", quantity: 1, unit: "", note: "sliced"),
                      .init(name: "tomatoes", quantity: 4, unit: "", note: "chopped")],
        steps: [.init(text: "Boil the pasta in salted water.", minutes: 10), .init(text: "Cook the tomatoes and capsicum until soft.", minutes: 8),
                .init(text: "Toss together and serve.", minutes: nil)],
        unreadable: false, active_minutes: 15, ahead: "", tips: ["Keep a cup of the pasta water: it makes the sauce cling."])

    static func plan(_ context: [String: Any]) -> ServerAPI.MealPlanDraft {
        let ideas: [(String, Double, Double, [ServerAPI.PlannedMeal.Ingredient])] = [
            ("Chole and rice", 610, 21, [.init(name: "Chickpeas", quantity: 300, unit: "g"), .init(name: "Onions", quantity: 2, unit: "")]),
            ("Vegetable omelette and toast", 430, 24, [.init(name: "Eggs", quantity: 4, unit: "")]),
            ("Palak paneer and roti", 540, 25, [.init(name: "Spinach", quantity: 1, unit: "bunch"), .init(name: "Paneer", quantity: 200, unit: "g")]),
        ]
        let slots = context["slots"] as? [[String: String]] ?? []
        return .init(summary: "Simple dinners, with chickpeas and paneer for protein.", meals: slots.enumerated().map { i, s in
            let d = ideas[i % ideas.count]
            return .init(date: s["date"] ?? "", slot: s["slot"] ?? "", title: d.0, note: i == 0 ? "The Instant Pot does most of it." : "",
                         kcal: d.1, protein_g: d.2, recipe_id: "", caution: "", ingredients: d.3, minutes: i % 3 == 0 ? 70 : 25, ahead: i == 0 ? "Soak the chickpeas 8 hours." : "")
        })
    }

    static func answer(_ entries: [AskEntry]) -> ServerAPI.AskAnswer {
        let bills = entries.filter { $0.area == "dues" }.prefix(2)
        return .init(answer: "Two things are due next. Both are listed below with their dates.", used: bills.map(\.id))
    }

    static func due(_ kind: String) -> ServerAPI.DueScan {
        .init(kind: kind, name: "HDFC Millennia", due_day: 12, date: nil, repeat: "monthly", amount: 14280, notes: "Statement total", unreadable: false)
    }
}
