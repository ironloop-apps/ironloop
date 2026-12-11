import XCTest
@testable import Ironloop

final class CountdownTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return c
    }
    private func d(_ y: Int, _ m: Int, _ day: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: day))! }

    func testYearlyRollsForward() {
        let now = d(2026, 12, 11)
        XCTAssertEqual(CountdownLogic.nextYearly(d(2026, 3, 4), now: now, calendar: cal), d(2027, 3, 4))
        XCTAssertEqual(CountdownLogic.nextYearly(d(1995, 8, 20), now: now, calendar: cal), d(2027, 8, 20))
        // Today stays today; upcoming stays put.
        XCTAssertEqual(CountdownLogic.nextYearly(d(2026, 12, 11), now: now, calendar: cal), d(2026, 12, 11))
        XCTAssertEqual(CountdownLogic.nextYearly(d(2027, 1, 5), now: now, calendar: cal), d(2027, 1, 5))
    }

    func testYearlyGuessFromTitle() {
        XCTAssertTrue(CountdownLogic.looksYearly("Mom's birthday"))
        XCTAssertTrue(CountdownLogic.looksYearly("Wedding anniversary"))
        XCTAssertFalse(CountdownLogic.looksYearly("Goa trip"))
    }
}
