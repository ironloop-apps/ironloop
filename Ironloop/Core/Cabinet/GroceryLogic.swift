import Foundation

/// One thing bought, as the server read it off a receipt, the shopping itself or an online order.
/// Never a price.
struct GroceryFind: Codable, Equatable {
    /// "Amul butter", with shortened receipt words written out.
    var name: String
    /// The plain thing, without its brand: "butter".
    var what: String
    /// The receipt's own words, when there are any.
    var printed: String?
    var count: Int
    /// Of one pack: "500 g".
    var size: String?
    /// Single pieces in one pack, for eggs and batteries.
    var pieces: Int?
    var unit: String?
    /// staple, fresh, snack, household, medicine or other.
    var kind: String
    var category: String?
    /// "YYYY-MM-DD" or "YYYY-MM", only when it is printed.
    var expiry: String?
    /// The server's own pick from the names sent along, or "".
    var stock: String
    var listed: String
}

/// What was put away last, to notice the same receipt a second time.
struct GroceryShop: Codable, Equatable {
    var at: Date
    /// Everything on it, and what of that was put away.
    var things: Set<String>
    var put: Set<String>
}

struct GroceryRead: Codable, Equatable {
    var items: [GroceryFind]
    var unreadable: Bool
}

/// What the cabinet already keeps track of.
struct GroceryStock: Equatable {
    var id: UUID
    var name: String
    var quantity: Int
    var unit: String = ""
    var expiry: Date?
}

/// An open entry on the shopping list.
struct GroceryEntry: Equatable {
    var id: UUID
    var text: String
}

/// One line to confirm: something to restock, an entry to tick off, or something new to keep track of.
struct GroceryRow: Identifiable, Equatable {
    enum Place { case known, offer, rest }

    let id: Int
    var place: Place
    var title: String
    var finds: [GroceryFind]
    var stock: GroceryStock?
    var entries: [GroceryEntry] = []
    /// How many more there are now.
    var amount = 1
    var unit = ""
    var category = ""
    var expiry: Date?
    /// Goes to the medicine cabinet rather than the home one.
    var medical = false
    var on: Bool

    /// Only ticks an entry off: there is nothing to count.
    var isTickOnly: Bool { place == .known && stock == nil }
}

enum GroceryLogic {
    /// What the server takes: this many names, each this long.
    static let mostNames = 200, longestName = 120
    static let mostPhotos = 6
    /// More new things than this aren't offered one by one; they wait under "Also bought".
    static let mostOffers = 12

    // MARK: Which of your own things it is

    enum Fit: Int, Comparable {
        case none, shares, whole
        static func < (a: Fit, b: Fit) -> Bool { a.rawValue < b.rawValue }
    }

    private static let fillers: Set<String> = [
        "buy", "get", "order", "pick", "up", "some", "more", "of", "the", "and", "for", "new", "fresh", "loose", "small", "big", "large", "medium",
        "pack", "packs", "packet", "packets", "bag", "bags", "bottle", "bottles", "box", "boxes", "jar", "jars", "tin", "tins", "can", "cans", "tube", "tubes",
        "tray", "dozen", "piece", "pieces", "pcs", "pc", "nos", "kg", "kgs", "gm", "gms", "gram", "grams", "ml", "ltr", "litre", "litres", "liter", "liters",
    ]

    /// The same thing by its other name.
    private static let synonyms: [String: String] = [
        "haldi": "turmeric", "jeera": "cumin", "zeera": "cumin", "dhaniya": "coriander", "dhania": "coriander", "cilantro": "coriander",
        "arhar": "toor", "tur": "toor", "tuvar": "toor", "mung": "moong", "daal": "dal", "dhal": "dal",
        "dahi": "curd", "yogurt": "curd", "yoghurt": "curd", "doodh": "milk", "makhan": "butter", "aloo": "potato", "pyaz": "onion", "kanda": "onion",
        "tamatar": "tomato", "adrak": "ginger", "lehsun": "garlic", "lahsun": "garlic", "nimbu": "lemon", "lime": "lemon", "anda": "egg", "ande": "egg",
        "chini": "sugar", "shakkar": "sugar", "namak": "salt", "chawal": "rice", "tel": "oil", "chai": "tea", "mirch": "chilli", "chili": "chilli", "chilly": "chilli",
        "palak": "spinach", "gobi": "cauliflower", "gobhi": "cauliflower", "suji": "rava", "sooji": "rava", "semolina": "rava", "peanut": "groundnut",
        "soyabean": "soybean", "soya": "soybean", "sabun": "soap", "loo": "toilet",
    ]

    /// Kinds that are never each other, however many other words they share.
    private static let kinds: [Set<String>] = [
        ["toor", "moong", "chana", "masoor", "urad", "rajma", "lobia"],
        ["mustard", "sunflower", "olive", "groundnut", "coconut", "sesame", "soybean"],
        ["atta", "maida", "besan", "rava", "cornflour"],
        ["aa", "aaa"],
        ["turmeric", "cumin", "coriander", "chilli", "garam"],
    ]

    /// Every word that says what something is, each with its possible singular forms.
    static func words(_ s: String) -> [Set<String>] {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
            .split { !$0.isLetter }.map(String.init)
            .filter { $0.count > 1 && !fillers.contains($0) }
            .map { w in Set(NameMatch.forms(w).map { synonyms[$0] ?? $0 }) }
    }

    private static func has(_ w: Set<String>, in all: [Set<String>]) -> Bool { all.contains { !$0.isDisjoint(with: w) } }
    private static func covers(_ a: [Set<String>], _ b: [Set<String>]) -> Bool { b.allSatisfy { has($0, in: a) } }

    /// "Chana dal" for "Toor dal".
    static func differ(_ a: [Set<String>], _ b: [Set<String>]) -> Bool {
        kinds.contains { group in
            let x = Set(a.flatMap { $0 }).intersection(group), y = Set(b.flatMap { $0 }).intersection(group)
            return !x.isEmpty && !y.isEmpty && x.isDisjoint(with: y)
        }
    }

    /// How well one of your names fits what was bought. Sharing a word isn't enough by itself: peanut
    /// butter is not butter.
    static func fit(_ mine: String, _ f: GroceryFind) -> Fit {
        let core = words(mine), what = words(f.what), name = words(f.name)
        guard !core.isEmpty, !differ(core, what + name) else { return .none }
        if !what.isEmpty, covers(core, what), covers(what, core) { return .whole }
        if !name.isEmpty, covers(core, name), covers(name, core) { return .whole }
        return core.contains { has($0, in: what + name) } ? .shares : .none
    }

    /// Words that don't make it another thing: toned milk is milk. Butter with "peanut" in front isn't butter.
    private static let plain: Set<String> = [
        "liquid", "toned", "double", "skimmed", "skim", "full", "cream", "fat", "salted", "unsalted", "organic", "natural", "pure", "refined", "raw", "whole", "sliced", "farm",
        "free", "range", "ripe", "red", "white", "brown", "basmati", "hybrid", "desi", "local", "premium", "original", "classic", "regular", "family", "value",
    ]

    /// Whether the server's pick can be taken as it is: nothing else is in either name that could make
    /// it another thing.
    static func agrees(_ mine: String, _ f: GroceryFind) -> Bool {
        let fit = fit(mine, f)
        guard fit == .shares else { return fit == .whole }
        let core = words(mine), thing = words(f.what.isEmpty ? f.name : f.what), all = words(f.what) + words(f.name)
        func isPlain(_ w: Set<String>) -> Bool { !w.isDisjoint(with: plain) }
        return thing.contains { !isPlain($0) && has($0, in: core) }
            && thing.allSatisfy { isPlain($0) || has($0, in: core) } && core.allSatisfy { has($0, in: all) }
    }

    /// Your thing that this restocks, and whether that is plain. The server's pick counts when
    /// the words agree; without one only the very same name does. Any other pick is asked about.
    static func stock(for f: GroceryFind, in all: [GroceryStock]) -> (item: GroceryStock, sure: Bool)? {
        // Of two alike the emptier one is the one that was bought for.
        let sorted = all.sorted { ($0.quantity, $0.name) < ($1.quantity, $1.name) }
        if let same = sorted.first(where: { fit($0.name, f) == .whole }) { return (same, true) }
        guard !f.stock.isEmpty, let pick = sorted.first(where: { String($0.name.prefix(longestName)) == f.stock }),
              !differ(words(pick.name), words(f.what + " " + f.name)) else { return nil }
        return (pick, agrees(pick.name, f))
    }

    /// The things in "milk, eggs and bread".
    static func parts(_ entry: String) -> [String] {
        var text = " " + entry.lowercased() + " "
        for joiner in [" and ", "&", "+", ";", "\n"] { text = text.replacingOccurrences(of: joiner, with: ",") }
        return text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !words($0).isEmpty }
    }

    /// Whether this buys the entry. One that names several things is only done when all of them are here.
    static func ticks(_ e: GroceryEntry, _ f: GroceryFind, all: [GroceryFind]) -> Bool {
        let parts = parts(e.text)
        let picked = !f.listed.isEmpty && String(e.text.prefix(longestName)) == f.listed
        guard parts.count > 1 else { return fit(e.text, f) == .whole || (picked && agrees(e.text, f)) }
        guard picked || parts.contains(where: { fit($0, f) == .whole }) else { return false }
        return parts.allSatisfy { p in all.contains { fit(p, $0) == .whole || ($0.listed == f.listed && picked && agrees(p, $0)) } }
    }

    // MARK: How much more

    /// "0.5 kg" → 500 g; nil when it isn't a weight or a volume.
    static func measure(_ s: String) -> (value: Double, liquid: Bool)? {
        let t = s.lowercased().replacingOccurrences(of: ",", with: ".")
        let digits = t.prefix { $0.isNumber || $0 == "." }
        guard let n = Double(digits), n > 0 else { return nil }
        guard let u = scale(t.dropFirst(digits.count).trimmingCharacters(in: .whitespaces)) else { return nil }
        return (n * u.by, u.liquid)
    }

    private static func scale(_ unit: String) -> (by: Double, liquid: Bool)? {
        switch unit.lowercased() {
        case "g", "gm", "gms", "gram", "grams": (1, false)
        case "kg", "kgs", "kilo", "kilos": (1000, false)
        case "ml": (1, true)
        case "l", "lt", "ltr", "litre", "litres", "liter", "liters": (1000, true)
        default: nil
        }
    }

    private static let singles: Set<String> = [
        "cell", "battery", "egg", "piece", "pc", "tablet", "bar", "soap", "roll", "sachet", "bulb", "strip", "no", "unit", "blade", "razor", "wipe", "diaper", "pad", "candle",
    ]

    /// How many more, counted the way the cabinet counts it: four cells from one pack of four, five
    /// from a 5 kg bag kept in kg, otherwise packs.
    static func more(_ f: GroceryFind, for s: GroceryStock) -> Int {
        let count = min(999, max(1, f.count)), unit = s.unit.trimmingCharacters(in: .whitespaces).lowercased()
        if let u = scale(unit), let size = f.size.flatMap(measure), u.liquid == size.liquid {
            return min(9999, max(1, Int(safe: (size.value * Double(count) / u.by).rounded())))
        }
        if let pieces = f.pieces, pieces > 1, !NameMatch.forms(unit).isDisjoint(with: singles) { return min(9999, count * min(999, pieces)) }
        return count
    }

    // MARK: Expiry

    /// Only a date that can be one: a past date on something just bought is when it was made.
    static func expiry(_ s: String?, now: Date = .now, calendar: Calendar = .current) -> Date? {
        guard let s else { return nil }
        let date: Date? = s.count == 7 ? MedScanLogic.expiryDate(s, calendar: calendar) : {
            let p = s.split(separator: "-").compactMap { Int($0) }
            guard p.count == 3, (2000...2100).contains(p[0]) else { return nil }
            let c = DateComponents(year: p[0], month: p[1], day: p[2])
            guard c.isValidDate(in: Calendar(identifier: .gregorian)) else { return nil }
            return calendar.date(from: c)
        }()
        guard let date, date >= calendar.startOfDay(for: now), date < now.addingTimeInterval(15 * 366 * 86400) else { return nil }
        return date
    }

    /// The date to warn about once the new ones are in: whichever goes off first. Without any left, or
    /// with only gone-off ones, the old date has had its say.
    static func expiry(after new: Date?, old: Date?, left: Int, now: Date = .now, calendar: Calendar = .current) -> Date? {
        guard left > 0 else { return new }
        guard let new else { return old }
        guard let old, old >= calendar.startOfDay(for: now) else { return new }
        return min(old, new)
    }

    /// The same medicine in the same strength.
    static func medicine(_ f: GroceryFind, in medical: [GroceryStock]) -> (item: GroceryStock, sure: Bool)? {
        guard f.kind == "medicine" else { return nil }
        func strength(_ s: String) -> Set<Substring> { Set(s.split { !$0.isNumber }) }
        let printed = strength(f.name + " " + f.what)
        return medical.first { fit($0.name, f) == .whole && strength($0.name) == printed }.map { ($0, false) }
    }

    // MARK: The same receipt again

    static func things(_ rows: [GroceryRow]) -> Set<String> { Set(rows.flatMap(\.finds).map(key)) }

    /// By the words alone: a second photo of a receipt is never read quite the same.
    private static func key(_ f: GroceryFind) -> String {
        let w = words(f.what.isEmpty ? f.name : f.what).compactMap { $0.min() }.sorted().joined(separator: " ")
        return w.isEmpty ? f.name.lowercased() : w
    }

    /// Takes the ticks off what was put away from the same shopping a short while ago. False when this is
    /// another one.
    static func untick(_ rows: inout [GroceryRow], after shop: GroceryShop?, now: Date = .now) -> Bool {
        let new = things(rows)
        guard let shop, !new.isEmpty, abs(now.timeIntervalSince(shop.at)) < 86400,
              Double(new.intersection(shop.things).count) >= 0.6 * Double(new.union(shop.things).count) else { return false }
        var found = false
        for i in rows.indices where !rows[i].finds.map(key).allSatisfy({ !shop.put.contains($0) }) {
            rows[i].on = false
            found = true
        }
        return found
    }

    // MARK: The list to confirm

    /// `medical`: what the medicine cabinet has. Its things are shown, but never ticked by themselves.
    static func plan(_ finds: [GroceryFind], stock: [GroceryStock], medical: [GroceryStock] = [], entries: [GroceryEntry], categories: [String],
                     now: Date = .now, calendar: Calendar = .current) -> [GroceryRow] {
        var rows: [GroceryRow] = []
        var taken: Set<UUID> = []
        func add(_ make: (Int) -> GroceryRow) { rows.append(make(rows.count)) }

        for f in finds {
            let done = entries.filter { !taken.contains($0.id) && ticks($0, f, all: finds) }
            taken.formUnion(done.map(\.id))
            let date = expiry(f.expiry, now: now, calendar: calendar)

            if let (item, sure) = Self.stock(for: f, in: stock) ?? medicine(f, in: medical) {
                let by = more(f, for: item)
                // Two brands of the same thing are one line.
                if let i = rows.firstIndex(where: { $0.stock?.id == item.id }) {
                    rows[i].finds.append(f)
                    rows[i].entries += done
                    rows[i].amount += by
                    rows[i].expiry = [rows[i].expiry, date].compactMap { $0 }.min()
                    rows[i].on = rows[i].on || sure
                } else {
                    add { GroceryRow(id: $0, place: .known, title: item.name, finds: [f], stock: item, entries: done, amount: by, unit: item.unit, expiry: date, on: sure) }
                }
                continue
            }
            if !done.isEmpty { add { GroceryRow(id: $0, place: .known, title: f.name, finds: [f], entries: done, on: true) } }

            let title = self.title(f)
            if let i = rows.firstIndex(where: { $0.stock == nil && $0.place != .known && $0.title.caseInsensitiveCompare(title) == .orderedSame }) {
                rows[i].finds.append(f)
                rows[i].amount += amount(f)
                rows[i].expiry = [rows[i].expiry, date].compactMap { $0 }.min()
                continue
            }
            let lasts = f.kind == "staple" || f.kind == "household"
            let offered = rows.filter { $0.place == .offer }.count
            // Ticked off the list already: only what lasts is asked about a second time.
            guard lasts || done.isEmpty else { continue }
            add {
                GroceryRow(id: $0, place: lasts && offered < mostOffers ? .offer : .rest, title: title, finds: [f], amount: amount(f),
                           unit: unit(f), category: category(f, categories), expiry: date, medical: f.kind == "medicine", on: false)
            }
        }
        // What is asked about comes after what is plain.
        return rows.filter { $0.place == .known && $0.on } + rows.filter { $0.place == .known && !$0.on } + rows.filter { $0.place != .known }
    }

    /// "Aashirvaad atta 5 kg": the size tells two packs apart later.
    static func title(_ f: GroceryFind) -> String {
        guard let size = f.size, !size.isEmpty, f.kind != "fresh", !f.name.lowercased().contains(size.lowercased()) else { return f.name }
        return "\(f.name) \(size)"
    }

    /// Batteries are counted one by one, flour by the pack.
    private static func amount(_ f: GroceryFind) -> Int {
        guard f.kind != "staple", let p = f.pieces, p > 1 else { return min(999, max(1, f.count)) }
        return min(999, min(999, max(1, f.count)) * min(999, p))
    }

    private static func unit(_ f: GroceryFind) -> String {
        if f.kind != "staple", let p = f.pieces, p > 1 { return "pieces" }
        guard let u = f.unit, !u.isEmpty else { return "" }
        guard f.count > 1, !u.hasSuffix("s") else { return u }
        return u + (u.hasSuffix("x") || u.hasSuffix("ch") ? "es" : "s")
    }

    private static func category(_ f: GroceryFind, _ options: [String]) -> String {
        if f.kind == "medicine" { return "Other" }
        if let c = f.category, !c.isEmpty { return c }
        if ["staple", "fresh", "snack"].contains(f.kind), let kitchen = options.first(where: { $0.caseInsensitiveCompare("Kitchen") == .orderedSame }) { return kitchen }
        return "Other"
    }

    // MARK: Words

    /// The small line under a row: what it was on the receipt, when that isn't plain from the title,
    /// and that it comes off the list.
    static func detail(_ r: GroceryRow) -> String {
        var parts: [String] = []
        for f in r.finds {
            let shown = title(f)
            if shown.caseInsensitiveCompare(r.title) != .orderedSame, !parts.contains(shown) { parts.append(shown) }
        }
        if !r.entries.isEmpty, r.stock != nil { parts.append("off your list") }
        if r.medical { parts.append("Medicine cabinet") }
        return parts.joined(separator: " · ")
    }

    /// "4 restocked · 2 off your list · 1 new".
    static func summary(restocked: Int, ticked: Int, added: Int) -> String {
        [restocked > 0 ? "\(restocked) restocked" : "", ticked > 0 ? "\(ticked) off your list" : "", added > 0 ? "\(added) new" : ""]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    static func summary(_ rows: [GroceryRow]) -> String {
        let on = rows.filter(\.on)
        return summary(restocked: on.filter { $0.stock != nil }.count, ticked: Set(on.flatMap(\.entries).map(\.id)).count,
                       added: on.filter { $0.place != .known }.count)
    }

    // MARK: Dinner from what is there

    struct Cookable: Equatable {
        var id: UUID
        var title: String
        var ingredients: [RecipeIngredient]
        var favourite = false
        var lastCooked: Date?
    }

    struct Dinner: Equatable, Identifiable {
        var id: UUID
        var title: String
        /// Not seen in the cabinet or the shopping; at most two, and said so.
        var missing: [String]
    }

    private static let notDinner: Set<String> = [
        "coffee", "tea", "smoothie", "shake", "milkshake", "juice", "lassi", "cake", "cookie", "brownie", "muffin", "halwa", "kheer", "ladoo", "laddu", "pickle",
        "chutney", "raita", "jam", "granola", "pancake", "pudding", "sharbat",
    ]

    /// Your own recipes that what is at home covers, all of it or nearly. `have`: the names in the
    /// cabinet that aren't used up or gone off, and what was just bought. `first`: what should be used
    /// soon.
    static func dinners(_ recipes: [Cookable], have: [String], bought: [String], first: [String] = [], now: Date = .now, limit: Int = 3) -> [Dinner] {
        struct Scored { var dinner: Dinner; var order: [Int] }
        let found = recipes.compactMap { r -> Scored? in
            let real = r.ingredients.filter { !RecipeLogic.staples.contains($0.name.lowercased().trimmingCharacters(in: .whitespaces)) }
            let last = r.title.lowercased().split { !$0.isLetter }.last.map(String.init) ?? ""
            guard !real.isEmpty, NameMatch.forms(last).isDisjoint(with: notDinner) else { return nil }
            let missing = RecipeLogic.missing(real, have: have + bought)
            guard missing.count <= 2, missing.count * 2 <= real.count else { return nil }
            func uses(_ names: [String]) -> Bool { real.contains { i in names.contains { RecipeLogic.matches(ingredient: i.name.lowercased(), item: $0) } } }
            let justHad = r.lastCooked.map { now.timeIntervalSince($0) < 3 * 86400 } ?? false
            return Scored(dinner: Dinner(id: r.id, title: r.title, missing: missing.map(\.name)),
                          order: [justHad ? 1 : 0, missing.count, uses(first) ? 0 : 1, uses(bought) ? 0 : 1, r.favourite ? 0 : 1])
        }
        return found.sorted { a, b in
            for (x, y) in zip(a.order, b.order) where x != y { return x < y }
            return a.dinner.title < b.dinner.title
        }.prefix(limit).map(\.dinner)
    }

    /// Asked of the meal chooser when no recipe of your own fits.
    static let dinnerQuestion = "I just put my shopping away. Up to three dinners I can cook tonight from what is in my kitchen now "
        + "(kitchen_stock and just_bought in the context), without buying anything more than salt, water, oil or everyday spices."
}
