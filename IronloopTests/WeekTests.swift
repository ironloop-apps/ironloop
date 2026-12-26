import XCTest
@testable import Ironloop

final class WeekTests: XCTestCase {
    private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Kolkata")!; return c }()
    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))! }
    private var monday: Date { day(2026, 12, 21) }
    /// Sunday evening.
    private var now: Date { day(2026, 12, 27, 19) }
    private func d(_ n: Int, _ h: Int = 9) -> Date { cal.date(byAdding: .day, value: n, to: monday)!.addingTimeInterval(Double(h) * 3600) }

    private let india = Locale(identifier: "en_IN"), us = Locale(identifier: "en_US")
    private func page(_ l: WeekLook, now: Date? = nil, locale: Locale? = nil) -> WeekPage {
        WeekLogic.page(l, now: now ?? self.now, unit: .kg, calendar: cal, locale: locale ?? india)
    }
    /// The spaces around the dash differ from one iOS to the next, their width too.
    private func span(_ monday: Date, _ locale: Locale) -> String {
        WeekLogic.span(monday, calendar: cal, locale: locale).filter { !$0.isWhitespace }
    }
    private func line(_ l: WeekLook, _ area: String, now: Date? = nil) -> WeekLine? { page(l, now: now).lines.first { $0.area == area } }
    private func meal(_ date: Date, _ kcal: Double?, _ protein: Double? = nil, eaten: Bool = true) -> MealFacts {
        MealFacts(date: date, slot: .lunch, title: "x", eaten: eaten, nutrition: MealNutrition(kcal: kcal, protein: protein))
    }

    // MARK: Which week

    func testSundayLooksBackOnTheWeekThatEndsToday() {
        XCTAssertEqual(WeekLogic.reported(day(2026, 12, 27, 0, 5), calendar: cal), monday)
        XCTAssertEqual(WeekLogic.reported(day(2026, 12, 28, 8), calendar: cal), monday)
        XCTAssertEqual(WeekLogic.reported(day(2026, 12, 26, 23), calendar: cal), day(2026, 12, 14), "on Saturday the last whole week")
    }

    func testSpan() {
        XCTAssertEqual(span(monday, india), "21–27December")
        XCTAssertEqual(span(monday, us), "December21–27")
        XCTAssertEqual(span(day(2026, 11, 30), india), "30November–6December")
        XCTAssertEqual(span(day(2026, 11, 30), us), "November30–December6")
        XCTAssertEqual(span(day(2026, 12, 28), india), "28Dec2026–3Jan2027")
        XCTAssertEqual(span(day(2026, 12, 28), us), "Dec28,2026–Jan3,2027")
    }

    // MARK: The reminder

    func testTheReminderComesOnceASunday() {
        let at7 = day(2026, 12, 27, 19)
        XCTAssertEqual(WeekLogic.reminder(minutes: 19 * 60, seen: nil, now: day(2026, 12, 23), calendar: cal), at7)
        XCTAssertEqual(WeekLogic.reminder(minutes: 19 * 60, seen: "2026-12-14", now: day(2026, 12, 27, 18, 59), calendar: cal), at7)
        XCTAssertEqual(WeekLogic.reminder(minutes: 19 * 60, seen: nil, now: at7, calendar: cal), day(2027, 1, 3, 19), "over for today")
        XCTAssertEqual(WeekLogic.reminder(minutes: 19 * 60, seen: "2026-12-21", now: day(2026, 12, 27, 12), calendar: cal), day(2027, 1, 3, 19), "looked at already: quiet tonight")
        XCTAssertEqual(WeekLogic.reminder(minutes: 20 * 60 + 30, seen: nil, now: day(2026, 12, 27, 19), calendar: cal), day(2026, 12, 27, 20, 30))
    }

    // MARK: Nothing

    func testAnEmptyWeekHasNoLines() {
        XCTAssertTrue(page(WeekLook(monday: monday)).isEmpty)
        var bills = WeekLook(monday: monday)
        bills.bills = [.init(name: "Card A", due: d(8))]
        XCTAssertTrue(page(bills).isEmpty, "bills alone are nothing to look back on")
    }

    // MARK: Training

    private func workouts(_ days: [Int], minutes: Double = 50) -> [WeekLook.Workout] { days.map { .init(date: d($0, 18), minutes: minutes, sets: 12) } }

    func testTrainingAgainstWhatIsUsual() {
        var l = WeekLook(monday: monday)
        l.workouts = workouts([0, 2, 4]) + workouts([-3, -7, -10, -14, -17, -21])
        XCTAssertEqual(line(l, "gym")?.value, "3 workouts")
        XCTAssertEqual(line(l, "gym")?.detail, "Usually about 2 · 2 h 30 min in all")
        l.workouts = workouts([-3, -7, -10, -14, -17, -21])
        XCTAssertEqual(line(l, "gym")?.value, "No workout")
        l.workouts = workouts([0])
        XCTAssertEqual(line(l, "gym")?.detail, "50 min in all", "nothing is usual yet")
        l.workouts = workouts([-60])
        XCTAssertNil(line(l, "gym"), "someone who stopped long ago isn't told every week")
    }

    func testAForgottenOpenWorkoutDoesNotCountItsHours() {
        var l = WeekLook(monday: monday)
        l.workouts = workouts([0]) + workouts([2], minutes: 900)
        XCTAssertEqual(line(l, "gym")?.detail, "50 min in all")
    }

    func testHeaviestOnlyWhenThereWasALighterOneBefore() {
        var l = WeekLook(monday: monday)
        l.workouts = [.init(date: d(1), minutes: 0, sets: 3, tops: ["Squat": 24, "Bench": 20, "New lift": 80]), .init(date: d(-5), minutes: 0, sets: 3, tops: ["Squat": 22, "Bench": 20])]
        XCTAssertEqual(line(l, "gym")?.detail, "Heaviest so far: Squat 24 kg")
    }

    // MARK: Doses

    func testDosesOfDaysBeforeTheTimeWasChanged() {
        let days = (0..<4).map { [d($0, 9), d($0, 20)] }
        // Moved from 8 to 9 on Wednesday. On Tuesday the evening one was forgotten.
        let marked = [d(0, 8), d(0, 20), d(2, 9)]
        XCTAssertEqual(WeekLogic.due(days, marked: marked, calendar: cal), [d(0, 20), d(1, 9), d(1, 20), d(2, 9), d(2, 20), d(3, 9), d(3, 20)])
        // One a day at another time then: only what was marked counts.
        XCTAssertEqual(WeekLogic.due([[d(0, 9)], [d(1, 9)]], marked: [d(0, 8)], calendar: cal), [d(1, 9)])
        XCTAssertEqual(WeekLogic.due([[d(0, 9)], []], marked: [], calendar: cal), [d(0, 9)])
    }

    // MARK: Weight

    func testWeightAgainstTheLastBefore() {
        var l = WeekLook(monday: monday)
        l.weights = [.init(date: d(-3), kg: 73.84), .init(date: d(1), kg: 73.4), .init(date: d(5), kg: 73.1)]
        XCTAssertEqual(line(l, "body")?.value, "73.1 kg")
        XCTAssertEqual(line(l, "body")?.detail, "0.7 kg less than on 18 Dec")
        XCTAssertEqual(page(l, locale: us).lines.first { $0.area == "body" }?.detail, "0.7 kg less than on Dec 18")
        l.weights = [.init(date: d(-3), kg: 73.12), .init(date: d(1), kg: 73.08)]
        XCTAssertEqual(line(l, "body")?.detail, "The same as on 18 Dec")
        l.weights = [.init(date: d(-90), kg: 80), .init(date: d(1), kg: 73)]
        XCTAssertEqual(line(l, "body")?.detail, "", "too long ago to compare")
        l.weights = [.init(date: d(-3), kg: 73)]
        XCTAssertNil(line(l, "body"), "not weighed this week: nothing to say")
    }

    // MARK: Food

    func testFoodAveragesOnlyFullDays() {
        var l = WeekLook(monday: monday)
        l.meals = [meal(d(0), 900, 40), meal(d(0, 20), 953, 40), meal(d(1), 900, 44), meal(d(1, 20), 947, 40), meal(d(2), 80), meal(d(3), 700, eaten: false)]
        l.proteinTarget = 100
        XCTAssertEqual(line(l, "meals")?.value, "About 1,850 kcal a day")
        XCTAssertEqual(line(l, "meals")?.detail, "About 82 g protein of 100 · 3 of 7 days logged")
        l.meals = [meal(d(0), 900), meal(d(0, 20), 900)]
        XCTAssertEqual(line(l, "meals")?.value, "2 meals logged")
        l.meals = [meal(d(3), 700, eaten: false)]
        XCTAssertNil(line(l, "meals"), "planned isn't eaten")
    }

    func testFoodAgainstTheWeekBefore() {
        var l = WeekLook(monday: monday)
        l.meals = [0, 1].flatMap { [meal(d($0), 1000), meal(d($0, 20), 1000)] } + [-3, -4].flatMap { [meal(d($0), 900), meal(d($0, 20), 893)] }
        XCTAssertTrue(line(l, "meals")?.detail.contains("1,790 kcal the week before") ?? false)
    }

    // MARK: Sleep

    func testSleepAddsUpAsShown() {
        var l = WeekLook(monday: monday)
        l.nights = [d(0, 0): 7.05, d(1, 0): 7.1, d(-2, 0): 7.4, d(-3, 0): 7.45]
        XCTAssertEqual(line(l, "sleep")?.value, "7 h 5 min a night")
        XCTAssertEqual(line(l, "sleep")?.detail, "2 nights · 20 min less than the week before")
        l.nights = [d(0, 0): 7]
        XCTAssertNil(line(l, "sleep"), "one night is no week")
        l.nights = nil
        XCTAssertNil(line(l, "sleep"))
    }

    func testANightWrittenTwiceCountsOnce() {
        let night = SleepLogic.nights([(day(2026, 12, 21, 23), day(2026, 12, 22, 3)), (day(2026, 12, 22, 2), day(2026, 12, 22, 6)), (day(2026, 12, 21, 23, 30), day(2026, 12, 22, 1)),
                                       (day(2026, 12, 22, 7), day(2026, 12, 22, 8))], calendar: cal)
        XCTAssertEqual(night, [day(2026, 12, 22): 8])
        XCTAssertEqual(SleepLogic.nights([(day(2026, 12, 22, 0, 30), day(2026, 12, 22, 7))], calendar: cal), [day(2026, 12, 22): 6.5], "asleep after midnight is the same night")
        XCTAssertTrue(SleepLogic.nights([(day(2026, 12, 22, 1), day(2026, 12, 22, 2)), (day(2026, 12, 23, 5), day(2026, 12, 23, 1))], calendar: cal).isEmpty)
    }

    // MARK: Medicines

    func testMedicinesAreCountsAndUpcomingOnesDontCount() {
        var l = WeekLook(monday: monday)
        l.doses = (0..<7).map { .init(at: d($0, 8), taken: $0 != 2 && $0 != 3, skipped: $0 == 3) } + [.init(at: d(6, 22), taken: false), .init(at: d(-1, 8), taken: true)]
        XCTAssertEqual(line(l, "meds")?.value, "5 of 7 doses taken")
        XCTAssertEqual(line(l, "meds")?.detail, "1 skipped · 1 not marked")
        l.doses = [.init(at: d(0), taken: false), .init(at: d(1), taken: false)]
        XCTAssertNil(line(l, "meds"), "never ticked isn't the same as not taken")
    }

    // MARK: Habits

    func testHabitsCountPlannedDaysAndNotTheOpenToday() {
        var l = WeekLook(monday: monday)
        let made = d(-20)
        l.habits = [.init(name: "Water", weekdays: [], created: made, done: Set([0, 1, 2, 4].map { d($0, 0) })),
                    .init(name: "Read", weekdays: [2, 4, 6], created: made, done: [d(0, 0)]),
                    .init(name: "New", weekdays: [], created: d(5), done: [])]
        XCTAssertEqual(line(l, "habits")?.value, "5 of 10 done")
        XCTAssertEqual(line(l, "habits")?.detail, "Water 4 of 6 · Read 1 of 3 · New 0 of 1")
    }

    // MARK: Bills and the next step

    private func bill(_ name: String, _ n: Int, _ amount: Double? = nil, auto: Bool = false, overdue: Bool = false) -> WeekLook.Bill {
        .init(name: name, due: d(n, 0), amount: amount, autoPays: auto, overdue: overdue)
    }

    func testBillsAreNamedOnThePageButOnlyCountedForTheAssistant() {
        var l = WeekLook(monday: monday)
        l.bills = [bill("Card B", 9, 6200), bill("Card A", 8, 118450), bill("Music", 10, 99, auto: true), bill("Water", 12)]
        let line = line(l, "dues")
        XCTAssertEqual(line?.value, "4 bills")
        XCTAssertEqual(line?.detail, "Card A Tue ₹1,18,450 · Card B Wed ₹6,200 · Music Thu ₹99 pays itself · 1 more")
        XCTAssertEqual(line?.told, "Coming week: 4 bills due")
        XCTAssertFalse(page(l).facts.joined().contains("Card"))
    }

    func testAtMostTwoStepsThePressingFirst() {
        var l = WeekLook(monday: monday)
        l.bills = [bill("Card A", 8, 6200), bill("Card B", 11)]
        l.ahead = WeekAhead(gymChanges: 3, medsLow: 1, expiring: 2, plannedMeals: 0, plansMeals: true)
        XCTAssertEqual(page(l).steps.map(\.area), ["dues", "meds"])
        XCTAssertEqual(page(l).steps.first?.reason, "Due Tuesday · ₹6,200 · 1 more this week")
        XCTAssertFalse(page(l).steps[1].reason.contains("Vitamin"))
        // A bill at the end of the week can wait behind the rest.
        l.bills = [bill("Card B", 12)]
        XCTAssertEqual(page(l).steps.map(\.area), ["meds", "gym"])
        l.bills = [bill("Music", 8, auto: true)]
        l.ahead = WeekAhead()
        XCTAssertEqual(page(l).steps, [], "what pays itself is no task")
        l.bills = [bill("Card C", -4, overdue: true)]
        XCTAssertTrue(page(l).steps.first?.reason.hasPrefix("Overdue") ?? false)
    }

    func testAHabitThatRarelyHappensIsNoReproach() {
        var l = WeekLook(monday: monday)
        l.habits = [.init(name: "Read", weekdays: [2, 4, 6], created: d(-20), done: [d(0, 0)])]
        XCTAssertEqual(page(l).steps, [WeekStep(area: "habits", title: "Read", reason: "1 of 3 days. Other days may suit it better")])
    }

    func testPastWeeksHaveNoNextSteps() {
        var l = WeekLook(monday: day(2026, 12, 14))
        l.ahead.medsLow = 1
        l.weights = [.init(date: day(2026, 12, 15), kg: 73)]
        XCTAssertEqual(page(l).steps, [])
        XCTAssertFalse(page(l).isEmpty)
    }

    // MARK: Facts

    func testFactsAreTheLinesAsShown() {
        var l = WeekLook(monday: monday)
        l.weights = [.init(date: d(-3), kg: 73.8), .init(date: d(5), kg: 73.1)]
        XCTAssertEqual(page(l).facts, ["Week: \(WeekLogic.span(monday))", "Weight: 73.1 kg. 0.7 kg less than on 18 Dec"])
    }
}
