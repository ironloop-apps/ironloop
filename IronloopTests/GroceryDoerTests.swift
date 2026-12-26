import SwiftData
import XCTest
@testable import Ironloop

/// That putting the shopping away goes through the cabinet and the list, and that one Undo leaves
/// everything as it was. Needs the real models, so it runs in the iOS test target only.
@MainActor
final class GroceryDoerTests: XCTestCase {
    private var keep: ModelContainer?

    private func makeContext() throws -> ModelContext {
        let schema = Schema(AppStore.models)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        keep = container
        return container.mainContext
    }

    private func find(_ name: String, _ what: String, count: Int = 1, kind: String = "staple", expiry: String? = nil) -> GroceryFind {
        GroceryFind(name: name, what: what, count: count, kind: kind, expiry: expiry, stock: "", listed: "")
    }

    private func texts(_ c: ModelContext, done: Bool) throws -> [String] {
        try c.fetch(FetchDescriptor<CaptureItem>()).filter { $0.done == done }.map(\.text).sorted()
    }

    func testPutsAwayAndTakesItAllBack() throws {
        let c = try makeContext()
        let dal = CabinetItem(kind: .home, name: "Toor dal", category: "Kitchen", quantity: 0)
        dal.lowAt = 0
        let old = Date.now.addingTimeInterval(-10 * 86400)
        dal.expiry = old
        c.insert(dal)
        // A medicine by the same name lives in the other cabinet and is left alone.
        let other = CabinetItem(kind: .medical, name: "Toor dal", quantity: 1)
        c.insert(other)
        for t in ["Buy Toor dal", "Buy Milk", "Buy Coffee"] { c.insert(CaptureItem(text: t, list: "shopping")) }
        try c.save()

        let read = GroceryRead(items: [find("Toor dal", "toor dal", count: 2), find("Amul milk", "milk", kind: "fresh"), find("Aashirvaad atta", "atta")], unreadable: false)
        var rows = GroceryDoer.plan(read, context: c)
        let atta = try XCTUnwrap(rows.firstIndex { $0.title == "Aashirvaad atta" })
        XCTAssertFalse(rows[atta].on, "a new thing is only offered")
        rows[atta].on = true

        let receipt = GroceryDoer.putAway(rows, context: c)
        XCTAssertEqual(receipt.summary, "1 restocked · 2 off your list · 1 new")
        XCTAssertEqual(dal.quantity, 2)
        XCTAssertNil(dal.expiry, "the finished pack's date is gone, and none was printed")
        XCTAssertEqual(other.quantity, 1)
        XCTAssertEqual(try texts(c, done: false), ["Buy Coffee"])
        XCTAssertEqual(try c.fetch(FetchDescriptor<CabinetItem>()).filter { $0.name == "Aashirvaad atta" }.map(\.lowAt), [0])
        XCTAssertEqual(GroceryShelf.shared.last, receipt)

        GroceryDoer.undo(receipt, context: c)
        XCTAssertEqual(dal.quantity, 0)
        XCTAssertEqual(dal.expiry, old)
        XCTAssertEqual(try texts(c, done: false), ["Buy Coffee", "Buy Milk", "Buy Toor dal"], "as before, with nothing listed twice")
        XCTAssertEqual(try c.fetch(FetchDescriptor<CabinetItem>()).count, 2)
        XCTAssertNil(GroceryShelf.shared.last)
    }

    /// Low, and taken off the list by hand: Undo must not put it back on.
    /// The second photo of a receipt is noticed, until the first is taken back.
    func testRemembersTheLastShopUntilUndone() throws {
        let c = try makeContext()
        let find = GroceryFind(name: "Tata salt", what: "salt", count: 1, kind: "staple", stock: "", listed: "")
        var rows = GroceryDoer.plan(GroceryRead(items: [find], unreadable: false), context: c)
        for i in rows.indices { rows[i].on = true }
        let receipt = GroceryDoer.putAway(rows, context: c)
        var again = GroceryDoer.plan(GroceryRead(items: [find], unreadable: false), context: c)
        XCTAssertEqual(again.map(\.on), [true])
        XCTAssertTrue(GroceryLogic.untick(&again, after: GroceryShelf.shared.shop))
        XCTAssertEqual(again.map(\.on), [false])
        GroceryDoer.undo(receipt, context: c)
        XCTAssertNil(GroceryShelf.shared.shop)
    }

    func testUndoAddsNothingToTheList() throws {
        let c = try makeContext()
        let soap = CabinetItem(kind: .home, name: "Dish soap", quantity: 1)
        soap.lowAt = 1
        c.insert(soap)
        try c.save()
        let rows = GroceryDoer.plan(GroceryRead(items: [find("Vim dish soap", "dish soap", kind: "household")], unreadable: false), context: c)
        let receipt = GroceryDoer.putAway(rows, context: c)
        XCTAssertEqual(soap.quantity, 2)
        GroceryDoer.undo(receipt, context: c)
        XCTAssertEqual(soap.quantity, 1)
        XCTAssertTrue(try c.fetch(FetchDescriptor<CaptureItem>()).isEmpty)
    }

    /// Two of them were used before the Undo: only what came home goes back.
    func testUndoAfterSomeWereUsed() throws {
        let c = try makeContext()
        let cells = CabinetItem(kind: .home, name: "AA batteries", quantity: 4)
        c.insert(cells)
        try c.save()
        let receipt = GroceryDoer.putAway(GroceryDoer.plan(GroceryRead(items: [find("AA batteries", "aa batteries", count: 4)], unreadable: false), context: c), context: c)
        CabinetActions.change(cells, by: -2, context: c)
        GroceryDoer.undo(receipt, context: c)
        XCTAssertEqual(cells.quantity, 2)
    }

    /// A new item you have since worked on is yours: Undo takes back the rest.
    func testUndoKeepsANewItemThatWasEdited() throws {
        let c = try makeContext()
        var rows = GroceryDoer.plan(GroceryRead(items: [find("Aashirvaad atta", "atta"), find("Tata salt", "salt")], unreadable: false), context: c)
        for i in rows.indices { rows[i].on = true }
        let receipt = GroceryDoer.putAway(rows, context: c)
        XCTAssertEqual(receipt.added.count, 2)
        let atta = try XCTUnwrap(c.fetch(FetchDescriptor<CabinetItem>()).first { $0.name == "Aashirvaad atta" })
        atta.location = "Top shelf"
        GroceryDoer.undo(receipt, context: c)
        XCTAssertEqual(try c.fetch(FetchDescriptor<CabinetItem>()).map(\.name), ["Aashirvaad atta"])
    }

    func testWhatIsNotTickedIsLeftAlone() throws {
        let c = try makeContext()
        c.insert(CabinetItem(kind: .home, name: "Toor dal", quantity: 1))
        c.insert(CaptureItem(text: "Buy Toor dal", list: "shopping"))
        try c.save()
        var rows = GroceryDoer.plan(GroceryRead(items: [find("Toor dal", "toor dal")], unreadable: false), context: c)
        for i in rows.indices { rows[i].on = false }
        XCTAssertTrue(GroceryDoer.putAway(rows, context: c).isEmpty)
        XCTAssertEqual(try texts(c, done: false), ["Buy Toor dal"])
        XCTAssertEqual(try c.fetch(FetchDescriptor<CabinetItem>()).map(\.quantity), [1])
    }

    func testDinnersLeaveOutWhatIsGoneOff() throws {
        let c = try makeContext()
        let recipe = Recipe(title: "Dal")
        recipe.ingredients = [RecipeIngredient(name: "toor dal", quantity: 1, unit: "cup", note: "")]
        c.insert(recipe)
        let dal = CabinetItem(kind: .home, name: "Toor dal", quantity: 1)
        dal.expiry = .now.addingTimeInterval(-3 * 86400)
        c.insert(dal)
        try c.save()
        XCTAssertTrue(GroceryDoer.dinners(bought: [], context: c).isEmpty)
        XCTAssertEqual(GroceryDoer.dinners(bought: ["Toor dal toor dal"], context: c).map(\.title), ["Dal"])
        let id = GroceryDoer.planTonight("Dal", recipe: recipe.id, context: c)
        XCTAssertEqual(try c.fetch(FetchDescriptor<Meal>()).map(\.eaten), [false])
        GroceryDoer.unplan(id, context: c)
        XCTAssertTrue(try c.fetch(FetchDescriptor<Meal>()).isEmpty)
    }
}
