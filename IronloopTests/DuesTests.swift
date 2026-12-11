import XCTest
@testable import Ironloop

final class DuesTests: XCTestCase {
    private let cal = Calendar(identifier: .gregorian)
    private func d(_ y: Int, _ m: Int, _ day: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: day))! }

    private func bill(_ day: Int) -> DueRule { DueRule(kind: .bill, dueDay: day, date: .now, repeatRule: .monthly) }

    func testBillUpcomingThisMonth() {
        XCTAssertEqual(bill(20).currentDue(now: d(2026, 3, 10), paidFor: nil, calendar: cal), d(2026, 3, 20))
    }

    func testUnpaidPastBillStaysOverdue() {
        let due = bill(5).currentDue(now: d(2026, 3, 10), paidFor: nil, calendar: cal)
        XCTAssertEqual(due, d(2026, 3, 5))
        XCTAssertEqual(DueStatus.of(kind: .bill, due: due, paidFor: nil, now: d(2026, 3, 10), calendar: cal), .overdue(days: 5))
    }

    func testPaidPastBillMovesToNextMonth() {
        XCTAssertEqual(bill(5).currentDue(now: d(2026, 3, 10), paidFor: d(2026, 3, 5), calendar: cal), d(2026, 4, 5))
    }

    func testPaidBeforeDueShowsPaid() {
        let due = bill(20).currentDue(now: d(2026, 3, 10), paidFor: d(2026, 3, 20), calendar: cal)
        XCTAssertEqual(DueStatus.of(kind: .bill, due: due, paidFor: d(2026, 3, 20), now: d(2026, 3, 10), calendar: cal), .paid)
    }

    func testDay31ClampsToShortMonth() {
        XCTAssertEqual(bill(31).currentDue(now: d(2026, 2, 1), paidFor: nil, calendar: cal), d(2026, 2, 28))
    }

    func testYearlyRenewalRollsForward() {
        let r = DueRule(kind: .renewal, dueDay: 1, date: d(2024, 6, 15), repeatRule: .yearly)
        // Latest past occurrence 2025-06-15 unpaid -> overdue until marked.
        XCTAssertEqual(r.currentDue(now: d(2026, 3, 1), paidFor: nil, calendar: cal), d(2025, 6, 15))
        XCTAssertEqual(r.currentDue(now: d(2026, 3, 1), paidFor: d(2025, 6, 15), calendar: cal), d(2026, 6, 15))
    }

    func testFutureRenewalIsItsDate() {
        let r = DueRule(kind: .renewal, dueDay: 1, date: d(2026, 9, 1), repeatRule: .yearly)
        XCTAssertEqual(r.currentDue(now: d(2026, 3, 1), paidFor: nil, calendar: cal), d(2026, 9, 1))
    }

    func testWarrantyStatus() {
        XCTAssertEqual(DueStatus.of(kind: .warranty, due: d(2026, 3, 20), paidFor: nil, now: d(2026, 3, 1), calendar: cal), .dueSoon(days: 19))
        XCTAssertEqual(DueStatus.of(kind: .warranty, due: d(2026, 2, 20), paidFor: nil, now: d(2026, 3, 1), calendar: cal), .expired)
        XCTAssertEqual(DueStatus.of(kind: .warranty, due: d(2029, 10, 6), paidFor: nil, now: d(2026, 3, 1), calendar: cal), .later(days: 1315))
    }

    func testFinishedDuesFoldAway() {
        let now = Date()
        let c = Calendar.current
        let ago = { (days: Int) in c.date(byAdding: .day, value: -days, to: now)! }
        XCTAssertTrue(DuesView.isFinished(kind: .renewal, repeats: .none, date: now, status: .paid, now: now))
        XCTAssertFalse(DuesView.isFinished(kind: .renewal, repeats: .none, date: now, status: .dueSoon(days: 3), now: now))
        XCTAssertFalse(DuesView.isFinished(kind: .renewal, repeats: .yearly, date: now, status: .paid, now: now))
        XCTAssertFalse(DuesView.isFinished(kind: .warranty, repeats: .none, date: ago(10), status: .expired, now: now), "just ended: still shown")
        XCTAssertTrue(DuesView.isFinished(kind: .warranty, repeats: .none, date: ago(45), status: .expired, now: now))
        XCTAssertFalse(DuesView.isFinished(kind: .bill, repeats: .monthly, date: now, status: .paid, now: now))
    }
}
