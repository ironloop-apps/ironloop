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

    /// A date written at home (midnight in Kolkata) read in Los Angeles on the day itself.
    func testYearlyDateKeepsItsDayAfterTravellingWest() {
        var la = Calendar(identifier: .gregorian)
        la.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let stored = d(2026, 3, 15)
        let now = la.date(from: DateComponents(year: 2026, month: 3, day: 15, hour: 9))!
        // As a moment it is the 14th over there, and rolled to next year on the day itself.
        XCTAssertEqual(la.component(.day, from: stored), 14)
        XCTAssertEqual(la.component(.year, from: CountdownLogic.nextYearly(stored, now: now, calendar: la)), 2027)
        let day = DayZone.here(stored, from: "Asia/Kolkata", to: la.timeZone)
        XCTAssertEqual(la.dateComponents([.year, .month, .day, .hour], from: day), DateComponents(year: 2026, month: 3, day: 15, hour: 0))
        XCTAssertEqual(CountdownLogic.nextYearly(day, now: now, calendar: la), day)
        XCTAssertEqual(CountdownLogic.days(to: day, from: now, calendar: la), 0)
        // And written back where it began.
        XCTAssertEqual(DayZone.there(day, in: "Asia/Kolkata", from: la.timeZone), stored)
    }

    func testYearlyGuessFromTitle() {
        XCTAssertTrue(CountdownLogic.looksYearly("Mom's birthday"))
        XCTAssertTrue(CountdownLogic.looksYearly("Wedding anniversary"))
        XCTAssertFalse(CountdownLogic.looksYearly("Goa trip"))
    }
}
