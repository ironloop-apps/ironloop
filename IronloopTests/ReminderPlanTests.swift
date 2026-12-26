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
        XCTAssertFalse(plan.contains { $0.kind == .keepGoing })
        let mondays = plan.filter { $0.subject == monday.id }
        XCTAssertEqual(mondays.map(\.fireAt), [at(14, 7)])
    }

    func testHabitsExceedingBudgetEndWithKeepGoing() {
        let habits = (0..<3).map { _ in ReminderPlan.HabitInput(id: UUID(), weekdays: [], reminder: 20 * 60) }
        let plan = ReminderPlan.habits(habits, doneToday: [], now: at(11, 10), budget: 12, calendar: cal)
        XCTAssertEqual(plan.count, 12)
        XCTAssertTrue(plan.dropLast().allSatisfy { $0.kind == .habit })
        XCTAssertEqual(plan.last?.kind, .keepGoing)
        XCTAssertEqual(plan.last?.id, "habit-keepgoing")
        XCTAssertEqual(plan.last?.fireAt, plan[10].fireAt.addingTimeInterval(3600))
        XCTAssertEqual(Set(plan.map(\.id)).count, 12, "ids must be unique")

        let tight = ReminderPlan.habits(habits, doneToday: [], now: at(11, 10), budget: 1, calendar: cal)
        XCTAssertEqual(tight.map(\.kind), [.habit])
        XCTAssertTrue(ReminderPlan.habits(habits, doneToday: [], now: at(11, 10), budget: 0, calendar: cal).isEmpty)
    }

    func testCaptureAvailableSlotsReservesRestTimer() {
        XCTAssertEqual(ReminderPlan.availableSlots(limit: 64, usedByOthers: 0, hasRestTimer: false), 63)
        XCTAssertEqual(ReminderPlan.availableSlots(limit: 64, usedByOthers: 10, hasRestTimer: false), 53)
        XCTAssertEqual(ReminderPlan.availableSlots(limit: 64, usedByOthers: 11, hasRestTimer: true), 53)
        XCTAssertEqual(ReminderPlan.availableSlots(limit: 64, usedByOthers: 70, hasRestTimer: false), 0)
    }

    func testCaptureSchedulesAllWithinBudgetWithoutKeepGoing() {
        let now = at(11, 8)
        let past = ReminderPlan.CaptureInput(id: UUID(), remindAt: at(11, 7))
        let items = (1...12).map { i in
            ReminderPlan.CaptureInput(id: UUID(), remindAt: now.addingTimeInterval(Double(i) * 3600))
        }
        let plan = ReminderPlan.capture([past] + items.reversed(), now: now, budget: 20)
        XCTAssertEqual(plan.count, 12)
        XCTAssertTrue(plan.allSatisfy { $0.kind == .capture })
        XCTAssertEqual(plan.map(\.fireAt), items.map(\.remindAt))
    }

    func testCaptureExceedingBudgetEndsWithKeepGoing() {
        let now = at(11, 8)
        let items = (1...25).map { i in
            ReminderPlan.CaptureInput(id: UUID(), remindAt: now.addingTimeInterval(Double(i) * 1800))
        }
        let plan = ReminderPlan.capture(items, now: now, budget: 15)
        XCTAssertEqual(plan.count, 15)
        XCTAssertEqual(plan.dropLast().count, 14)
        XCTAssertTrue(plan.dropLast().allSatisfy { $0.kind == .capture })
        XCTAssertEqual(plan.last?.kind, .keepGoing)
        XCTAssertEqual(plan.last?.id, "cap-keepgoing")
        XCTAssertEqual(plan.last?.fireAt, plan[13].fireAt.addingTimeInterval(1800), "not after the first one left out")
        let sparse = (1...3).map { ReminderPlan.CaptureInput(id: UUID(), remindAt: now.addingTimeInterval(Double($0) * 86400)) }
        XCTAssertEqual(ReminderPlan.capture(sparse, now: now, budget: 2).last?.fireAt, now.addingTimeInterval(86400 + 3600))
        XCTAssertEqual(Set(plan.map(\.id)).count, 15)

        let tight = ReminderPlan.capture(items, now: now, budget: 1)
        XCTAssertEqual(tight.map(\.kind), [.capture])
        XCTAssertEqual(tight.first?.fireAt, items[0].remindAt)
        XCTAssertTrue(ReminderPlan.capture(items, now: now, budget: 0).isEmpty)
    }

    func testSnoozeGoesOnlyWhenNothingIsLeftToAsk() {
        let a = UUID(), b = UUID(), t = at(11, 20)
        func settled(_ logged: [UUID], active: Set<UUID>) -> Bool {
            ReminderPlan.snoozeSettled(meds: [a, b], slot: t, logged: Set(logged.map { ReminderPlan.doseKey($0, t) }), active: active)
        }
        XCTAssertFalse(settled([a], active: [a, b]), "the second one is still open")
        XCTAssertTrue(settled([a, b], active: [a, b]))
        XCTAssertTrue(settled([a], active: [a]), "the other one was stopped")
        XCTAssertFalse(ReminderPlan.snoozeSettled(meds: [a], slot: t, logged: [ReminderPlan.doseKey(a, at(10, 20))], active: [a]), "yesterday's dose")
        XCTAssertFalse(ReminderPlan.snoozeSettled(meds: [], slot: t, logged: [], active: []))
    }

    /// A reminder of days ago, put off from the lock screen and then marked.
    func testAnOldDosePutOffIsNotAskedAboutOnceLogged() {
        let a = UUID(), now = at(11, 22), old = at(8, 9)
        let taken = [old].filter { $0 >= ReminderPlan.loggedFrom(now, calendar: cal) }.map { ReminderPlan.doseKey(a, $0) }
        XCTAssertTrue(ReminderPlan.snoozeSettled(meds: [a], slot: old, logged: Set(taken), active: [a]))
    }

    func testSwapLeavesKeptRemindersInPlace() {
        XCTAssertEqual(ReminderPlan.stale(["med-a", "med-b", "med-c"], keeping: ["med-b", "med-d"]), ["med-a", "med-c"])
        XCTAssertEqual(ReminderPlan.stale(["med-a"], keeping: []), ["med-a"])
    }

    func testSnoozedMedicineFitsWhenCaptureFilledEverything() {
        let now = at(11, 8)
        let others = (0..<32).map { ReminderPlan.OtherRequest(id: "med-\($0)", fireAt: now.addingTimeInterval(Double($0) * 60)) }
            + (0..<31).map { ReminderPlan.OtherRequest(id: "cap-\($0)", fireAt: now.addingTimeInterval(Double($0) * 3600)) }
            + [ReminderPlan.OtherRequest(id: "rest-timer", fireAt: now)]
        let plan = ReminderPlan.swapPlan(prefix: "medsnooze-x", capturePrefix: "cap-", restID: "rest-timer", others: others, requestCount: 1)
        XCTAssertEqual(plan, .init(evictCaptureIDs: ["cap-30"], keepCount: 1))
    }

    func testMedsEvictFurthestCaptureRemindersWhen64LimitIsFull() {
        let now = at(11, 8)
        let habits = (0..<12).map { i in
            ReminderPlan.OtherRequest(id: "habit-\(i)", fireAt: now.addingTimeInterval(Double(i + 1) * 3600))
        }
        let cabinet = (0..<10).map { i in
            ReminderPlan.OtherRequest(id: "cab-\(i)", fireAt: now.addingTimeInterval(Double(i + 1) * 86400))
        }
        // Remaining 41 slots filled by capture (leaving 1 for rest timer).
        let captures = (1...41).map { i in
            ReminderPlan.OtherRequest(id: "cap-\(i)", fireAt: now.addingTimeInterval(Double(i) * 1800))
        }
        let medPlan = ReminderPlan.swapPlan(
            limit: 64,
            prefix: "med-",
            capturePrefix: "cap-",
            restID: "rest-timer",
            others: habits + cabinet + captures,
            requestCount: 32
        )
        XCTAssertEqual(medPlan.keepCount, 32, "all 32 medicine reminders must fit")
        XCTAssertEqual(medPlan.evictCaptureIDs.count, 32)
        // Furthest-out capture reminders are evicted first; earliest 9 stay until Capture rebalances.
        XCTAssertEqual(Set(medPlan.evictCaptureIDs), Set((10...41).map { "cap-\($0)" }))

        // Capture itself never evicts medicine reminders even if called with a larger request list.
        let meds = (0..<32).map { i in
            ReminderPlan.OtherRequest(id: "med-\(i)", fireAt: now.addingTimeInterval(Double(i + 1) * 3600))
        }
        let capPlan = ReminderPlan.swapPlan(
            limit: 64,
            prefix: "cap-",
            capturePrefix: "cap-",
            restID: "rest-timer",
            others: meds + habits + cabinet,
            requestCount: 20
        )
        XCTAssertTrue(capPlan.evictCaptureIDs.isEmpty)
        XCTAssertEqual(capPlan.keepCount, 9)
    }
}
