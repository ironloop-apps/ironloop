import Foundation
import SwiftData

struct RecipeIngredient: Codable, Hashable {
    var name: String
    var quantity: Double?
    var unit: String
    var note: String
}

struct RecipeStep: Codable, Hashable {
    var text: String
    /// A timer for this step, when it says to wait a set time.
    var minutes: Int?
}

/// A saved recipe. Ingredients and steps are stored as one encoded blob each, which keeps
/// the model simple and travels in the backup with the rest of the database.
@Model
final class Recipe {
    var id: UUID = UUID()
    var title: String = ""
    var servings: Int = 2
    var minutes: Int?
    var source: String = ""
    var ingredientsData: Data = Data()
    var stepsData: Data = Data()
    var notes: String = ""
    var favourite: Bool = false
    var createdAt: Date = Date()
    var lastCooked: Date?
    var timesCooked: Int = 0

    init(title: String) {
        self.title = title
    }

    var ingredients: [RecipeIngredient] {
        get { (try? JSONDecoder().decode([RecipeIngredient].self, from: ingredientsData)) ?? [] }
        set { ingredientsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var steps: [RecipeStep] {
        get { (try? JSONDecoder().decode([RecipeStep].self, from: stepsData)) ?? [] }
        set { stepsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }
}

enum RecipeLogic {
    /// Quantity for a different number of servings, shown the way a cook would write it.
    static func scaled(_ q: Double?, from base: Int, to servings: Int) -> Double? {
        guard let q, base > 0 else { return q }
        return q * Double(servings) / Double(base)
    }

    static func amount(_ i: RecipeIngredient, base: Int, servings: Int) -> String {
        guard let q = scaled(i.quantity, from: base, to: servings) else { return i.unit }
        let n = fraction(q)
        return i.unit.isEmpty ? n : "\(n) \(i.unit)"
    }

    /// 0.5 → "½", 1.25 → "1¼", 2.0 → "2", 133.33 → "133".
    static func fraction(_ v: Double) -> String {
        if v >= 10 { return String(Int(v.rounded())) }
        let whole = Int(v)
        let rest = v - Double(whole)
        let marks: [(Double, String)] = [(0, ""), (0.25, "¼"), (1.0 / 3, "⅓"), (0.5, "½"), (2.0 / 3, "⅔"), (0.75, "¾"), (1, "")]
        let best = marks.min { abs($0.0 - rest) < abs($1.0 - rest) }!
        if abs(best.0 - rest) > 0.06 {
            return v.formatted(.number.precision(.fractionLength(0...1)))
        }
        if best.0 == 1 { return String(whole + 1) }
        if best.1.isEmpty { return String(whole) }
        return whole == 0 ? best.1 : "\(whole)\(best.1)"
    }

    /// Always to hand, so never "missing".
    static let staples: Set<String> = ["water", "hot water", "warm water", "cold water", "ice", "salt"]

    private static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count > 2 })
    }

    /// True when a cabinet item looks like this ingredient: every word of the ingredient
    /// (ignoring tiny ones) appears in the item's name, e.g. "basmati rice" in "India Gate Basmati Rice 5 kg".
    static func matches(ingredient: String, item: String) -> Bool {
        let need = words(ingredient)
        guard !need.isEmpty else { return false }
        let have = words(item)
        return need.allSatisfy { w in have.contains(w) || have.contains(w + "s") || have.contains(String(w.dropLast())) }
    }

    /// Ingredients you don't seem to have, given the names of home cabinet items in stock.
    static func missing(_ ingredients: [RecipeIngredient], have stock: [String]) -> [RecipeIngredient] {
        ingredients.filter { i in
            let n = i.name.lowercased().trimmingCharacters(in: .whitespaces)
            if staples.contains(n) { return false }
            return !stock.contains { matches(ingredient: n, item: $0) }
        }
    }

    /// Share of ingredients on hand, 0...1, for "what can I make".
    static func coverage(_ ingredients: [RecipeIngredient], have stock: [String]) -> Double {
        guard !ingredients.isEmpty else { return 0 }
        return 1 - Double(missing(ingredients, have: stock).count) / Double(ingredients.count)
    }

    /// Looks like a web link the server can open.
    static func isLink(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: t), let scheme = u.scheme?.lowercased() else { return false }
        return (scheme == "http" || scheme == "https") && u.host != nil
    }
}

extension RecipeLogic {
    private static let units: Set<String> = ["g", "gm", "gms", "kg", "ml", "l", "litre", "liter", "cup", "cups", "tbsp", "tsp",
                                             "tablespoon", "tablespoons", "teaspoon", "teaspoons", "pinch", "clove", "cloves",
                                             "inch", "piece", "pieces", "can", "cans", "bunch", "handful", "sprig", "sprigs"]

    /// A typed ingredient line: "2 cups basmati rice, washed" → 2, "cups", "basmati rice", "washed".
    /// Fractions like "1/2" and "1 1/2" are understood.
    static func parse(_ line: String) -> RecipeIngredient {
        var rest = line.trimmingCharacters(in: .whitespaces)
        var note = ""
        if let comma = rest.firstIndex(of: ",") {
            note = rest[rest.index(after: comma)...].trimmingCharacters(in: .whitespaces)
            rest = String(rest[..<comma])
        }
        var tokens = rest.split(separator: " ").map(String.init)
        var qty: Double?
        func number(_ t: String) -> Double? {
            let parts = t.split(separator: "/")
            if parts.count == 2, let a = Double(parts[0]), let b = Double(parts[1]), b != 0 { return a / b }
            return Double(t)
        }
        if let first = tokens.first, let n = number(first) {
            qty = n
            tokens.removeFirst()
            if let next = tokens.first, next.contains("/"), let f = number(next) {
                qty = n + f
                tokens.removeFirst()
            }
        }
        var unit = ""
        if qty != nil, let u = tokens.first, units.contains(u.lowercased()), tokens.count > 1 {
            unit = u
            tokens.removeFirst()
        }
        return RecipeIngredient(name: tokens.joined(separator: " "), quantity: qty, unit: unit, note: note)
    }

    /// The other way round, for editing as text.
    static func line(_ i: RecipeIngredient) -> String {
        var parts: [String] = []
        if let q = i.quantity { parts.append(LabLogic.format(q)) }
        if !i.unit.isEmpty { parts.append(i.unit) }
        parts.append(i.name)
        return parts.joined(separator: " ") + (i.note.isEmpty ? "" : ", " + i.note)
    }

    /// "Simmer for 10 minutes" → 10, so typed steps get timers too.
    static func minutes(in step: String) -> Int? {
        let pattern = #/(\d+)\s*(?:-\s*\d+\s*)?(?:min|mins|minute|minutes)\b/#
        guard let m = step.lowercased().firstMatch(of: pattern), let n = Int(m.1), n > 0, n <= 600 else { return nil }
        return n
    }
}
