import XCTest
@testable import Ironloop

final class DueTextTests: XCTestCase {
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
}
