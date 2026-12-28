import Foundation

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

enum RecipeLogic {
    /// 35 → "35 min", 60 → "1 h", 95 → "1 h 35 min". Nothing for a time nobody knows.
    static func duration(_ minutes: Int?) -> String {
        guard let minutes, minutes > 0 else { return "" }
        let h = minutes / 60, m = minutes % 60
        return [h > 0 ? "\(h) h" : "", m > 0 ? "\(m) min" : ""].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The part you are busy, when that is worth saying.
    static func active(_ active: Int?, of total: Int?) -> String {
        guard let active, let total, active > 0, active < total else { return "" }
        return "\(duration(active)) of it hands-on"
    }

    /// Under a recipe Claude wrote: where it is from, then what is worth knowing.
    static func notes(_ first: String, tips: [String]?) -> String {
        ([first] + (tips ?? []).map { "• " + $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.count > 2 }).joined(separator: "\n")
    }

    /// Quantity for a different number of servings, shown the way a cook would write it.
    static func scaled(_ q: Double?, from base: Int, to servings: Int) -> Double? {
        guard let q, base > 0 else { return q }
        return q * Double(servings) / Double(base)
    }

    static func amount(_ i: RecipeIngredient, base: Int, servings: Int) -> String {
        guard let q = scaled(i.quantity, from: base, to: servings) else { return i.unit }
        let n = fraction(q)
        let u = i.unit.isEmpty ? "" : unit(i.unit, for: q)
        return u.isEmpty ? n : "\(n) \(u)"
    }

    private static let countableUnits: [(singular: String, plural: String)] = [
        ("cup", "cups"), ("tablespoon", "tablespoons"), ("teaspoon", "teaspoons"),
        ("pinch", "pinches"), ("clove", "cloves"), ("inch", "inches"),
        ("piece", "pieces"), ("can", "cans"), ("bunch", "bunches"),
        ("handful", "handfuls"), ("sprig", "sprigs"), ("slice", "slices"),
        ("packet", "packets"), ("pack", "packs"), ("bottle", "bottles"),
        ("stalk", "stalks"), ("leaf", "leaves"), ("litre", "litres"), ("liter", "liters"),
    ]

    /// Picks the singular or plural form of a countable unit for `quantity`.
    static func unit(_ raw: String, for quantity: Double) -> String {
        let lower = raw.lowercased()
        let plural = quantity > 1 && fraction(quantity) != "1"
        for pair in countableUnits where lower == pair.singular || lower == pair.plural {
            let word = plural ? pair.plural : pair.singular
            return raw.first?.isUppercase == true ? word.prefix(1).uppercased() + word.dropFirst() : word
        }
        return raw
    }

    /// 0.5 → "½", 1.25 → "1¼", 2.0 → "2", 133.33 → "133".
    static func fraction(_ v: Double) -> String {
        if v >= 10 { return String(Int(safe: v.rounded())) }
        let whole = Int(safe: v)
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

    /// True when a cabinet item looks like this ingredient: every word of the ingredient
    /// (ignoring tiny ones) appears in the item's name, e.g. "basmati rice" in "India Gate Basmati Rice 5 kg".
    static func matches(ingredient: String, item: String) -> Bool {
        !NameMatch.words(ingredient).isEmpty && NameMatch.covers(item, name: ingredient)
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
    private static let units: Set<String> = ["g", "gm", "gms", "kg", "ml", "l", "litre", "litres", "liter", "liters",
                                             "cup", "cups", "tbsp", "tsp", "tablespoon", "tablespoons", "teaspoon", "teaspoons",
                                             "pinch", "pinches", "clove", "cloves", "inch", "inches", "piece", "pieces",
                                             "can", "cans", "bunch", "bunches", "handful", "handfuls", "sprig", "sprigs",
                                             "slice", "slices", "packet", "packets", "pack", "packs", "bottle", "bottles",
                                             "stalk", "stalks", "leaf", "leaves"]
    private static let marks: [Character: Double] = ["½": 0.5, "¼": 0.25, "¾": 0.75, "⅓": 1.0 / 3, "⅔": 2.0 / 3]

    /// A typed ingredient line: "2 cups basmati rice, washed" → 2, "cups", "basmati rice", "washed".
    /// Fractions like "1/2" and "1 1/2" are understood.
    static func parse(_ line: String) -> RecipeIngredient {
        var rest = line.trimmingCharacters(in: .whitespaces)
        var note = ""
        // The first comma that is not a decimal one: "1,5 cups sugar, sifted".
        let chars = Array(rest)
        let at = chars.indices.first { i in
            chars[i] == "," && !(i > 0 && chars[i - 1].isNumber && i + 1 < chars.count && chars[i + 1].isNumber)
        }
        if let at, let comma = Optional(rest.index(rest.startIndex, offsetBy: at)) {
            note = rest[rest.index(after: comma)...].trimmingCharacters(in: .whitespaces)
            rest = String(rest[..<comma])
        }
        var tokens = rest.split(separator: " ").map(String.init)
        var qty: Double?
        func number(_ t: String) -> Double? {
            // "½", "1½".
            if let last = t.last, let v = marks[last] {
                let head = String(t.dropLast())
                return head.isEmpty ? v : Double(head).map { $0 + v }
            }
            let parts = t.split(separator: "/")
            if parts.count == 2, let a = Double(parts[0]), let b = Double(parts[1]), b != 0 { return a / b }
            // A decimal comma: "1,5".
            let dot = t.split(separator: ",", omittingEmptySubsequences: false)
            if dot.count == 2, dot.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) { return Double(dot[0] + "." + dot[1]) }
            return Double(t)
        }
        if let first = tokens.first, let n = number(first) {
            qty = n
            tokens.removeFirst()
            if let next = tokens.first, next.contains("/") || (next.count == 1 && marks[next.first!] != nil), let f = number(next) {
                qty = n + f
                tokens.removeFirst()
            }
        }
        var unit = ""
        // "1 bottle gourd" is the vegetable, not a bottle of gourd.
        let gourd = ["bottle", "bottles"].contains(tokens.first?.lowercased() ?? "") && tokens.dropFirst().first?.lowercased().hasPrefix("gourd") == true
        if qty != nil, !gourd, let u = tokens.first, units.contains(u.lowercased()), tokens.count > 1 {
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

/// Changing a dish or recipe with Claude: "more protein", "no onion", "I don't have paneer".
enum Alteration {
    static let quick = ["More protein", "Lighter", "Less spicy", "Quicker", "No onion or garlic", "Use what I have"]

    /// Ticked options and typed words as one request, in the order the options are shown.
    static func request(picked: Set<String>, typed: String) -> String {
        (quick.filter(picked.contains) + [typed.trimmingCharacters(in: .whitespacesAndNewlines)])
            .filter { !$0.isEmpty }.joined(separator: ". ")
    }

    /// `current_recipe` in the context holds the recipe itself.
    static func recipePrompt(title: String, servings: Int, request: String) -> String {
        "\(title.prefix(120)). This is a saved recipe, given in full as current_recipe in the context. Rewrite it with this change: \(request.prefix(800)). "
            + "Keep it for \(servings) servings and keep every ingredient, amount and step the change doesn't affect exactly as it is. "
            + "\"Use what I have\" means swapping missing ingredients for ones in the kitchen stock. Change the title only if the dish is no longer the same."
    }

    static func rewritePrompt(dish: String) -> String {
        "\(dish.prefix(200)). Write this recipe again from scratch. The last version, given as previous_version in the context, wasn't right for me: "
            + "write a clearly different way to make the same dish, not the same recipe reworded."
    }

    static func pickPrompt(title: String, why: String, question: String, request: String) -> String {
        "You suggested \"\(title.prefix(120))\" (\(why.prefix(200))) when I asked: \(question.prefix(300)). I want that dish with this change: \(request.prefix(500)). "
            + "Return exactly one pick: the changed dish, titled so the change is clear, with new estimates and the time it takes now. "
            + "In \"why\", say what is different and how to ask for it or make it. If the change isn't possible, say so there and give the closest version."
    }

    struct Change: Hashable {
        enum Kind { case added, removed, amount }
        var kind: Kind
        var name: String
        var detail: String
    }

    /// What's different in the ingredients: new ones, then changed amounts, then ones gone.
    static func changes(from old: [RecipeIngredient], servings oldServings: Int, to new: [RecipeIngredient], servings newServings: Int) -> [Change] {
        func key(_ i: RecipeIngredient) -> String { i.name.trimmingCharacters(in: .whitespaces).lowercased() }
        func text(_ i: RecipeIngredient, _ base: Int) -> String { RecipeLogic.amount(i, base: base, servings: newServings) }
        // The same ingredient can be listed twice (oil for frying, oil for the dressing).
        var left = old
        var added: [Change] = [], amount: [Change] = []
        var unmatched: [RecipeIngredient] = []
        for i in new {
            if let n = left.firstIndex(where: { key($0) == key(i) && text($0, oldServings) == text(i, newServings) }) { left.remove(at: n) } else { unmatched.append(i) }
        }
        for i in unmatched {
            if let n = left.firstIndex(where: { key($0) == key(i) }) {
                let was = text(left[n], oldServings), now = text(i, newServings)
                amount.append(.init(kind: .amount, name: i.name, detail: "\(was.isEmpty ? "to taste" : was) → \(now.isEmpty ? "to taste" : now)"))
                left.remove(at: n)
            } else {
                added.append(.init(kind: .added, name: i.name, detail: text(i, newServings)))
            }
        }
        return added + amount + left.map { .init(kind: .removed, name: $0.name, detail: "") }
    }
}

/// Named per-step cooking timer state and scheduling helpers.
struct CookStepTimer: Codable, Equatable, Identifiable, Hashable {
    var id: String { "\(recipeID.uuidString)#\(stepIndex)" }
    var recipeID: UUID
    var recipeTitle: String
    var stepIndex: Int
    var minutes: Int
    var ends: Date

    var label: String { "Step \(stepIndex + 1)" }
    var notificationTitle: String { "\(label) timer done" }
    var notificationBody: String { recipeTitle }
}

enum CookTimerLogic {
    static let notificationPrefix = "cook-timer-"

    static func notificationID(for timer: CookStepTimer) -> String {
        "\(notificationPrefix)\(timer.id)"
    }

    static func upsert(_ timer: CookStepTimer, in list: [CookStepTimer]) -> [CookStepTimer] {
        var out = list.filter { $0.id != timer.id }
        out.append(timer)
        return out.sorted { ($0.ends, $0.stepIndex) < ($1.ends, $1.stepIndex) }
    }

    static func remove(id: String, from list: [CookStepTimer]) -> [CookStepTimer] {
        list.filter { $0.id != id }
    }

    static func remainingSeconds(until ends: Date, now: Date) -> Int {
        max(0, Int(ends.timeIntervalSince(now).rounded(.up)))
    }

    /// Without those that rang more than a quarter of an hour ago.
    static func current(_ list: [CookStepTimer], now: Date) -> [CookStepTimer] {
        list.filter { $0.ends > now.addingTimeInterval(-15 * 60) }
    }

    static func pendingNotifications(in list: [CookStepTimer], now: Date) -> [CookStepTimer] {
        list.filter { $0.ends > now }
    }
}

extension RecipeLogic {
    private static let stepModifiers: Set<String> = [
        "powder", "seed", "seeds", "leaf", "leaves", "paste", "sauce", "ground", "fresh", "dried", "dry",
        "hot", "warm", "cold", "chopped", "minced", "sliced", "grated", "whole", "crushed", "pinch",
        "fine", "finely", "large", "small", "medium", "black", "white", "red", "green", "yellow", "brown",
    ]

    /// A step's own ingredients: what an earlier step already put in is not measured out again.
    static func ingredients(forStep index: Int, of steps: [String], in ingredients: [RecipeIngredient]) -> [RecipeIngredient] {
        guard steps.indices.contains(index) else { return [] }
        let used = Set(steps[..<index].flatMap { self.ingredients(for: $0, in: ingredients) }.map(\.name))
        return self.ingredients(for: steps[index], in: ingredients).filter { !used.contains($0.name) }
    }

    /// Picks the ingredients mentioned in a single method step so cook mode can show them scaled right on the step.
    static func ingredients(for stepText: String, in ingredients: [RecipeIngredient]) -> [RecipeIngredient] {
        let stepTokens = stepText.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count >= 2 }
        guard !stepTokens.isEmpty else { return [] }
        var stepForms = Set<String>()
        for token in stepTokens {
            stepForms.formUnion(NameMatch.forms(token))
            if token.hasSuffix("ed"), token.count > 4 {
                stepForms.insert(String(token.dropLast(2)))
                stepForms.insert(String(token.dropLast(1)))
            }
        }

        struct Candidate {
            let index: Int
            let ingredient: RecipeIngredient
            let matchedWords: Set<String>
            let isFullMatch: Bool
        }

        var candidates: [Candidate] = []
        for (idx, ingredient) in ingredients.enumerated() {
            let words = ingredient.name.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count >= 2 }
            guard !words.isEmpty else { continue }
            let filtered = words.filter { !stepModifiers.contains($0) }
            let distinctive = filtered.isEmpty ? words : filtered
            let matchedAll = words.filter { !NameMatch.forms($0).isDisjoint(with: stepForms) }
            let matchedDistinctive = distinctive.filter { !NameMatch.forms($0).isDisjoint(with: stepForms) }
            let isFull = matchedAll.count == words.count
            guard isFull || !matchedDistinctive.isEmpty else { continue }
            candidates.append(Candidate(index: idx, ingredient: ingredient, matchedWords: Set(matchedAll), isFullMatch: isFull))
        }

        return candidates.filter { c in
            if c.isFullMatch { return true }
            let eclipsed = candidates.contains { other in
                other.index != c.index && other.isFullMatch && c.matchedWords.isSubset(of: other.matchedWords) && other.matchedWords.count > c.matchedWords.count
            }
            return !eclipsed
        }
        .map(\.ingredient)
    }
}
