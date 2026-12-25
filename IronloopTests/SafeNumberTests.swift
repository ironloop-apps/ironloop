import XCTest
@testable import Ironloop

final class SafeNumberTests: XCTestCase {
    private let wild: [Double] = [1e30, -1e30, 1e300, .infinity, -.infinity, .nan, 9.3e18]

    func testNumbersFromOutsideNeverTrap() {
        for v in wild {
            XCTAssertNil(SafeNumber.whole(v, in: 0...100))
            XCTAssertNil(SafeNumber.sane(v, in: 0...100))
            XCTAssertLessThanOrEqual(abs(Int(safe: v)), 1_000_000_000_000_000)
            _ = MealLogic.number(v)
            _ = LabLogic.format(v)
            _ = BodyLogic.display(.bloodPressure, value: v, value2: v)
            _ = BodyLogic.display(.weight, value: v, value2: nil)
            _ = WeightFormat.short(v)
            _ = DueText.field(v)
            _ = RecipeLogic.fraction(v)
            XCTAssertNil(MealNutrition.read(kcal: v, protein: v).kcal)
        }
        XCTAssertEqual(SafeNumber.whole(12.4, in: 1...20), 12)
        XCTAssertNil(SafeNumber.whole(nil, in: 1...20))
        XCTAssertEqual(Int(safe: 73.9), 73)
        XCTAssertEqual(MealNutrition.read(kcal: 310, protein: 7).kcal, 310)
    }

    func testAReceiptWithWildCounts() {
        let f = GroceryFind(name: "Batteries", what: "batteries", count: .max, pieces: .max, kind: "household", stock: "", listed: "")
        XCTAssertLessThanOrEqual(GroceryLogic.more(f, for: GroceryStock(id: UUID(), name: "Batteries", quantity: 1, unit: "cells", expiry: nil)), 9999)
        _ = GroceryLogic.plan([f], stock: [], entries: [], categories: ["Other"])
    }

    func testRemindersKeepWhatWasPutThere() {
        // Only the server can read the time: asked, whatever list was picked.
        XCTAssertTrue(CaptureSorting.readsAgain(in: "reminder", remindAt: nil))
        XCTAssertFalse(CaptureSorting.readsAgain(in: "reminder", remindAt: .now))
        XCTAssertFalse(CaptureSorting.readsAgain(in: "shopping", remindAt: nil))
        XCTAssertTrue(CaptureSorting.readsAgain(in: nil, remindAt: nil))
        // And it doesn't wander off to another list.
        XCTAssertEqual(CaptureSorting.list(now: "reminder", read: "todo", available: ["todo", "reminder"]), "reminder")
        XCTAssertEqual(CaptureSorting.list(now: "inbox", read: "todo", available: ["todo"]), "todo")
        XCTAssertEqual(CaptureSorting.list(now: "inbox", read: "gone", available: ["todo"]), "inbox")
        XCTAssertTrue(CaptureSorting.lacksTime(list: "reminder", remindAt: nil))
        XCTAssertFalse(CaptureSorting.lacksTime(list: "todo", remindAt: nil))
    }
}
