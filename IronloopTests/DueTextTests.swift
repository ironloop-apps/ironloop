import XCTest
@testable import Ironloop

final class DueTextTests: XCTestCase {
    func testTheDayItWasPaid() {
        let now = Date(timeIntervalSince1970: 1_798_200_000) // December 2026
        XCTAssertFalse(DueText.day(now.addingTimeInterval(-20 * 86400), now: now).contains("2026"))
        XCTAssertTrue(DueText.day(now.addingTimeInterval(-400 * 86400), now: now).contains("2025"))
    }

    func testFarDatesReadInMonthsAndYears() {
        XCTAssertEqual(DueText.ahead(days: 1), "tomorrow")
        XCTAssertEqual(DueText.ahead(days: 5), "in 5 days")
        XCTAssertEqual(DueText.ahead(days: 40), "in 40 days")
        XCTAssertEqual(DueText.ahead(days: 60), "in 60 days")
        XCTAssertEqual(DueText.ahead(days: 75), "in 2 months")
        XCTAssertEqual(DueText.ahead(days: 220), "in 7 months")
        XCTAssertEqual(DueText.ahead(days: 364), "in 1 year")
        XCTAssertEqual(DueText.ahead(days: 320), "in 11 months")
        XCTAssertEqual(DueText.ahead(days: 365), "in 1 year")
        XCTAssertEqual(DueText.ahead(days: 548), "in 1 year 6 months")
        XCTAssertEqual(DueText.ahead(days: 1096), "in 3 years")
        XCTAssertEqual(DueText.overdue(days: 2), "2 days overdue")
        XCTAssertEqual(DueText.overdue(days: 1), "1 day overdue")
        XCTAssertEqual(DueText.overdue(days: 95), "3 months overdue")
    }

    func testFieldKeepsDecimals() {
        XCTAssertEqual(DueText.field(1250), "1250")
        XCTAssertEqual(DueText.field(1250.5), "1250.5")
        XCTAssertEqual(DueText.field(1250.75), "1250.75")
        XCTAssertEqual(DueText.field(99.999), "100")
        XCTAssertEqual(DueText.field(0.05), "0.05")
    }

    func testAmountReadsCurrencyCommasAndSpaces() {
        XCTAssertEqual(DueText.amount("₹1,250"), 1250)
        XCTAssertEqual(DueText.amount(" ₹ 1,250.50 "), 1250.5)
        XCTAssertEqual(DueText.amount("1 250.50"), 1250.5)
        XCTAssertEqual(DueText.amount("1,250.50"), 1250.5)
        XCTAssertEqual(DueText.amount("1,00,000"), 100_000)
        for bad in ["", "   ", "₹", "abc", "0", "-50", "₹-10", "12₹34", "nan"] {
            XCTAssertNil(DueText.amount(bad), bad)
        }
    }
}
