import XCTest
@testable import Ironloop

final class ReminderPlanTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return c
    }()

    private func at(_ day: Int, _ h: Int, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))!
    }

    private func med(_ times: [Int], created: Date? = nil) -> ReminderPlan.MedInput {
        .init(id: UUID(), schedule: MedSchedule(times: times, weekdays: [], start: at(1, 0), end: nil), createdAt: created ?? at(1, 0))
    }

    func testTakenDoseGetsNoReminderOrNag() {
        let m = med([9 * 60, 21 * 60])
        let now = at(11, 8)
        let logged: Set = [ReminderPlan.doseKey(m.id, at(11, 9))]
        let plan = ReminderPlan.meds([m], logged: logged, now: now, budget: 36, calendar: cal)
        XCTAssertFalse(plan.contains { $0.slot == at(11, 9) })
        XCTAssertEqual(plan.first?.fireAt, at(11, 21))
        XCTAssertEqual(plan.first?.kind, .dose)
    }

    func testNagFollowsAnUnloggedDoseWithinTwelveHours() {
        let m = med([9 * 60])
        let plan = ReminderPlan.meds([m], logged: [], now: at(11, 9, 10), budget: 36, calendar: cal)
        // 9:00 already fired; its nudge at 9:30 is still to come.
        XCTAssertEqual(plan.first?.kind, .nag)
        XCTAssertEqual(plan.first?.fireAt, at(11, 9, 30))
        // Tomorrow's dose is beyond 12 h, so only the dose itself, no nudge.
        XCTAssertFalse(plan.contains { $0.kind == .nag && $0.slot == at(12, 9) })
        XCTAssertTrue(plan.contains { $0.kind == .dose && $0.fireAt == at(12, 9) })
    }

    func testLateDoseKeepsItsNudgeAfterMidnight() {
        let plan = ReminderPlan.meds([med([23 * 60 + 50])], logged: [], now: at(12, 0, 5), budget: 36, calendar: cal)
        XCTAssertEqual(plan.first?.kind, .nag)
        XCTAssertEqual(plan.first?.fireAt, at(12, 0, 20))
        XCTAssertEqual(plan.first?.slot, at(11, 23, 50))
    }

    func testBudgetEndsWithKeepGoing() {
        let plan = ReminderPlan.meds([med([8 * 60, 14 * 60, 20 * 60])], logged: [], now: at(11, 7), budget: 10, calendar: cal)
        XCTAssertEqual(plan.count, 10)
        XCTAssertEqual(plan.last?.kind, .keepGoing)
        XCTAssertEqual(plan.last?.fireAt, plan[8].fireAt.addingTimeInterval(3600))
        XCTAssertEqual(Set(plan.map(\.id)).count, 10, "ids must be unique")
    }

    func testSameTimeDosesShareOneReminder() {
        let a = med([9 * 60]), b = med([9 * 60]), c = med([21 * 60])
        let plan = ReminderPlan.meds([a, b, c], logged: [], now: at(11, 8), budget: 36, calendar: cal)
        let nine = plan.filter { $0.kind == .dose && $0.fireAt == at(11, 9) }
        XCTAssertEqual(nine.count, 1)
        XCTAssertEqual(Set(nine[0].subjects), [a.id, b.id])
        let nag = plan.filter { $0.kind == .nag && $0.fireAt == at(11, 9, 30) }
        XCTAssertEqual(nag.count, 1)
        XCTAssertEqual(nag[0].subjects.count, 2)
        XCTAssertEqual(plan.first { $0.fireAt == at(11, 21) }?.subjects, [c.id])
        // Once one is taken, the other keeps its own reminder.
        let after = ReminderPlan.meds([a, b], logged: [ReminderPlan.doseKey(a.id, at(11, 9))], now: at(11, 8), budget: 36, calendar: cal)
        XCTAssertEqual(after.first { $0.fireAt == at(11, 9) }?.subjects, [b.id])
        XCTAssertEqual(Set(plan.map(\.id)).count, plan.count, "ids must be unique")
    }

    func testDosesBeforeAddingAreIgnored() {
        let plan = ReminderPlan.meds([med([9 * 60], created: at(11, 12))], logged: [], now: at(11, 12), budget: 36, calendar: cal)
        XCTAssertFalse(plan.contains { $0.slot == at(11, 9) })
    }

    func testHabitsOnlyOnTheirDaysAndNotWhenDone() {
        let daily = ReminderPlan.HabitInput(id: UUID(), weekdays: [], reminder: 20 * 60)
        // 11 Dec 2026 is a Friday (6); only Mondays (2).
        let monday = ReminderPlan.HabitInput(id: UUID(), weekdays: [2], reminder: 7 * 60)
        let plan = ReminderPlan.habits([daily, monday], doneToday: [daily.id], now: at(11, 10), budget: 14, calendar: cal)
        XCTAssertFalse(plan.contains { $0.subject == daily.id && $0.fireAt == at(11, 20) })
        XCTAssertTrue(plan.contains { $0.subject == daily.id && $0.fireAt == at(12, 20) })
        let mondays = plan.filter { $0.subject == monday.id }
        XCTAssertEqual(mondays.map(\.fireAt), [at(14, 7)])
    }
}
