import XCTest
@testable import Ironloop

final class DuesTests: XCTestCase {
    func testASecondTapRightAfterDoesNotCount() {
        var taps = PaidTaps()
        let a = UUID(), b = UUID()
        let t = Date(timeIntervalSince1970: 1_798_200_000)
        XCTAssertTrue(taps.counts(a, now: t))
        XCTAssertFalse(taps.counts(a, now: t.addingTimeInterval(0.2)), "double tap on the same bill")
        XCTAssertFalse(taps.counts(a, now: t.addingTimeInterval(0.9)))
        XCTAssertFalse(taps.counts(b, now: t.addingTimeInterval(0.2)), "the list moved another bill under the finger")
        XCTAssertTrue(taps.counts(b, now: t.addingTimeInterval(0.6)), "another bill soon after counts")
        XCTAssertTrue(taps.counts(a, now: t.addingTimeInterval(1.2)))
    }

    func testTakeBackMenuNotOfferedOnOverdueOrPaid() {
        let now = Date(timeIntervalSince1970: 1_798_200_000)
        XCTAssertFalse(DueRule.canTakeBack(status: .overdue(days: 5), lastPaid: now, paidCycle: now))
        XCTAssertFalse(DueRule.canTakeBack(status: .paid, lastPaid: now, paidCycle: now))
        XCTAssertFalse(DueRule.canTakeBack(status: .dueToday, lastPaid: nil, paidCycle: now))
        XCTAssertFalse(DueRule.canTakeBack(status: .dueToday, lastPaid: now, paidCycle: nil))
        XCTAssertTrue(DueRule.canTakeBack(status: .dueToday, lastPaid: now, paidCycle: now))
        XCTAssertTrue(DueRule.canTakeBack(status: .dueSoon(days: 3), lastPaid: now, paidCycle: now))
        XCTAssertTrue(DueRule.canTakeBack(status: .later(days: 20), lastPaid: now, paidCycle: now))
    }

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
        XCTAssertTrue(DueRule.isFinished(kind: .renewal, repeats: .none, date: now, status: .paid, now: now))
        XCTAssertFalse(DueRule.isFinished(kind: .renewal, repeats: .none, date: now, status: .dueSoon(days: 3), now: now))
        XCTAssertFalse(DueRule.isFinished(kind: .renewal, repeats: .yearly, date: now, status: .paid, now: now))
        XCTAssertFalse(DueRule.isFinished(kind: .warranty, repeats: .none, date: ago(10), status: .expired, now: now), "just ended: still shown")
        XCTAssertTrue(DueRule.isFinished(kind: .warranty, repeats: .none, date: ago(45), status: .expired, now: now))
        XCTAssertFalse(DueRule.isFinished(kind: .bill, repeats: .monthly, date: now, status: .paid, now: now))
        XCTAssertTrue(DueRule.isFinished(kind: .bill, repeats: .none, date: now, status: .paid, now: now), "one-off bill, paid")
        XCTAssertFalse(DueRule.isFinished(kind: .bill, repeats: .quarterly, date: now, status: .paid, now: now))
    }

    func testBillEveryTwoMonths() {
        let r = DueRule(kind: .bill, dueDay: 1, date: d(2026, 1, 10), repeatRule: .bimonthly)
        XCTAssertEqual(r.currentDue(now: d(2026, 1, 5), paidFor: nil, calendar: cal), d(2026, 1, 10))
        XCTAssertEqual(r.currentDue(now: d(2026, 4, 1), paidFor: nil, calendar: cal), d(2026, 3, 10), "unpaid March bill stays overdue")
        XCTAssertEqual(r.currentDue(now: d(2026, 4, 1), paidFor: d(2026, 3, 10), calendar: cal), d(2026, 5, 10))
    }

    func testYearlyAndOneOffBills() {
        let yearly = DueRule(kind: .bill, dueDay: 1, date: d(2025, 8, 20), repeatRule: .yearly)
        XCTAssertEqual(yearly.currentDue(now: d(2026, 9, 1), paidFor: d(2026, 8, 20), calendar: cal), d(2027, 8, 20))
        let once = DueRule(kind: .bill, dueDay: 1, date: d(2026, 5, 2), repeatRule: .none)
        XCTAssertEqual(once.currentDue(now: d(2026, 6, 1), paidFor: d(2026, 5, 2), calendar: cal), d(2026, 5, 2))
        XCTAssertEqual(DueStatus.of(kind: .bill, due: d(2026, 5, 2), paidFor: d(2026, 5, 2), now: d(2026, 6, 1), calendar: cal), .paid)
    }

    func testRepeatTitles() {
        XCTAssertEqual(Repeat.bimonthly.title, "Every 2 months")
        XCTAssertEqual(Repeat.bimonthly.months, 2)
        XCTAssertEqual(Repeat.none.title, "Doesn't repeat")
        XCTAssertEqual(Repeat.quarterly.title, "Quarterly")
    }

    func testAutomaticOnesMoveOnByThemselves() {
        let sub = DueRule(kind: .renewal, dueDay: 1, date: d(2026, 1, 31), repeatRule: .monthly, autoPays: true)
        XCTAssertEqual(sub.current(now: d(2026, 3, 10), paidFor: nil, calendar: cal).due, d(2026, 3, 31), "the 31st survives February")
        let onTheDay = sub.current(now: d(2026, 2, 28), paidFor: nil, calendar: cal)
        XCTAssertEqual(onTheDay.due, d(2026, 2, 28))
        XCTAssertEqual(onTheDay.status, .dueToday)
        XCTAssertEqual(sub.current(now: d(2026, 3, 1), paidFor: nil, calendar: cal).status, .later(days: 30), "never overdue")
        let once = DueRule(kind: .renewal, dueDay: 1, date: d(2026, 1, 5), repeatRule: .none, autoPays: true)
        XCTAssertEqual(once.current(now: d(2026, 3, 1), paidFor: nil, calendar: cal).status, .paid)
        let card = DueRule(kind: .bill, dueDay: 5, date: .now, repeatRule: .monthly, autoPays: true)
        XCTAssertEqual(card.current(now: d(2026, 3, 10), paidFor: nil, calendar: cal).due, d(2026, 4, 5))
    }

    func testUnpaidBillStaysOverdueIntoTheNextMonth() {
        func rule(added: Date) -> DueRule { DueRule(kind: .bill, dueDay: 28, date: d(2026, 1, 1), repeatRule: .monthly, since: added) }
        let old = rule(added: d(2026, 6, 1))
        let jan = old.current(now: d(2027, 1, 2), paidFor: d(2026, 11, 28), calendar: cal)
        XCTAssertEqual(jan.due, d(2026, 12, 28))
        XCTAssertEqual(jan.status, .overdue(days: 5))
        XCTAssertEqual(old.current(now: d(2027, 1, 2), paidFor: d(2026, 12, 28), calendar: cal).due, d(2027, 1, 28))
        XCTAssertEqual(old.current(now: d(2027, 1, 28), paidFor: d(2026, 11, 28), calendar: cal).status, .dueToday)
        XCTAssertEqual(rule(added: d(2026, 12, 30)).current(now: d(2027, 1, 2), paidFor: nil, calendar: cal).due, d(2027, 1, 28), "added after it was due")
        // Taking a payment back leaves the month before settled.
        XCTAssertEqual(old.occurrence(before: d(2026, 12, 28), calendar: cal), d(2026, 11, 28))
        XCTAssertEqual(old.current(now: d(2026, 12, 24), paidFor: d(2026, 11, 28), calendar: cal).due, d(2026, 12, 28))
    }

    func testMovingTheDueDayKeepsThePayment() {
        let moved = DueRule(kind: .bill, dueDay: 12, date: d(2026, 1, 1), repeatRule: .monthly, since: d(2026, 1, 1))
        XCTAssertEqual(moved.current(now: d(2026, 3, 20), paidFor: d(2026, 3, 5), calendar: cal).due, d(2026, 4, 12))
        XCTAssertEqual(moved.current(now: d(2026, 3, 8), paidFor: d(2026, 3, 5), calendar: cal).status, .paid)
    }

    func testThe31stComesBackAfterFebruary() {
        let r = DueRule(kind: .renewal, dueDay: 1, date: d(2026, 1, 31), repeatRule: .monthly)
        XCTAssertEqual(r.currentDue(now: d(2026, 3, 1), paidFor: nil, calendar: cal), d(2026, 2, 28))
        XCTAssertEqual(r.currentDue(now: d(2026, 3, 1), paidFor: d(2026, 2, 28), calendar: cal), d(2026, 3, 31))
        // Paid under the old, slipped date: still paid.
        XCTAssertEqual(r.currentDue(now: d(2026, 4, 1), paidFor: d(2026, 3, 28), calendar: cal), d(2026, 4, 30))
    }

    func testPayingEarlyDoesNotBringTheOldOneBack() {
        let r = DueRule(kind: .renewal, dueDay: 1, date: d(2026, 1, 10), repeatRule: .quarterly)
        let c = r.current(now: d(2026, 6, 20), paidFor: d(2026, 7, 10), calendar: cal)
        XCTAssertEqual(c.due, d(2026, 7, 10))
        XCTAssertEqual(c.status, .paid)
        XCTAssertEqual(r.current(now: d(2026, 7, 11), paidFor: d(2026, 7, 10), calendar: cal).due, d(2026, 10, 10))
    }

    func testPayingEarlyAtTheEndOfAShortMonth() {
        let r = DueRule(kind: .renewal, dueDay: 1, date: d(2026, 1, 31), repeatRule: .monthly)
        let c = r.current(now: d(2026, 5, 2), paidFor: d(2026, 5, 31), calendar: cal)
        XCTAssertEqual(c.due, d(2026, 5, 31))
        XCTAssertEqual(c.status, .paid)
        let q = DueRule(kind: .bill, dueDay: 1, date: d(2026, 11, 30), repeatRule: .quarterly)
        XCTAssertEqual(q.current(now: d(2027, 3, 5), paidFor: d(2027, 5, 30), calendar: cal).status, .paid)
        XCTAssertEqual(q.current(now: d(2027, 6, 2), paidFor: d(2027, 2, 28), calendar: cal).status, .overdue(days: 3), "the one before doesn't settle this one")
    }

    func testAnOverdueBillStillGetsTheNextReminder() {
        let bill = DueRule(kind: .bill, dueDay: 28, date: d(2026, 1, 1), repeatRule: .monthly, since: d(2026, 6, 1))
        XCTAssertEqual(bill.current(now: d(2027, 1, 2), paidFor: d(2026, 11, 28), calendar: cal).due, d(2026, 12, 28))
        XCTAssertEqual(bill.reminderDate(now: d(2027, 1, 2), paidFor: d(2026, 11, 28), calendar: cal), d(2027, 1, 28))
        let quarterly = DueRule(kind: .renewal, dueDay: 1, date: d(2026, 1, 10), repeatRule: .quarterly)
        XCTAssertEqual(quarterly.reminderDate(now: d(2026, 4, 5), paidFor: nil, calendar: cal), d(2026, 4, 10))
        let once = DueRule(kind: .bill, dueDay: 1, date: d(2026, 1, 10), repeatRule: .none)
        XCTAssertEqual(once.reminderDate(now: d(2026, 4, 5), paidFor: nil, calendar: cal), d(2026, 1, 10))
    }

    func testABillNeverTickedIsNotCarriedOver() {
        let bill = DueRule(kind: .bill, dueDay: 28, date: d(2026, 1, 1), repeatRule: .monthly, since: d(2026, 6, 1))
        XCTAssertEqual(bill.current(now: d(2027, 1, 2), paidFor: nil, calendar: cal).due, d(2027, 1, 28))
        XCTAssertEqual(bill.current(now: d(2026, 7, 2), paidFor: nil, calendar: cal).status, .overdue(days: 4), "the first one counts")
    }

    func testMovingTheDateTakesThePaymentAlong() {
        func rule(_ date: Date, _ r: Repeat) -> DueRule { DueRule(kind: .renewal, dueDay: 1, date: date, repeatRule: r) }
        let moved = rule(d(2026, 1, 20), .quarterly)
        XCTAssertEqual(rule(d(2026, 1, 10), .quarterly).carried(d(2026, 7, 10), to: moved, calendar: cal), d(2026, 7, 20))
        XCTAssertEqual(moved.current(now: d(2026, 7, 12), paidFor: d(2026, 7, 20), calendar: cal).status, .paid)
        XCTAssertEqual(rule(d(2026, 7, 10), .none).carried(d(2026, 7, 10), to: rule(d(2026, 7, 20), .none), calendar: cal), d(2026, 7, 20))
        // Typed in next year's date after paying this year's: that one is still open.
        let next = rule(d(2027, 1, 10), .yearly)
        let paid = rule(d(2026, 1, 10), .yearly).carried(d(2026, 1, 10), to: next, calendar: cal)
        XCTAssertEqual(next.current(now: d(2026, 6, 1), paidFor: paid, calendar: cal).status, .later(days: 223))
        XCTAssertNil(moved.carried(nil, to: next, calendar: cal))
    }

    /// Paid for next year too, and then moved by some days: it read as overdue for last year, and became paid by itself.
    func testPaidAheadStaysPaidWhenTheDateOrTheRepeatChanges() {
        func rule(_ date: Date, _ r: Repeat) -> DueRule { DueRule(kind: .renewal, dueDay: 1, date: date, repeatRule: r) }
        let moved = rule(d(2027, 1, 31), .yearly)
        let paid = rule(d(2027, 1, 11), .yearly).carried(d(2029, 1, 11), to: moved, calendar: cal)
        for day in [d(2028, 1, 16), d(2028, 2, 12), d(2029, 1, 2)] {
            let now = moved.current(now: day, paidFor: paid, calendar: cal)
            XCTAssertTrue(now.status == .paid || now.due > d(2029, 1, 31), "\(now)")
        }
        // Quarterly, paid on 11 April, and monthly from then on.
        let monthly = rule(d(2027, 1, 11), .monthly), april = rule(d(2027, 1, 11), .quarterly).carried(d(2027, 4, 11), to: monthly, calendar: cal)
        for day in [d(2027, 1, 12), d(2027, 2, 12), d(2027, 3, 11), d(2027, 4, 11)] {
            XCTAssertEqual(monthly.current(now: day, paidFor: april, calendar: cal).status, .paid)
        }
        XCTAssertEqual(monthly.current(now: d(2027, 5, 1), paidFor: april, calendar: cal).status, .later(days: 10))
        // Paid with the year typed wrong, and then put right: it isn't quiet until 2037.
        XCTAssertNotEqual(monthly.current(now: d(2027, 2, 12), paidFor: d(2037, 2, 11), calendar: cal).status, .paid)
    }

    /// Paid on 10 Jan 2027 under 2028, and then the year is put right: this year's is paid, the next one isn't.
    func testAYearTypedWrongTakesThePaymentAlong() {
        func rule(_ y: Int, _ m: Int = 1, _ r: Repeat = .yearly) -> DueRule { DueRule(kind: .renewal, dueDay: 1, date: d(y, m, 11), repeatRule: r) }
        let on = d(2027, 1, 10)
        for wrong in [2026, 2028, 2037] {
            for r in [Repeat.yearly, .none, .quarterly] {
                let paid = rule(wrong, 1, r).carried(d(wrong, 1, 11), to: rule(2027, 1, r), on: on, calendar: cal)
                XCTAssertEqual(paid, d(2027, 1, 11), "\(wrong) \(r)")
            }
        }
        let right = rule(2027)
        XCTAssertEqual(right.current(now: on, paidFor: d(2027, 1, 11), calendar: cal).status, .paid)
        XCTAssertEqual(right.current(now: d(2028, 1, 5), paidFor: d(2027, 1, 11), calendar: cal).status, .dueSoon(days: 6))
        // This year's was paid and then next year's date typed in: that one is still to be paid.
        XCTAssertEqual(rule(2027).carried(d(2027, 1, 11), to: rule(2028), on: on, calendar: cal), d(2027, 1, 11))
        // Paid in December for January, and the first date is put back to the year before: still January's.
        XCTAssertEqual(rule(2028).carried(d(2028, 1, 11), to: rule(2027), on: d(2027, 12, 20), calendar: cal), d(2028, 1, 11))
    }

    func testRenewalsFromALink() {
        func link(_ json: String) -> String {
            Data(json.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        let list = DueDraft.decode(link(#"[{"name":"Music","date":"2027-01-06","repeats":"monthly","amount":99,"autoPays":true},{"name":"Domain","date":"2027-05-08","repeats":"yearly"}]"#), calendar: cal)
        XCTAssertEqual(list?.map(\.name), ["Music", "Domain"])
        XCTAssertEqual(list?.first?.day(cal), d(2027, 1, 6))
        XCTAssertEqual(DueDraft.new(list ?? [], existing: ["music "]).map(\.name), ["Domain"])
        for bad in ["not base64!", link("[]"), link(#"[{"name":" ","date":"2027-01-06","repeats":"monthly"}]"#),
                    link(#"[{"name":"A","date":"soon","repeats":"monthly"}]"#), link(#"[{"name":"A","date":"2027-01-06","repeats":"daily"}]"#),
                    link(#"[{"name":"A","date":"2027-01-06","repeats":"monthly","amount":-5}]"#)] {
            XCTAssertNil(DueDraft.decode(bad, calendar: cal), bad)
        }
    }
}

extension DuesTests {
    func testNewMonthlyBillAfterDueDayStartsNextMonth() {
        let cal = Calendar(identifier: .gregorian)
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d))! }

        let bill = DueRule(kind: .bill, dueDay: 5, date: day(2026, 3, 10), repeatRule: .monthly, since: day(2026, 3, 10))
        let added = bill.current(now: day(2026, 3, 10), paidFor: nil, calendar: cal)
        XCTAssertEqual(added.due, day(2026, 4, 5))
        XCTAssertEqual(added.status, .later(days: 26))

        let nextMonth = bill.current(now: day(2026, 4, 1), paidFor: nil, calendar: cal)
        XCTAssertEqual(nextMonth.due, day(2026, 4, 5))
        XCTAssertEqual(nextMonth.status, .dueSoon(days: 4))

        let afterFirstDue = bill.current(now: day(2026, 4, 8), paidFor: nil, calendar: cal)
        XCTAssertEqual(afterFirstDue.due, day(2026, 4, 5))
        XCTAssertEqual(afterFirstDue.status, .overdue(days: 3))
    }
}
