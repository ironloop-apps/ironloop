import Foundation

/// The same amount in another everyday unit: "200 g" of rice is about 1 cup, "150 g" of onion
/// about 1½ medium, "1 cup" of dal about 200 g. Rough by nature, and nothing is shown for an
/// ingredient that isn't known, rather than a guess.
enum KitchenMeasure {
    private static let cupMl = 240.0, tbspMl = 15.0, tspMl = 5.0

    /// Grams in a 240 ml cup.
    private static let cup: [String: Double] = [
        "rice": 195, "basmati rice": 190, "poha": 80, "quinoa": 170, "oats": 90, "dal": 200, "lentil": 200, "chickpea": 195, "chole": 195,
        "rajma": 185, "kidney bean": 185, "black bean": 185, "moong": 200, "urad": 200, "flour": 120, "atta": 120, "wheat flour": 120,
        "maida": 125, "rice flour": 155, "besan": 95, "gram flour": 95, "corn flour": 125, "cornflour": 125, "cornstarch": 125, "sooji": 165, "suji": 165, "rava": 165,
        "semolina": 165, "breadcrumb": 110, "sugar": 200, "brown sugar": 200, "powdered sugar": 120, "icing sugar": 120, "jaggery": 180, "honey": 340,
        "salt": 290, "cocoa powder": 85, "curd": 245, "yogurt": 245, "yoghurt": 245, "dahi": 245, "greek yogurt": 245, "butter": 227, "ghee": 210,
        "cream": 240, "oil": 218, "peanut butter": 255, "paneer": 150, "tofu": 150, "cheese": 110, "peas": 145, "corn": 150, "peanut": 145,
        "almond": 140, "cashew": 130, "walnut": 110, "raisin": 150, "coconut": 80, "spinach": 30, "palak": 30, "mushroom": 80, "cabbage": 90,
        "bean": 110, "cauliflower": 110, "broccoli": 90, "tomato puree": 245, "tomato paste": 260, "coconut milk": 240, "milk": 245, "milk powder": 120,
        "turmeric powder": 130, "chilli powder": 125, "coriander powder": 90, "cumin powder": 100, "garam masala": 100, "cumin seed": 100, "mustard seed": 170,
        "sesame seed": 145, "ginger garlic paste": 240, "ginger-garlic paste": 240,
    ]

    /// Grams in one, for things you count.
    private static let piece: [String: (grams: Double, one: String, many: String)] = [
        "onion": (110, "medium", "medium"), "tomato": (120, "medium", "medium"), "potato": (150, "medium", "medium"), "carrot": (65, "medium", "medium"),
        "capsicum": (130, "medium", "medium"), "bell pepper": (130, "medium", "medium"), "cucumber": (200, "medium", "medium"),
        "brinjal": (250, "medium", "medium"), "eggplant": (250, "medium", "medium"), "zucchini": (200, "medium", "medium"),
        "sweet potato": (150, "medium", "medium"), "apple": (180, "medium", "medium"), "banana": (120, "medium", "medium"),
        "egg": (50, "egg", "eggs"), "garlic": (4, "clove", "cloves"), "bread": (30, "slice", "slices"),
    ]

    /// Words that make it a different thing: onion powder isn't onion, cooked rice isn't rice.
    private static let changes: Set<String> = ["powder", "paste", "sauce", "stock", "broth", "flour", "milk", "oil", "butter", "chip", "starch", "vinegar", "juice",
                                               "leaf", "leave", "seed", "puree", "noodle", "cooked", "boiled", "leftover", "ketchup", "white", "yolk", "sprout", "crumb",
                                               "spring", "syrup", "water", "bread", "cream", "green", "dried"]

    /// "about 1 cup", or "" when there's nothing useful to say. The ingredient's amount is
    /// for `base` servings.
    static func other(_ i: RecipeIngredient, base: Int, servings: Int) -> String {
        guard let q = RecipeLogic.scaled(i.quantity, from: base, to: servings), q > 0 else { return "" }
        let name = words(i.name)
        let note = Set(words(i.note))
        // "200 g rice, cooked" is about cooked rice, which weighs differently by the cup.
        if !note.isDisjoint(with: ["cooked", "boiled", "leftover"]) { return "" }
        switch i.unit.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". ")) {
        case "g", "gm", "gms", "gram", "grams": return fromGrams(q, name)
        case "kg", "kgs", "kilogram", "kilograms": return fromGrams(q * 1000, name)
        case "ml", "millilitre", "millilitres", "milliliter", "milliliters": return spoons(q)
        case "l", "litre", "litres", "liter", "liters": return spoons(q * 1000)
        case "cup", "cups":
            if let g = find(cup, name) { return "about \(round(g * q)) g" }
            return name.contains("water") || name.contains("stock") || name.contains("broth") ? "about \(round(cupMl * q)) ml" : ""
        default: return ""
        }
    }

    private static func fromGrams(_ g: Double, _ name: [String]) -> String {
        if let p = find(piece, name) {
            let n = (g / p.grams * 2).rounded() / 2
            if n >= 0.5 { return "about \(RecipeLogic.fraction(n)) \(n > 1 ? p.many : p.one)" }
        }
        guard let perCup = find(cup, name) else { return "" }
        return spoons(g / perCup * cupMl)
    }

    /// Cups from a quarter up, then tablespoons, then teaspoons.
    private static func spoons(_ ml: Double) -> String {
        if ml >= cupMl / 4 * 0.95 {
            let n = max(0.25, (ml / cupMl * 4).rounded() / 4)
            return "about \(RecipeLogic.fraction(n)) cup\(n > 1 ? "s" : "")"
        }
        if ml >= tbspMl * 0.9 { return "about \(RecipeLogic.fraction(max(1, (ml / tbspMl * 2).rounded() / 2))) tbsp" }
        let n = (ml / tspMl * 4).rounded() / 4
        return n >= 0.25 ? "about \(RecipeLogic.fraction(n)) tsp" : ""
    }

    private static func round(_ v: Double) -> Int { v >= 100 ? Int(safe: (v / 10).rounded()) * 10 : Int(safe: (v / 5).rounded()) * 5 }

    /// The longest known name inside the ingredient's name, unless what's left over makes it
    /// something else.
    private static func find<T>(_ table: [String: T], _ name: [String]) -> T? {
        let have = Set(name)
        let hit = table.keys.map { ($0, words($0)) }
            .filter { have.isSuperset(of: $0.1) }
            .max { ($0.1.count, $0.0.count, $0.0) < ($1.1.count, $1.0.count, $1.0) }
        guard let hit, have.subtracting(hit.1).isDisjoint(with: changes) else { return nil }
        return table[hit.0]
    }

    /// Lower-case words with plurals trimmed: "Tomatoes" → "tomato".
    private static func words(_ s: String) -> [String] {
        s.lowercased().split { !$0.isLetter }.map { w in
            if w.hasSuffix("oes") { return String(w.dropLast(2)) }
            if w.count > 3, w.hasSuffix("s"), !w.hasSuffix("ss"), !w.hasSuffix("us") { return String(w.dropLast()) }
            return String(w)
        }
    }
}
