import Foundation
import Observation
import SwiftData

/// What one "Put Away" changed, so that one Undo takes all of it back.
struct GroceryReceipt: Equatable {
    struct Raised: Equatable {
        let id: UUID
        let by: Int
        let oldExpiry: Date?
        let newExpiry: Date?
    }

    /// A new item, and how it was put away.
    struct Added: Equatable {
        let id: UUID
        let looks: [String]
    }

    let at = Date.now
    var raised: [Raised] = []
    var added: [Added] = []
    var ticked: [UUID] = []

    var isEmpty: Bool { raised.isEmpty && added.isEmpty && ticked.isEmpty }
    var summary: String { GroceryLogic.summary(restocked: raised.count, ticked: ticked.count, added: added.count) }
}

/// The last one, for as long as the app stays open: closing the sheet doesn't take Undo away.
@MainActor
@Observable
final class GroceryShelf {
    static let shared = GroceryShelf()
    var last: GroceryReceipt?

    private static let key = "groceries.shop"
    @ObservationIgnored private var testShop: GroceryShop?

    /// On file, on this device: the second photo may come after the app was closed.
    var shop: GroceryShop? {
        get {
            guard !Self.isTesting else { return testShop }
            return UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(GroceryShop.self, from: $0) }
        }
        set {
            guard !Self.isTesting else { return testShop = newValue }
            if let data = newValue.flatMap({ try? JSONEncoder().encode($0) }) {
                UserDefaults.standard.set(data, forKey: Self.key)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.key)
            }
        }
    }

    private static let isTesting = ProcessInfo.processInfo.arguments.contains("-uiTesting")

    /// Half an hour later the kitchen has moved on.
    func recent(now: Date = .now) -> GroceryReceipt? { last.flatMap { now.timeIntervalSince($0.at) < 1800 ? $0 : nil } }
}

/// Puts the shopping away through the cabinet's and the list's own functions, as if done by hand.
@MainActor
enum GroceryDoer {
    static func plan(_ read: GroceryRead, context: ModelContext) -> [GroceryRow] {
        let stock = homeStock(context).map { GroceryStock(id: $0.id, name: $0.name, quantity: $0.quantity, unit: $0.unit, expiry: $0.expiry) }
        let entries = openEntries(context).map { GroceryEntry(id: $0.id, text: $0.text) }
        let medical = homeStock(context, .medical).map { GroceryStock(id: $0.id, name: $0.name, quantity: $0.quantity, unit: $0.unit, expiry: $0.expiry) }
        return GroceryLogic.plan(read.items, stock: stock, medical: medical, entries: entries, categories: categories(context))
    }

    /// The names that go along with the photos.
    static func names(_ context: ModelContext) -> (stock: [String], shopping: [String], categories: [String]) {
        (homeStock(context).map(\.name), openEntries(context).map(\.text).filter { !CaptureSorting.isForVault($0) }, categories(context))
    }

    static func putAway(_ rows: [GroceryRow], context: ModelContext) -> GroceryReceipt {
        var receipt = GroceryReceipt()
        // Restocking ticks entries off by itself too: whatever was open before and isn't now, is ours.
        let open = openEntries(context)
        for row in rows where row.on {
            if let stock = row.stock {
                // Deleted on another device meanwhile: nothing to restock.
                guard let item = SayDoer.stock(stock.id, context) else { continue }
                let old = item.expiry, left = item.quantity
                CabinetActions.change(item, by: row.amount, context: context)
                item.expiry = GroceryLogic.expiry(after: row.expiry, old: old, left: left)
                receipt.raised.append(.init(id: item.id, by: item.quantity - left, oldExpiry: old, newExpiry: item.expiry))
            } else if row.place != .known {
                let item = CabinetItem(kind: row.medical ? .medical : .home, name: row.title, category: row.category.isEmpty ? "Other" : row.category, quantity: row.amount)
                item.unit = row.unit
                item.lowAt = CabinetLogic.firstWarning(quantity: row.amount)
                item.expiry = row.expiry
                context.insert(item)
                receipt.added.append(.init(id: item.id, looks: looks(item)))
            }
            let wanted = Set(row.entries.map(\.id))
            for item in open where wanted.contains(item.id) && !item.done { item.check() }
        }
        receipt.ticked = open.filter(\.done).map(\.id)
        try? context.save()
        CabinetNotifier.reschedule(context: context)
        if !receipt.isEmpty {
            GroceryShelf.shared.last = receipt
            GroceryShelf.shared.shop = GroceryShop(at: receipt.at, things: GroceryLogic.things(rows), put: GroceryLogic.things(rows.filter(\.on)))
        }
        return receipt
    }

    static func undo(_ receipt: GroceryReceipt, context: ModelContext) {
        // The list first, so an item that is low again finds its old entry there and adds no second one.
        for id in receipt.ticked { SayDoer.item(id, context)?.check(false) }
        let before = Set(openEntries(context).map(\.id))
        for r in receipt.raised {
            guard let item = SayDoer.stock(r.id, context) else { continue }
            CabinetActions.change(item, by: -r.by, context: context)
            // Changed by hand since: that stands.
            if item.expiry == r.newExpiry { item.expiry = r.oldExpiry }
        }
        for new in receipt.added {
            // Renamed, moved, counted or given a date since: it's yours now, and stays.
            if let item = SayDoer.stock(new.id, context), looks(item) == new.looks { context.delete(item) }
        }
        for item in openEntries(context) where !before.contains(item.id) { context.delete(item) }
        try? context.save()
        CabinetNotifier.reschedule(context: context)
        if GroceryShelf.shared.last == receipt { GroceryShelf.shared.last = nil }
        if GroceryShelf.shared.shop?.at == receipt.at { GroceryShelf.shared.shop = nil }
    }

    // MARK: Dinner

    /// Your own recipes that can be cooked from what is there now.
    static func dinners(bought: [String], context: ModelContext, now: Date = .now) -> [GroceryLogic.Dinner] {
        let today = Calendar.current.startOfDay(for: now), soon = now.addingTimeInterval(5 * 86400)
        let good = homeStock(context).filter { $0.quantity > 0 && ($0.expiry.map { $0 >= today } ?? true) }
        let recipes = (try? context.fetch(FetchDescriptor<Recipe>())) ?? []
        return GroceryLogic.dinners(
            recipes.map { .init(id: $0.id, title: $0.title, ingredients: $0.ingredients, favourite: $0.favourite, lastCooked: $0.lastCooked) },
            have: good.map(\.name), bought: bought, first: good.filter { $0.expiry.map { $0 < soon } ?? false }.map(\.name), now: now)
    }

    /// Otherwise ideas from the meal chooser, which knows diet, allergies and what you had lately.
    static func ideas(bought: [String], context: ModelContext) async throws -> [ServerAPI.MealPick] {
        var about = MealContext.build(context)
        about["just_bought"] = Array(bought.prefix(60))
        return Array(try await ServerAPI.chooseMeal(text: GroceryLogic.dinnerQuestion, context: about).picks.prefix(3))
    }

    /// Tonight's dinner in Meals, planned rather than eaten.
    static func planTonight(_ title: String, recipe: UUID?, kcal: Double? = nil, protein: Double? = nil, minutes: Int? = nil, notes: String = "", context: ModelContext, now: Date = .now) -> UUID {
        let m = Meal(title: title, slot: .dinner, date: MealLogic.time(slot: .dinner, day: now, now: now), eaten: false)
        m.nutrition = .read(kcal: kcal, protein: protein)
        m.recipeID = recipe
        m.minutes = minutes
        m.notes = notes
        m.servings = max(1, (try? context.fetch(FetchDescriptor<MealProfile>()))?.first?.people ?? 1)
        context.insert(m)
        try? context.save()
        return m.id
    }

    static func unplan(_ id: UUID, context: ModelContext) {
        guard let m = SayDoer.meal(id, context), !m.eaten else { return }
        context.delete(m)
        try? context.save()
    }

    // MARK: What is there

    /// Everything about an item that can be changed by hand.
    private static func looks(_ i: CabinetItem) -> [String] {
        [i.name, i.category, "\(i.quantity)", i.unit, i.lowAt.map(String.init) ?? "", i.expiry.map { "\($0.timeIntervalSince1970)" } ?? "", i.location, i.usedFor, i.notes, i.kindRaw]
    }

    private static func homeStock(_ context: ModelContext, _ kind: CabinetKind = .home) -> [CabinetItem] {
        ((try? context.fetch(FetchDescriptor<CabinetItem>(sortBy: [SortDescriptor(\.name)]))) ?? []).filter { $0.kind == kind }
    }

    private static func openEntries(_ context: ModelContext) -> [CaptureItem] {
        let open = (try? context.fetch(FetchDescriptor<CaptureItem>(predicate: #Predicate { !$0.done }))) ?? []
        return open.filter { ShoppingLogic.isShopping($0.text, onShoppingList: $0.bucketRaw == Shopping.listKey) }
    }

    /// The ones you use first, then the suggested ones.
    private static func categories(_ context: ModelContext) -> [String] {
        var list: [String] = []
        for c in homeStock(context).map(\.category) + CabinetKind.home.categories
        where !c.isEmpty && !list.contains(where: { $0.caseInsensitiveCompare(c) == .orderedSame }) {
            list.append(c)
        }
        return list
    }
}
