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
        XCTAssertTrue(ShoppingLogic.alreadyListed("tomatoes", in: ["Buy Tomato"]), "plural of an open entry")
        XCTAssertTrue(ShoppingLogic.alreadyListed("Green chilli", in: ["Buy green chillies"]))
        XCTAssertTrue(ShoppingLogic.alreadyListed("AA", in: ["Buy AA batteries"]), "short names still match")
    }

    func testPluralsTickOff() {
        XCTAssertTrue(ShoppingLogic.isEntry("Buy potatoes", for: "Potato"))
        XCTAssertTrue(ShoppingLogic.isEntry("Buy curry leaves", for: "curry leaves"))
        XCTAssertFalse(ShoppingLogic.isEntry("Buy onions", for: "Potato"))
        XCTAssertTrue(ShoppingLogic.isEntry("Milk", for: "milk", onShoppingList: true), "typed straight into Shopping")
        XCTAssertFalse(ShoppingLogic.isEntry("Ask about milk", for: "milk"), "a to-do elsewhere is left alone")
        XCTAssertFalse(ShoppingLogic.isShopping("Call about rice", onShoppingList: false))
    }

    func testRestockTicksOffOnlyItsEntry() {
        XCTAssertTrue(ShoppingLogic.isEntry("Buy ORS sachets", for: "ors sachets"))
        XCTAssertFalse(ShoppingLogic.isEntry("Call chemist about ORS sachets", for: "ORS sachets"))
        XCTAssertTrue(ShoppingLogic.justRestocked(before: 1, after: 10, lowAt: 2))
        XCTAssertFalse(ShoppingLogic.justRestocked(before: 5, after: 6, lowAt: 2))
        XCTAssertFalse(ShoppingLogic.justRestocked(before: 1, after: 2, lowAt: 2))
        XCTAssertFalse(ShoppingLogic.justRestocked(before: 0, after: 5, lowAt: nil))
    }
}

final class CaptureListPartitionTests: XCTestCase {
    func testSplitsOpenAndDoneLately() {
        let now = Date(timeIntervalSince1970: 1_790_000_000), day = 86400.0
        let items: [(String, Bool, Date?)] = [
            ("Buy milk", false, nil), ("Buy eggs", true, now - 2 * day), ("Buy rice", false, now - day), ("Buy dal", true, now - 60),
            ("Buy ghee", true, now - 31 * day), ("Done long before the date was kept", true, nil),
        ]
        let parts = CaptureListPartition.split(items, isDone: \.1, doneAt: \.2, now: now)
        XCTAssertEqual(parts.open.map(\.0), ["Buy milk", "Buy rice"])
        XCTAssertEqual(parts.done.map(\.0), ["Buy dal", "Buy eggs"], "the last one done first, nothing old")
    }

    func testEmptyMessageAdaptsWhenDoneItemsRemain() {
        XCTAssertEqual(CaptureListPartition.emptyMessage(isInbox: false, sayOn: false, hasDone: true), "All done.")
        XCTAssertEqual(CaptureListPartition.emptyMessage(isInbox: false, sayOn: false, hasDone: false), "Nothing here.")
        XCTAssertEqual(CaptureListPartition.emptyMessage(isInbox: true, sayOn: false, hasDone: false), "Inbox zero.")
    }
}
