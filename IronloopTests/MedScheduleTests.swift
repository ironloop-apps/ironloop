import XCTest
@testable import Ironloop

final class MedScheduleTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return c
    }()

    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testTookMyMedsCoversLastNightJustAfterMidnight() {
        let s = MedSchedule(times: [9 * 60, 23 * 60], weekdays: [], start: day(2026, 1, 1), end: nil)
        let old = day(2026, 1, 1)
        XCTAssertEqual(MedLogic.dueNow(s, addedAt: old, now: day(2026, 3, 5, 0, 30), calendar: cal), [day(2026, 3, 4, 23)])
        XCTAssertEqual(MedLogic.dueNow(s, addedAt: old, now: day(2026, 3, 5, 1, 30), calendar: cal), [], "missed by then")
        XCTAssertEqual(MedLogic.dueNow(s, addedAt: old, now: day(2026, 3, 5, 8, 40), calendar: cal), [day(2026, 3, 5, 9)])
        XCTAssertEqual(MedLogic.dueNow(s, addedAt: old, now: day(2026, 3, 5, 10, 59), calendar: cal), [day(2026, 3, 5, 9)])
        XCTAssertEqual(MedLogic.dueNow(s, addedAt: old, now: day(2026, 3, 5, 11), calendar: cal), [], "missed: only the Meds screen marks it")
        XCTAssertEqual(MedLogic.dueNow(s, addedAt: old, now: day(2026, 3, 5, 23), calendar: cal), [day(2026, 3, 5, 23)], "not the morning one too")
        XCTAssertEqual(MedLogic.dueNow(s, addedAt: day(2026, 3, 5, 12), now: day(2026, 3, 5, 13), calendar: cal), [])
    }

    func testAMovedTimeTakesItsDoseAlong() {
        XCTAssertEqual(MedLogic.movedTimes(from: [540, 1260], to: [600, 1260]), [540: 600])
        XCTAssertEqual(MedLogic.movedTimes(from: [540], to: [1260]), [540: 1260])
        XCTAssertEqual(MedLogic.movedTimes(from: [540, 840], to: [600, 900]), [540: 600, 840: 900])
        XCTAssertEqual(MedLogic.movedTimes(from: [540], to: [540, 1260]), [:], "one more dose is a new dose")
        XCTAssertEqual(MedLogic.movedTimes(from: [540], to: [540]), [:])
    }

    func testDailyDosesAtGivenTimes() {
        let s = MedSchedule(times: [21 * 60, 9 * 60], weekdays: [], start: day(2026, 1, 1), end: nil)
        let doses = s.doses(on: day(2026, 3, 4), calendar: cal)
        XCTAssertEqual(doses, [day(2026, 3, 4, 9), day(2026, 3, 4, 21)])
    }

    /// 9:00 was at 10:00 on the day the clocks go forward, and at 8:00 when they go back.
    func testDosesGoByTheClockOnDaysItChanges() {
        var london = Calendar(identifier: .gregorian)
        london.timeZone = TimeZone(identifier: "Europe/London")!
        func shown(_ times: [Int], _ m: Int, _ d: Int) -> [String] {
            let day = london.date(from: DateComponents(year: 2027, month: m, day: d))!
            return MedSchedule(times: times, weekdays: [], start: .distantPast, end: nil).doses(on: day, calendar: london).map {
                let c = london.dateComponents([.day, .hour, .minute], from: $0)
                return "\(c.day!) \(c.hour!):\(c.minute!)"
            }
        }
        XCTAssertEqual(shown([30, 9 * 60, 23 * 60 + 50], 3, 28), ["28 0:30", "28 9:0", "28 23:50"])
        XCTAssertEqual(shown([30, 90, 9 * 60, 23 * 60 + 50], 10, 31), ["31 0:30", "31 1:30", "31 9:0", "31 23:50"])
        XCTAssertEqual(shown([90], 3, 28), ["28 2:30"], "1:30 doesn't exist that night")
        XCTAssertEqual(shown([90, 150], 3, 28), ["28 2:30"], "one dose, not two at the same moment")
        let soon = london.date(from: DateComponents(year: 2027, month: 3, day: 28, hour: 0, minute: 10))!
        let habit = ReminderPlan.habits([.init(id: UUID(), weekdays: [], reminder: 9 * 60)], doneToday: [], now: soon, budget: 9, calendar: london)
        XCTAssertEqual(habit.first.map { london.component(.hour, from: $0.fireAt) }, 9, "a habit's reminder too")
    }

    func testNothingBeforeStartOrAfterEnd() {
        let s = MedSchedule(times: [480], weekdays: [], start: day(2026, 3, 10), end: day(2026, 3, 12))
        XCTAssertTrue(s.doses(on: day(2026, 3, 9), calendar: cal).isEmpty)
        XCTAssertFalse(s.doses(on: day(2026, 3, 12), calendar: cal).isEmpty)
        XCTAssertTrue(s.doses(on: day(2026, 3, 13), calendar: cal).isEmpty)
    }

    func testWeekdaysOnly() {
        // 2026-03-02 is a Monday (weekday 2).
        let s = MedSchedule(times: [480], weekdays: [2], start: day(2026, 1, 1), end: nil)
        XCTAssertTrue(s.isScheduled(on: day(2026, 3, 2), calendar: cal))
        XCTAssertFalse(s.isScheduled(on: day(2026, 3, 3), calendar: cal))
        XCTAssertEqual(s.dosesPerDay, 1.0 / 7, accuracy: 0.0001)
    }

    func testDoseStates() {
        let t = day(2026, 3, 4, 9)
        XCTAssertEqual(MedLogic.state(scheduled: t, takenAt: nil, skipped: false, now: t.addingTimeInterval(-3600)), .upcoming)
        XCTAssertEqual(MedLogic.state(scheduled: t, takenAt: nil, skipped: false, now: t.addingTimeInterval(600)), .due)
        XCTAssertEqual(MedLogic.state(scheduled: t, takenAt: nil, skipped: false, now: t.addingTimeInterval(3 * 3600)), .missed)
        XCTAssertEqual(MedLogic.state(scheduled: t, takenAt: nil, skipped: true, now: t), .skipped)
        XCTAssertEqual(MedLogic.state(scheduled: t, takenAt: t, skipped: false, now: t), .taken(t))
    }

    func testDaysLeft() {
        XCTAssertEqual(MedLogic.daysLeft(stock: 20, unitsPerDose: 1, dosesPerDay: 2), 10)
        XCTAssertEqual(MedLogic.daysLeft(stock: 5, unitsPerDose: 2, dosesPerDay: 1), 2)
        XCTAssertNil(MedLogic.daysLeft(stock: nil, unitsPerDose: 1, dosesPerDay: 1))
        XCTAssertNil(MedLogic.daysLeft(stock: 10, unitsPerDose: 1, dosesPerDay: 0))
    }

    func testAdherenceCountsOnlyPastDoses() {
        let now = day(2026, 3, 4, 23)
        let doses: [(scheduled: Date, taken: Bool)] = [
            (day(2026, 3, 4, 9), true), (day(2026, 3, 4, 13), false), (day(2026, 3, 4, 22), false),
        ]
        XCTAssertEqual(MedLogic.adherence(doses, now: now)!, 0.5, accuracy: 0.001)
        XCTAssertNil(MedLogic.adherence([], now: now))
    }

    func testSiriSaysWhichAndHowMany() {
        func m(_ n: String, _ h: Int) -> MedLogic.Marked { .init(name: n, time: day(2026, 3, 5, h)) }
        let label: (Date) -> String = { "\(self.cal.component(.hour, from: $0)):00" }
        XCTAssertEqual(MedLogic.spoken(taken: [m("Metformin", 21)], missed: [], label: label), "Marked Metformin (21:00) as taken.")
        XCTAssertEqual(MedLogic.spoken(taken: [m("B", 21), m("A", 21)], missed: [], label: label), "Marked 2 doses as taken: A (21:00) and B (21:00).")
        XCTAssertEqual(MedLogic.spoken(taken: [], missed: [], label: label), "Nothing is due right now.")
        XCTAssertTrue(MedLogic.spoken(taken: [m("A", 21)], missed: [m("A", 9)], label: label).hasSuffix("Not marked, from earlier today: A (9:00). If you took it, tick it off in Meds."))
    }

    func testListedCoversMidnight() {
        let s = MedSchedule(times: [15, 9 * 60, 23 * 60], weekdays: [], start: day(2026, 1, 1), end: nil)
        func listed(_ now: Date, added: Date? = nil) -> [Date] {
            MedLogic.listed(s, addedAt: added ?? day(2026, 1, 1), now: now, calendar: cal)
        }
        let today = [day(2026, 3, 5).addingTimeInterval(900), day(2026, 3, 5, 9), day(2026, 3, 5, 23)]
        let lastNight = day(2026, 3, 4, 23)
        XCTAssertEqual(listed(day(2026, 3, 5, 12)), today)
        XCTAssertEqual(listed(day(2026, 3, 5).addingTimeInterval(1800)), [lastNight] + today)
        XCTAssertEqual(listed(day(2026, 3, 5, 1)), today, "two hours late: missed")
        XCTAssertEqual(listed(day(2026, 3, 5).addingTimeInterval(1800), added: day(2026, 3, 5)), today)
        XCTAssertEqual(listed(day(2026, 3, 6).addingTimeInterval(-600)), today + [day(2026, 3, 6).addingTimeInterval(900)])
    }

    func testStockLeft() {
        XCTAssertEqual(MedLogic.stockLeft(stock: 0, days: 0), "Out of stock")
        XCTAssertEqual(MedLogic.stockLeft(stock: 1, days: 0), "Less than a day left")
        XCTAssertEqual(MedLogic.stockLeft(stock: 1, days: 0, perDose: 2), "Not enough left for a dose")
        XCTAssertEqual(MedLogic.stockLeft(stock: 2, days: 1), "About 1 day left")
        XCTAssertEqual(MedLogic.stockLeft(stock: 6, days: 3), "About 3 days left")
    }
}

final class MedFormDefaultsTests: XCTestCase {
    func testUsualAndNextTimes() {
        let usual = MedLogic.usualTimes([[510, 1260], [510], [1260, 510]])
        XCTAssertEqual(usual, [510, 1260])
        XCTAssertEqual(MedLogic.nextTime(after: [510], usual: usual), 1260)
        XCTAssertEqual(MedLogic.nextTime(after: [510, 1260], usual: usual), (1260 + 720) % 1440)
        XCTAssertEqual(MedLogic.nextTime(after: [540], usual: []), 1260)
    }

    func testNoteChipsToggle() {
        var note = MedLogic.toggled(note: "", chip: "After food")
        XCTAssertEqual(note, "After food")
        note = MedLogic.toggled(note: note, chip: "With water")
        XCTAssertEqual(note, "After food, with water")
        XCTAssertEqual(MedLogic.toggled(note: note, chip: "After food"), "With water")
    }
}

final class MedCourseTests: XCTestCase {
    func testCourseEndsTheDayAfterItsLastDay() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let last = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 21))!
        XCTAssertFalse(MedLogic.courseEnded(end: last, now: cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 23))!, calendar: cal))
        XCTAssertTrue(MedLogic.courseEnded(end: last, now: cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 0, minute: 5))!, calendar: cal))
        XCTAssertFalse(MedLogic.courseEnded(end: nil, now: .now, calendar: cal))
        // Its 23:30 dose can still be taken at half past midnight.
        XCTAssertFalse(MedLogic.canClose(end: last, now: cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 0, minute: 30))!, calendar: cal))
        XCTAssertTrue(MedLogic.canClose(end: last, now: cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 2, minute: 1))!, calendar: cal))
        XCTAssertFalse(MedLogic.canClose(end: nil, now: .now, calendar: cal))
    }

    func testATakenTimeIsOnTheDayItWasTaken() {
        let cal = Calendar.current
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            cal.date(from: DateComponents(year: 2026, month: 1, day: day, hour: hour, minute: minute))!
        }
        func taken(_ hour: Int, _ minute: Int, dose: Date, now: Date) -> Date {
            // The picker's day says nothing.
            MedLogic.takenTime(like: at(20, hour, minute), dose: dose, now: now)
        }
        XCTAssertEqual(taken(9, 10, dose: at(11, 9), now: at(11, 14)), at(11, 9, 10))
        XCTAssertEqual(taken(0, 20, dose: at(10, 22), now: at(11, 0, 30)), at(11, 0, 20), "after midnight")
        XCTAssertEqual(taken(23, 50, dose: at(10, 22), now: at(11, 0, 30)), at(10, 23, 50))
        XCTAssertEqual(taken(10, 0, dose: at(10, 9), now: at(11, 14)), at(10, 10), "yesterday's, not today at that time")
        XCTAssertEqual(taken(18, 0, dose: at(11, 9), now: at(11, 14)), at(11, 14), "never later than now")
        XCTAssertEqual(taken(22, 5, dose: at(11, 9), now: at(11, 23)), at(11, 22, 5), "very late, not the evening before")
        XCTAssertEqual(taken(23, 0, dose: at(11, 6), now: at(11, 23, 30)), at(11, 23))
        XCTAssertEqual(taken(23, 50, dose: at(11, 0, 30), now: at(11, 8)), at(10, 23, 50), "a little early, before midnight")
        XCTAssertEqual(taken(13, 0, dose: at(11, 22), now: at(11, 23)), at(11, 13), "long before its time")
    }

    func testYesterdaysDosesCanStillBeTicked() {
        let cal = Calendar.current
        func at(_ day: Int, _ hour: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 1, day: day, hour: hour))! }
        let schedule = MedSchedule(times: [540, 1380], weekdays: [], start: at(1, 0), end: nil)
        func list(_ marked: [Date] = [], added: Date? = nil, now: Date) -> [Date] {
            MedLogic.yesterday(schedule, addedAt: added ?? at(1, 0), marked: marked, now: now)
        }
        XCTAssertEqual(list(now: at(11, 8)), [at(10, 9), at(10, 23)])
        XCTAssertEqual(list(now: at(11, 0)), [at(10, 9)], "last night's is still on today's list")
        XCTAssertEqual(list([at(10, 9), at(11, 9)], now: at(11, 12)), [at(10, 9), at(10, 23)])
        XCTAssertEqual(list([at(10, 8)], now: at(11, 12)), [], "its times were changed since")
        XCTAssertEqual(list(added: at(10, 12), now: at(11, 12)), [at(10, 23)], "not from before it was added")
    }
}
