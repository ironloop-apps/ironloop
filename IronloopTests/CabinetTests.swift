import XCTest
@testable import Ironloop

final class CabinetTests: XCTestCase {
    private let cal = Calendar(identifier: .gregorian)
    private func d(_ y: Int, _ m: Int, _ day: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: day, hour: 12))! }

    func testExpiryStatus() {
        let now = d(2026, 6, 1)
        XCTAssertEqual(ExpiryStatus.of(nil, now: now, calendar: cal), ExpiryStatus.none)
        XCTAssertEqual(ExpiryStatus.of(d(2026, 5, 31), now: now, calendar: cal), .expired)
        XCTAssertEqual(ExpiryStatus.of(d(2026, 6, 1), now: now, calendar: cal), .soon(days: 0))
        XCTAssertEqual(ExpiryStatus.of(d(2026, 6, 20), now: now, calendar: cal), .soon(days: 19))
        XCTAssertEqual(ExpiryStatus.of(d(2026, 9, 1), now: now, calendar: cal), .ok)
    }

    func testLow() {
        XCTAssertTrue(CabinetLogic.isLow(quantity: 2, lowAt: 2))
        XCTAssertFalse(CabinetLogic.isLow(quantity: 3, lowAt: 2))
        XCTAssertFalse(CabinetLogic.isLow(quantity: 0, lowAt: nil))
    }

    func testSearchMatchesUsedFor() {
        XCTAssertTrue(CabinetLogic.matches("headache", name: "Paracetamol 650", category: "Pain & fever", usedFor: "Headache, fever", location: "", notes: ""))
        XCTAssertFalse(CabinetLogic.matches("cough", name: "Paracetamol 650", category: "Pain & fever", usedFor: "Headache, fever", location: "", notes: ""))
        XCTAssertTrue(CabinetLogic.matches("  ", name: "x", category: "", usedFor: "", location: "", notes: ""))
    }
}

final class ShoppingLogicTests: XCTestCase {
    func testOnlyTheCrossingCounts() {
        XCTAssertTrue(ShoppingLogic.justWentLow(before: 3, after: 2, lowAt: 2))
        XCTAssertFalse(ShoppingLogic.justWentLow(before: 2, after: 1, lowAt: 2))
        XCTAssertFalse(ShoppingLogic.justWentLow(before: 5, after: 4, lowAt: 2))
        XCTAssertFalse(ShoppingLogic.justWentLow(before: 3, after: 2, lowAt: nil))
    }

    func testNoDuplicates() {
        XCTAssertTrue(ShoppingLogic.alreadyListed("ORS sachets", in: ["Buy ors sachets", "Call mom"]))
        XCTAssertFalse(ShoppingLogic.alreadyListed("Band-aids", in: ["Buy ORS sachets"]))
    }
}
