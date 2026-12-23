import XCTest
@testable import Ironloop

final class HabitTests: XCTestCase {
    private let cal = Calendar(identifier: .gregorian)
    private func d(_ m: Int, _ day: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: day))! }

    func testStreakCountsBackAndIgnoresUntickedToday() {
        let done: Set<Date> = [d(3, 7), d(3, 8), d(3, 9)]
        XCTAssertEqual(HabitLogic.streak(done: done, weekdays: [], created: d(1, 1), today: d(3, 10), calendar: cal), 3)
        XCTAssertEqual(HabitLogic.streak(done: done.union([d(3, 10)]), weekdays: [], created: d(1, 1), today: d(3, 10), calendar: cal), 4)
    }

    func testMissedDayBreaksStreak() {
        let done: Set<Date> = [d(3, 6), d(3, 8), d(3, 9)]
        XCTAssertEqual(HabitLogic.streak(done: done, weekdays: [], created: d(1, 1), today: d(3, 10), calendar: cal), 2)
    }

    func testUnscheduledDaysDoNotBreakStreak() {
        // Mondays and Wednesdays only: 2026-03-02 Mon, 03-04 Wed, 03-09 Mon.
        let done: Set<Date> = [d(3, 2), d(3, 4), d(3, 9)]
        XCTAssertEqual(HabitLogic.streak(done: done, weekdays: [2, 4], created: d(1, 1), today: d(3, 10), calendar: cal), 3)
    }

    func testStreakStopsAtCreation() {
        XCTAssertEqual(HabitLogic.streak(done: [d(3, 9)], weekdays: [], created: d(3, 9), today: d(3, 10), calendar: cal), 1)
    }

    func testRate() {
        let done: Set<Date> = [d(3, 9), d(3, 10)]
        XCTAssertEqual(HabitLogic.rate(done: done, weekdays: [], created: d(3, 7), days: 30, today: d(3, 10), calendar: cal)!, 0.5, accuracy: 0.001)
    }

    func testStreakBreakdownMatchesStreak() {
        let done: Set<Date> = [d(3, 5), d(3, 7), d(3, 8), d(3, 9)]
        let b = HabitLogic.breakdown(name: "Stretch", done: done, weekdays: [], created: d(3, 1), today: d(3, 10), calendar: cal)
        XCTAssertEqual(b.total, "3 days")
        XCTAssertEqual(b.sections[0].rows.count, HabitLogic.streak(done: done, weekdays: [], created: d(3, 1), today: d(3, 10), calendar: cal))
        XCTAssertTrue(b.notes[0].hasPrefix("Today isn't ticked"))
        XCTAssertTrue(b.notes[1].hasPrefix("Last missed") && b.notes[1].contains("6"))
    }
}
