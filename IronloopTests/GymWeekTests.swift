import XCTest
@testable import Ironloop

final class GymWeekTests: XCTestCase {
    /// Two devices, two records of one week: what was used stays used, whichever is later.
    func testUsedWinsOverOpenAndLeft() {
        func change(_ id: String, _ s: WeekChange.State) -> WeekChange { WeekChange(kind: .drop, dayID: "A", exerciseID: id, title: "", reason: "", state: s) }
        let merged = WeekChange.merged(newestFirst: [[change("a", .left), change("b", .open), change("c", .used)], [change("a", .used), change("b", .left), change("c", .left), change("d", .used), change("e", .open)]])
        XCTAssertEqual(merged.map(\.exerciseID), ["a", "b", "c", "d"])
        XCTAssertEqual(merged.map(\.state), [.used, .open, .used, .used])
        XCTAssertEqual(WeekChange.merged(newestFirst: []), [])
    }

    private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Kolkata")!; return c }()
    /// Monday.
    private var week: Date { day(2026, 12, 28) }
    private var before: WeightUnit = .lb

    override func setUp() { before = .current; WeightUnit.current = .kg }
    override func tearDown() { WeightUnit.current = before }

    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    /// Days before the week begins, at six in the evening.
    private func ago(_ n: Int) -> Date { cal.date(byAdding: .day, value: -n, to: week)!.addingTimeInterval(18 * 3600) }

    private func slot(_ id: String, _ sets: Int = 3, _ low: Int = 8, _ high: Int = 12) -> ProgramDay.Slot {
        .init(exerciseID: id, prescription: .init(sets: sets, low: low, high: high), restSeconds: 120)
    }
    private func plan(_ slots: ProgramDay.Slot..., id: String = "A", title: String = "Day A") -> ProgramDay { ProgramDay(id: id, title: title, slots: slots) }

    /// `lifts`: exercise, weight, the reps of each ticked set.
    private func done(_ n: Int, _ lifts: [(String, Double, [Int])], day: String = "A", minutes: Double = 50, planned: [String: Int] = [:]) -> WeekWorkout {
        WeekWorkout(date: ago(n), dayID: day, minutes: minutes,
                    sets: lifts.flatMap { id, w, reps in reps.map { .init(exerciseID: id, result: SetResult(weight: w, reps: $0)) } }, planned: planned)
    }
    private func review(_ log: [WeekWorkout], _ days: ProgramDay..., light: [DateInterval] = []) -> WeekReview? {
        GymWeek.review(log, plan: days, week: week, light: light, unit: .kg, calendar: cal)
    }

    private let bench = "db-bench-press", squat = "goblet-squat", press = "leg-press", row = "seated-cable-row", plank = "plank"

    // MARK: Weeks

    func testWeeksRunFromMondayAndSundayPlansTheNext() {
        XCTAssertEqual(WeekClock.monday(of: day(2026, 12, 28, 9), calendar: cal), week)
        XCTAssertEqual(WeekClock.monday(of: day(2027, 1, 3, 23), calendar: cal), week, "Sunday still belongs to it")
        XCTAssertEqual(WeekClock.planned(day(2026, 12, 27, 8), calendar: cal), week)
        XCTAssertEqual(WeekClock.planned(day(2026, 12, 26, 8), calendar: cal), day(2026, 12, 21))
        XCTAssertEqual(WeekClock.key(week, calendar: cal), "2026-12-28")
        XCTAssertEqual(WeekClock.date("2026-12-28", calendar: cal), week)
        XCTAssertNil(WeekClock.date("soon", calendar: cal))
        var sundayFirst = cal
        sundayFirst.firstWeekday = 1
        XCTAssertEqual(WeekClock.monday(of: day(2027, 1, 3), calendar: sundayFirst), week)
    }

    // MARK: Nothing to say

    func testNoPlanOrNoWorkoutsNoReview() {
        XCTAssertNil(review([], plan(slot(bench))))
        XCTAssertNil(GymWeek.review([done(2, [(bench, 20, [10])])], plan: [], week: week, calendar: cal))
    }

    func testAllGoesWellSaysSoInOneLine() {
        let r = review([done(3, [(bench, 20, [10, 10, 9])]), done(6, [(bench, 20, [9, 9, 9])])], plan(slot(bench)))
        XCTAssertEqual(r?.changes, [])
        XCTAssertEqual(r?.quiet, "Nothing to change this week.")
    }

    func testWhatGoesUpByItselfIsNamedNotProposed() {
        let r = review([done(3, [(bench, 20, [12, 12, 12]), (squat, 20, [10, 10, 10])])], plan(slot(bench), slot(squat)))
        XCTAssertEqual(r?.changes, [])
        XCTAssertTrue(r?.quiet.hasSuffix("goes up by itself.") ?? false, r?.quiet ?? "")
    }

    func testAfterABreakNothingIsProposed() {
        let r = review([done(16, [(bench, 40, [5, 5, 5])]), done(19, [(bench, 40, [5, 5, 5])])], plan(slot(bench)))
        XCTAssertEqual(r?.changes, [])
        XCTAssertNotNil(r?.note)
    }

    func testThisWeeksWorkoutsDontMoveIt() {
        let log = [done(3, [(bench, 40, [10, 9, 6])]), done(6, [(bench, 40, [10, 9, 7])])]
        let later = WeekWorkout(date: week.addingTimeInterval(86400), dayID: "A", sets: [.init(exerciseID: bench, result: .init(weight: 60, reps: 12))])
        XCTAssertEqual(review(log + [later], plan(slot(bench)))?.changes, review(log, plan(slot(bench)))?.changes)
    }

    // MARK: Lifts

    func testMissedTheLastSetTwiceStays() {
        let r = review([done(3, [(bench, 40, [10, 9, 6])]), done(6, [(bench, 40, [10, 9, 7])])], plan(slot(bench)))
        XCTAssertEqual(r?.changes.map(\.kind), [.hold])
        XCTAssertEqual(r?.changes.first?.weight, 40)
        XCTAssertTrue(r?.changes.first?.title.hasSuffix(": stay at 40 kg") ?? false)
        XCTAssertEqual(r?.changes.first?.reason, "You missed the last set twice.")
    }

    /// 10 kg logged before is 22 lb, which no dumbbell has: the proposal names the 20 lb the Gym page plans.
    func testStaysAtTheWeightTheGymPagePlans() {
        let log = [done(3, [(bench, 10, [10, 9, 6])]), done(6, [(bench, 10, [10, 9, 7])])]
        let c = GymWeek.review(log, plan: [plan(slot(bench))], week: week, unit: .lb, calendar: cal)?.changes.first
        XCTAssertTrue(c?.title.hasSuffix(": stay at 20 lb") ?? false, c?.title ?? "nothing proposed")
        let planned = WeekEffect().target(for: slot(bench), history: log.map { ($0.date, $0.done(bench)) }, increment: WeightUnit.lb.kg(5), now: week, unit: .lb, calendar: cal)
        XCTAssertEqual(planned.weight, c?.weight ?? 0, accuracy: 0.001)
    }

    func testMissedOnceIsJustADay() {
        XCTAssertEqual(review([done(3, [(bench, 40, [10, 9, 6])]), done(6, [(bench, 40, [10, 9, 8])])], plan(slot(bench)))?.changes, [])
    }

    func testFellShortTwiceStepsBack() {
        let r = review([done(3, [(bench, 40, [7, 6, 5])]), done(6, [(bench, 40, [7, 7, 6])])], plan(slot(bench)))
        XCTAssertEqual(r?.changes.map(\.kind), [.lighter])
        let w = r?.changes.first?.weight ?? 0
        XCTAssertLessThan(w, 40)
        XCTAssertGreaterThanOrEqual(w, 34)
    }

    func testStandingStillStepsBackOnceNotForEver() {
        let flat = [3, 6, 10, 13, 17].map { done($0, [(bench, 40, [9, 9, 9])]) }
        let r = review(flat, plan(slot(bench)))
        XCTAssertEqual(r?.changes.map(\.kind), [.lighter])
        XCTAssertTrue(r?.changes.first?.reason.hasPrefix("It hasn't gone up in 4 workouts.") ?? false, r?.changes.first?.reason ?? "")
        // Stepped back to 36 and climbing: left alone, though 40 is still the best.
        let back = [done(3, [(bench, 36, [10, 10, 10])]), done(6, [(bench, 36, [9, 9, 9])])] + [10, 13, 17, 20].map { done($0, [(bench, 40, [9, 9, 9])]) }
        XCTAssertEqual(review(back, plan(slot(bench)))?.changes, [])
        let first = [done(3, [(bench, 36, [9, 9, 9])])] + [10, 13, 17, 20].map { done($0, [(bench, 40, [9, 9, 9])]) }
        XCTAssertEqual(review(first, plan(slot(bench)))?.changes, [])
    }

    func testABiggerStepOnlyWhenItIsSafe() {
        func easy(_ id: String, _ w: Double) -> WeekReview? { review([done(3, [(id, w, [14, 14, 14])]), done(6, [(id, w - 2.5, [12, 12, 12])])], plan(slot(id))) }
        let up = easy(press, 100)?.changes.first
        XCTAssertEqual(up?.kind, .heavier)
        XCTAssertLessThanOrEqual(up?.weight ?? 999, 110)
        XCTAssertGreaterThan(up?.weight ?? 0, 100)
        XCTAssertEqual(easy(bench, 20)?.changes, [], "two steps on a light dumbbell would be a jump")
        XCTAssertEqual(easy("db-romanian-deadlift", 100)?.changes, [], "not for the lower back")
    }

    func testNoProposalEverGoesUpMoreThanATenth() {
        for id in [press, bench, squat, row, "barbell-back-squat", "db.Smith_Machine_Squat"] {
            for w in stride(from: 2.5, through: 200, by: 2.5) {
                let r = review([done(3, [(id, w, [30, 30, 30])]), done(6, [(id, w, [20, 20, 20])])], plan(slot(id)))
                for c in r?.changes ?? [] { XCTAssertLessThanOrEqual(c.weight ?? 0, w * 1.1 + 0.001, "\(id) at \(w)") }
            }
        }
    }

    func testBodyweightAndTimedExercisesHaveNoWeightProposals() {
        XCTAssertEqual(review([done(3, [(plank, 0, [20, 20, 20])]), done(6, [(plank, 0, [20, 20, 20])])], plan(slot(plank, 3, 30, 45)))?.changes, [])
    }

    // MARK: The plan's days

    func testAlwaysSwappedIsProposedAsThePlan() {
        let hack = "db.Hack_Squat"
        let log = [3, 6, 10].map { done($0, [(hack, 50, [10, 10, 10 - $0 % 2]), (row, 30, [10, 10, 10])], planned: [press: 3, row: 3]) }
        let c = review(log, plan(slot(press), slot(row)))?.changes.first { $0.kind == .swap }
        XCTAssertEqual(c?.exerciseID, press)
        XCTAssertEqual(c?.other, hack)
        XCTAssertEqual(c?.reason, "You swapped it the last 3 times.")
    }

    func testAnExerciseJustPutInIsNotCalledSwapped() {
        // The plan now has a leg press; until last week it had the hack squat, and that was done.
        let log = [3, 6, 10].map { done($0, [("db.Hack_Squat", 50, [10, 10, 9]), (row, 30, [10, 10, 9])]) }
        XCTAssertNil(review(log, plan(slot(press), slot(row)))?.changes.first { $0.kind == .swap || $0.kind == .drop })
    }

    func testSetsLeftOut() {
        let log = [3, 6].map { done($0, [(bench, 20, [10, 10]), (row, 30, [10, 10, 10]), (squat, 20, [9, 9, 9])], planned: [bench: 3, row: 3, squat: 3]) }
        let r = review(log, plan(slot(bench), slot(row), slot(squat)))
        XCTAssertEqual(r?.changes.map(\.kind), [.fewerSets])
        XCTAssertEqual(r?.changes.first?.cuts, [.init(exerciseID: bench, from: 3, to: 2)])
        // Already two: nothing left to take.
        XCTAssertEqual(review(log, plan(slot(bench, 2), slot(row), slot(squat)))?.changes, [])
        // A set added since then was never asked for.
        let two = [3, 6].map { done($0, [(bench, 20, [10, 10]), (row, 30, [10, 10, 10]), (squat, 20, [9, 9, 9])], planned: [bench: 2, row: 3, squat: 3]) }
        XCTAssertEqual(review(two, plan(slot(bench), slot(row), slot(squat)))?.changes, [])
    }

    func testStoppedEarlyMakesTheWholeDayShorter() {
        let days = plan(slot(squat), slot(bench), slot(row), slot(press), slot(plank, 3, 30, 45))
        let log = [3, 6].map { done($0, [(squat, 20, [10, 10, 9]), (bench, 20, [10, 10, 9]), (row, 30, [9])], minutes: 32,
                                    planned: [squat: 3, bench: 3, row: 3, press: 3, plank: 3]) }
        let r = review(log, days)
        XCTAssertEqual(r?.changes.map(\.kind), [.shorter], "one proposal, not one for each exercise")
        let cuts = r?.changes.first?.cuts ?? []
        XCTAssertFalse(cuts.isEmpty)
        XCTAssertTrue(cuts.allSatisfy { $0.to >= 2 && $0.to < $0.from })
        XCTAssertLessThan(GymPlan.estimatedMinutes(GymWeek.apply(cuts, to: days)), GymPlan.estimatedMinutes(days))
        // Once is a busy day.
        XCTAssertEqual(review([log[0], done(6, [(squat, 20, [10, 10, 9]), (bench, 20, [10, 10, 9]), (row, 30, [9, 9, 9]), (press, 80, [9, 9, 9]), (plank, 0, [30, 30, 30])])], days)?
            .changes.filter { $0.kind == .shorter }, [])
    }

    func testLeftOutForGood() {
        let log = [3, 6, 10].map { done($0, [(squat, 20, [10, 10, 9]), (bench, 20, [10, 10, 9]), (row, 30, [9, 9, 9])], planned: [squat: 3, bench: 3, row: 3, plank: 3]) }
        let r = review(log, plan(slot(squat), slot(bench), slot(row), slot(plank, 3, 30, 45)))
        XCTAssertEqual(r?.changes.map(\.kind), [.drop])
        XCTAssertTrue(r?.changes.first?.reason.contains("only core exercise") ?? false)
        XCTAssertEqual(r?.changes.first?.was?.order, 3)
    }

    func testThePassedOverDayComesFirst() {
        let legs = plan(slot(press), id: "L", title: "Legs"), push = plan(slot(bench), id: "P", title: "Push"), pull = plan(slot(row), id: "U", title: "Pull")
        let log = [done(2, [(bench, 20, [10, 10, 9])], day: "P"), done(4, [(row, 30, [10, 10, 9])], day: "U"), done(6, [(bench, 20, [10, 9, 9])], day: "P"),
                   done(12, [(press, 80, [10, 10, 9])], day: "L")]
        let r = review(log, legs, push, pull)
        XCTAssertEqual(r?.changes.map(\.kind), [.start])
        XCTAssertEqual(r?.changes.first?.title, "Start the week with Legs")
        // In turn: nothing was passed over.
        XCTAssertEqual(review(Array(log.dropLast()) + [done(7, [(press, 80, [10, 10, 9])], day: "L")], legs, push, pull)?.changes, [])
    }

    // MARK: A lighter week

    private func steady(_ weeks: Int) -> [WeekWorkout] {
        // A little more every time, so nothing else is worth a word.
        (0..<weeks * 2).map { i in done(3 + (i / 2) * 7 + (i % 2) * 3, [(bench, 20 + Double(weeks * 2 - i) * 2.5, [10, 10, 10])]) }
    }

    func testALighterWeekIsDueAfterEight() {
        XCTAssertEqual(review(steady(7), plan(slot(bench)))?.changes, [])
        let r = review(steady(8), plan(slot(bench)))
        XCTAssertEqual(r?.changes.map(\.kind), [.deload])
        XCTAssertTrue(r?.changes.first?.reason.hasPrefix("8 weeks of training without a break. ") ?? false)
    }

    func testAnEarlierLighterWeekStartsTheCountAgain() {
        let light = DateInterval(start: ago(28), duration: 6 * 86400)
        XCTAssertEqual(review(steady(9), plan(slot(bench)), light: [light])?.changes, [])
    }

    func testStuckLiftsBringItForward() {
        let log = (0..<10).map { i in done(3 + (i / 2) * 7 + (i % 2) * 3, [(bench, 40, [9, 9, 9]), (row, 50, [9, 9, 9])]) }
        let r = review(log, plan(slot(bench), slot(row)))
        XCTAssertEqual(r?.changes.map(\.kind), [.deload], "it stands for the lifts: none is lowered twice")
        XCTAssertTrue(r?.changes.first?.reason.contains("have stopped going up") ?? false, r?.changes.first?.reason ?? "")
    }

    // MARK: All together

    func testAtMostFiveAndOneForEachExercise() {
        let ids = [bench, squat, press, row, "db-shoulder-press", "lat-pulldown", "leg-curl"]
        let slots = ids.map { slot($0) }
        let log = [3, 6].map { n in done(n, ids.map { ($0, 40, [7, 6, 5]) }) }
        let r = review(log, ProgramDay(id: "A", title: "A", slots: slots))
        XCTAssertEqual(r?.changes.count, GymWeek.most)
        XCTAssertEqual(Set(r?.changes.map(\.id) ?? []).count, GymWeek.most)
    }

    func testFewerWorkoutsThanUsualIsSaidWithoutScolding() {
        let log = [2] + [8, 10, 12, 15, 17, 19, 22, 24, 26, 29, 31, 33]
        let r = review(log.map { done($0, [(bench, 20, [10, 10, 9])]) }.enumerated().map { i, w in
            WeekWorkout(date: w.date, dayID: "A", minutes: 50, sets: (0..<3).map { _ in .init(exerciseID: bench, result: .init(weight: 20 + Double(20 - i), reps: 10)) })
        }, plan(slot(bench)))
        XCTAssertEqual(r?.note, "One workout last week instead of about 3. There is nothing to catch up: the plan just goes on.")
    }

    func testABadDayIsForTheCoachNotForTheRules() {
        let good = done(6, [(bench, 40, [10, 10, 10]), (squat, 40, [10, 10, 10]), (row, 40, [10, 10, 10])])
        let bad = done(3, [(bench, 40, [6, 5, 5]), (squat, 40, [6, 5, 5]), (row, 40, [6, 5, 5])])
        let r = review([bad, good], plan(slot(bench), slot(squat), slot(row)))
        XCTAssertEqual(r?.changes, [])
        XCTAssertEqual(r?.unusual, ["On Friday 3 of 3 lifts fell short that had gone well the time before."])
    }

    func testTheCoachIsAskedForWordsOnly() {
        var r = WeekReview(week: week, changes: [WeekChange(kind: .hold, exerciseID: bench, weight: 40, title: "Bench: stay at 40 kg", reason: "You missed the last set twice.")])
        r.unusual = ["The first workout after 11 days off."]
        let q = GymWeek.question(r)
        XCTAssertTrue(q.contains("1. Bench: stay at 40 kg. You missed the last set twice."))
        XCTAssertTrue(q.contains("11 days off") && q.contains("don't give any other weights"))
        XCTAssertTrue(GymWeek.asksCoach(r))
        XCTAssertFalse(GymWeek.asksCoach(WeekReview(week: week, changes: [])))
    }

    // MARK: What accepting does

    private func used(_ kind: WeekChange.Kind, _ id: String? = nil, day d: String? = nil, weight: Double? = nil, at: Date) -> WeekChange {
        WeekChange(kind: kind, dayID: d, exerciseID: id, weight: weight, title: "", reason: "", state: .used, at: at)
    }
    private func effect(_ c: WeekChange..., on now: Date) -> WeekEffect { .of([(week, c)], now: now, calendar: cal) }
    private func target(_ e: WeekEffect, _ history: [(Date, Double, [Int])], on now: Date, id: String? = nil) -> Target {
        let log = history.map { h in (date: h.0, sets: h.2.map { SetResult(weight: h.1, reps: $0) }) }
        return e.target(for: slot(id ?? bench), history: log, increment: 2.5, now: now, unit: .kg, calendar: cal)
    }

    func testOnlyAcceptedOnesCountAndOnlyThisWeek() {
        let sunday = day(2026, 12, 27, 20), tuesday = day(2026, 12, 29, 18)
        var open = used(.hold, bench, weight: 40, at: sunday)
        open.state = .left
        XCTAssertEqual(effect(open, on: tuesday), WeekEffect())
        let hold = used(.hold, bench, weight: 40, at: sunday)
        XCTAssertEqual(effect(hold, on: tuesday).lifts[bench]?.weight, 40)
        XCTAssertEqual(effect(hold, on: sunday.addingTimeInterval(60)).lifts.count, 1, "from the moment it is accepted")
        XCTAssertEqual(effect(hold, on: day(2027, 1, 4, 1)).lifts.count, 0, "over with the week")
    }

    func testHeldWeightStaysAllWeek() {
        let at = day(2026, 12, 27, 20), tuesday = day(2026, 12, 29, 18), friday = day(2027, 1, 1, 18)
        let e = effect(used(.hold, bench, weight: 40, at: at), on: tuesday)
        // Without it a second miss would take the weight down.
        let missed = [(ago(3), 40.0, [10, 9, 6]), (ago(6), 40.0, [10, 9, 7])]
        XCTAssertEqual(target(WeekEffect(), missed, on: tuesday).reason, .deload)
        XCTAssertEqual(target(e, missed, on: tuesday), Target(weight: 40, reps: 8, reason: .planHold))
        // Done in full on Tuesday: it still doesn't go up on Friday.
        let full = [(tuesday, 40.0, [12, 12, 12])] + missed
        XCTAssertEqual(target(WeekEffect(), full, on: friday).weight, 42.5)
        XCTAssertEqual(target(effect(used(.hold, bench, weight: 40, at: at), on: friday), full, on: friday).weight, 40)
    }

    func testLighterCountsOnceThenBuildsUp() {
        let at = day(2026, 12, 27, 20), tuesday = day(2026, 12, 29, 18), friday = day(2027, 1, 1, 18)
        let e = effect(used(.lighter, bench, weight: 35, at: at), on: tuesday)
        XCTAssertEqual(target(e, [(ago(3), 40, [9, 9, 9])], on: tuesday), Target(weight: 35, reps: 8, reason: .planLighter))
        XCTAssertEqual(target(e, [(tuesday, 35, [12, 12, 12]), (ago(3), 40, [9, 9, 9])], on: friday).weight, 37.5)
    }

    func testABiggerStepIsDroppedWhenItIsNoLongerSafe() {
        let at = day(2026, 12, 27, 20), tuesday = day(2026, 12, 29, 18)
        let e = effect(used(.heavier, press, weight: 105, at: at), on: tuesday)
        XCTAssertEqual(target(e, [(ago(3), 100, [14, 14, 14])], on: tuesday, id: press), Target(weight: 105, reps: 8, reason: .planHeavier))
        XCTAssertLessThan(target(e, [(ago(3), 80, [14, 14, 14])], on: tuesday, id: press).weight, 100, "from another weight it would be a jump")
        XCTAssertEqual(target(e, [(ago(20), 100, [14, 14, 14])], on: tuesday, id: press).reason, .returning, "after a break it starts lighter whatever was accepted")
    }

    func testALighterWeekDoesNotCompoundAndEndsWhereYouWere() {
        let at = day(2026, 12, 27, 20), tuesday = day(2026, 12, 29, 18), friday = day(2027, 1, 1, 18), next = day(2027, 1, 5, 18)
        let change = used(.deload, at: at)
        let stuck = [(ago(3), 50.0, [7, 7, 6]), (ago(6), 50.0, [7, 7, 6])]
        XCTAssertEqual(target(effect(change, on: tuesday), stuck, on: tuesday), Target(weight: 45, reps: 8, reason: .lightWeek))
        let during = [(tuesday, 45.0, [8, 8])] + stuck
        XCTAssertEqual(target(effect(change, on: friday), during, on: friday).weight, 45, "a tenth less once, not again on Friday")
        let after = target(effect(change, on: next), [(friday, 45.0, [8, 8])] + during, on: next)
        XCTAssertEqual(after, Target(weight: 50, reps: 8, reason: .repeatWeight), "back to the old weight, not down from there")
        // Every exercise has a set less, but never under two.
        let day = plan(slot(bench), slot(squat, 2), slot(plank, 1, 30, 45))
        XCTAssertEqual(effect(change, on: tuesday).program(day, now: tuesday).slots.map(\.prescription.sets), [2, 2, 1])
        XCTAssertEqual(effect(change, on: next).program(day, now: next), day)
    }

    func testWithoutChangesTargetsAreWhatTheyWere() {
        let now = day(2026, 12, 29, 18)
        for (w, reps) in [(20.0, [12, 12, 12]), (20, [10, 9, 9]), (20, [7, 7, 7]), (0, [8, 8, 8])] {
            let t = Progression.next(for: slot(bench).prescription, increment: 2.5, last: reps.map { SetResult(weight: w, reps: $0) }, previousMissed: false, daysSinceLast: 4)
            XCTAssertEqual(target(WeekEffect(), [(ago(3), w, reps)], on: now), t)
        }
        XCTAssertEqual(target(WeekEffect(), [], on: now).reason, .firstTime)
    }

    func testSurvivesStoring() throws {
        var c = WeekChange(kind: .drop, dayID: "A", exerciseID: plank, title: "t", reason: "r", was: .init(sets: 3, low: 30, high: 45, rest: 60, order: 4))
        c.state = .used
        c.at = week
        XCTAssertEqual(try JSONDecoder().decode([WeekChange].self, from: JSONEncoder().encode([c])), [c])
    }
}
