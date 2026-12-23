import XCTest
@testable import Ironloop

final class GymCoachTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    /// A fixed morning, in UTC.
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func daysAgo(_ n: Double) -> Date { now.addingTimeInterval(-n * 86400) }

    private func workout(_ n: Double, _ lifts: [(String, Int)], weight: Double = 20, reps: Int = 10, day: String = "free") -> DoneWorkout {
        DoneWorkout(date: daysAgo(n), dayID: day, sets: lifts.flatMap { id, count in
            (0..<count).map { _ in DoneWorkout.DoneSet(exerciseID: id, result: SetResult(weight: weight, reps: reps)) }
        })
    }

    private func slot(_ id: String) -> ProgramDay.Slot { .init(exerciseID: id, prescription: .init(sets: 3, low: 8, high: 12)) }

    func testPressesAlsoCountForShouldersAndArms() {
        let credit = Dictionary(uniqueKeysWithValues: GymCoach.credit(for: "db-bench-press").map { ($0.area, $0.sets) })
        XCTAssertEqual(credit, [.chest: 1, .shoulders: 0.5, .arms: 0.5])
        XCTAssertEqual(GymCoach.credit(for: "goblet-squat").map(\.area), [.legs])
        XCTAssertTrue(GymCoach.credit(for: "no-such-exercise").isEmpty)
    }

    func testWeekBreakdownShowsWhereSetsCameFrom() {
        let log = [workout(1, [("db-bench-press", 3)]), workout(3, [("lat-pulldown", 2)]), workout(9, [("db-bench-press", 3)])]
        let arms = GymCoach.weekBreakdown(.arms, log, now: now, calendar: cal)
        // Two helpers at half: 3 bench sets = 1.5, 2 pulldown sets = 1; the 9-day-old one is out.
        XCTAssertEqual(arms.total, "2.5 of about 8 sets")
        let rows = arms.sections[0].rows
        XCTAssertEqual(rows.map(\.value), [1.5, 1])
        XCTAssertTrue(rows[0].detail.hasPrefix("3 sets"))
        XCTAssertTrue(rows[0].detail.hasSuffix("helper, counts half"))
        XCTAssertTrue(arms.notes.contains { $0.hasPrefix("Helper muscles") })
        // Its own muscle counts fully, with no helper note on the row.
        let chest = GymCoach.weekBreakdown(.chest, log, now: now, calendar: cal)
        XCTAssertEqual(chest.total, "3 of about 10 sets")
        XCTAssertFalse(chest.sections[0].rows[0].detail.contains("half"))
        // Nothing logged says so.
        let legs = GymCoach.weekBreakdown(.legs, log, now: now, calendar: cal)
        XCTAssertTrue(legs.sections[0].rows.isEmpty)
        XCTAssertEqual(legs.sections[0].detail, "Nothing for legs in the last 7 days.")
    }

    func testStatusTracksRecoveryAndWeeklySets() {
        let log = [workout(1, [("goblet-squat", 3), ("plank", 3)]), workout(3, [("db-bench-press", 3)]), workout(9, [("lat-pulldown", 3)])]
        let s = GymCoach.status(log, now: now, calendar: cal)
        XCTAssertEqual(s[.legs]?.recovering, true)
        XCTAssertEqual(s[.chest]?.recovering, false)
        // Core bounces back fast.
        XCTAssertEqual(s[.core]?.recovering, false)
        XCTAssertEqual(s[.chest]?.weekSets, 3)
        XCTAssertEqual(s[.shoulders]?.weekSets, 1.5)
        // Back was 9 days ago: outside the week, but still its last workout.
        XCTAssertEqual(s[.back]?.weekSets, 0)
        XCTAssertEqual(s[.back]?.lastTrained, daysAgo(9))
        // Helpers don't count as training a muscle.
        XCTAssertNil(s[.arms]?.lastTrained)
        XCTAssertEqual(s[.arms]?.lastWorked, daysAgo(3))
    }

    func testLastTrainedText() {
        XCTAssertEqual(GymCoach.lastTrainedText(daysAgo(0.1), now: now, calendar: cal), "Today")
        XCTAssertEqual(GymCoach.lastTrainedText(daysAgo(1), now: now, calendar: cal), "Yesterday")
        XCTAssertEqual(GymCoach.lastTrainedText(daysAgo(4), now: now, calendar: cal), "4 days ago")
        XCTAssertNil(GymCoach.lastTrainedText(nil, now: now, calendar: cal))
    }

    func testPicksTheDayWhoseMusclesWaitedLongest() {
        let upper = ProgramDay(id: "upper", title: "Upper", slots: [slot("db-bench-press"), slot("lat-pulldown")])
        let lower = ProgramDay(id: "lower", title: "Lower", slots: [slot("goblet-squat"), slot("leg-press"), slot("plank")])
        // Upper was last in the plan, so Lower is next; but legs were done yesterday off-plan
        // and back has never been worked.
        let legsYesterday = GymCoach.status([workout(1, [("goblet-squat", 4)]), workout(3, [("db-bench-press", 3)], day: "upper")], now: now, calendar: cal)
        let pick = GymCoach.pickDay([upper, lower], afterLast: "upper", status: legsYesterday, now: now, calendar: cal)
        XCTAssertEqual(pick?.day.id, "upper")
        XCTAssertEqual(pick?.reason, "Back not worked yet")

        // Whatever the plan says, what you actually did decides: legs 6 days ago, upper body 2.
        let log = [workout(6, [("goblet-squat", 3), ("plank", 3)]), workout(2, [("db-bench-press", 3), ("lat-pulldown", 3)])]
        let s2 = GymCoach.status(log, now: now, calendar: cal)
        let pick2 = GymCoach.pickDay([upper, lower], afterLast: "lower", status: s2, now: now, calendar: cal)
        XCTAssertEqual(pick2, .init(day: lower, reason: "Legs and Core not worked in 6 days"))

        // No history: the plan's order.
        XCTAssertEqual(GymCoach.pickDay([upper, lower], afterLast: "upper", status: GymCoach.status([], now: now, calendar: cal), now: now, calendar: cal),
                       .init(day: lower, reason: nil))
    }

    func testFullBodyDaysKeepTheRotation() {
        // Both days train legs, so switching wouldn't help.
        let status = GymCoach.status([workout(1, [("goblet-squat", 3)])], now: now, calendar: cal)
        let pick = GymCoach.pickDay(BeginnerProgram.days, afterLast: "A", status: status, now: now, calendar: cal)
        XCTAssertEqual(pick?.day.id, "B")
        XCTAssertNil(pick?.reason)
    }

    func testSuggestsMusclesGoneLongestWithoutWork() {
        XCTAssertTrue(GymCoach.suggestedAreas(GymCoach.status([], now: now, calendar: cal), hasHistory: false).isEmpty)
        var log = [workout(2, [("goblet-squat", 6)]), workout(4, [("db-shoulder-press", 4)]), workout(6, [("lat-pulldown", 6)])]
        // Chest never worked, back 6 days ago; shoulders and arms 4, legs 2.
        XCTAssertEqual(GymCoach.suggestedAreas(GymCoach.status(log, now: now, calendar: cal), hasHistory: true, now: now, calendar: cal), [.chest, .back])
        // Chest worked hard yesterday: it is recovering, and its press also worked shoulders and arms.
        log.append(workout(1, [("db-bench-press", 4)]))
        XCTAssertEqual(GymCoach.suggestedAreas(GymCoach.status(log, now: now, calendar: cal), hasHistory: true, now: now, calendar: cal), [.back, .legs])
    }

    func testWelcomeBackAfterABreak() {
        let log = [workout(20, [("goblet-squat", 3)])]
        let tips = GymCoach.tips(log, status: GymCoach.status(log, now: now, calendar: cal), weightUp: [], now: now, calendar: cal)
        XCTAssertEqual(tips.map(\.kind), [.welcomeBack])
        XCTAssertTrue(tips[0].text.contains("20 days"))
    }

    func testWeightUpNamesTheLifts() {
        let log = [workout(2, [("goblet-squat", 3)])]
        let status = GymCoach.status(log, now: now, calendar: cal)
        let one = GymCoach.tips(log, status: status, weightUp: ["Goblet Squat"], now: now, calendar: cal)
        XCTAssertEqual(one.first?.text, "Weight goes up today on Goblet Squat. You hit every rep last time.")
        let many = GymCoach.tips(log, status: status, weightUp: ["A", "B", "C", "D"], now: now, calendar: cal)
        XCTAssertTrue(many[0].text.contains("A, B and 2 more"))
    }

    func testNeglectedMuscleWhileTraining() {
        let log = [workout(2, [("db-bench-press", 3)]), workout(12, [("lat-pulldown", 3), ("db-bench-press", 3)])]
        let tips = GymCoach.tips(log, status: GymCoach.status(log, now: now, calendar: cal), weightUp: [], now: now, calendar: cal)
        XCTAssertEqual(tips.first?.kind, .neglected(.back))
        XCTAssertEqual(tips.first?.text, "No back work in 12 days. Tap to build a workout for it.")
    }

    func testStalledLift() {
        // Same weight and reps four times running.
        let flat = (0..<4).map { workout(Double(2 + $0 * 3), [("db-bench-press", 3)], weight: 20, reps: 8) }
        XCTAssertEqual(GymCoach.stalledLift(flat, now: now)?.id, "db-bench-press")
        XCTAssertEqual(GymCoach.stalledLift(flat, now: now)?.workouts, 3)
        // Adding weight and dropping reps is progress, not a stall.
        let rising = [workout(2, [("db-bench-press", 3)], weight: 24, reps: 8), workout(5, [("db-bench-press", 3)], weight: 22, reps: 12),
                      workout(8, [("db-bench-press", 3)], weight: 22, reps: 9), workout(11, [("db-bench-press", 3)], weight: 20, reps: 12)]
        XCTAssertNil(GymCoach.stalledLift(rising, now: now))
        // Too few workouts to tell.
        XCTAssertNil(GymCoach.stalledLift(Array(flat.prefix(3)), now: now))
        let tips = GymCoach.tips(flat, status: GymCoach.status(flat, now: now, calendar: cal), weightUp: [], now: now, calendar: cal)
        XCTAssertTrue(tips.contains { $0.kind == .stalled("db-bench-press") })
    }

    func testPushPullBalance() {
        let log = [workout(2, [("db-bench-press", 8), ("db-shoulder-press", 6)]), workout(5, [("lat-pulldown", 4)])]
        XCTAssertEqual(GymCoach.pushPull(log, now: now)?.push, 14)
        XCTAssertEqual(GymCoach.pushPull(log, now: now)?.pull, 4)
        let tips = GymCoach.tips(log, status: GymCoach.status(log, now: now, calendar: cal), weightUp: [], now: now, calendar: cal)
        XCTAssertTrue(tips.contains { $0.kind == .balance })
    }

    func testNoTipsWithoutHistoryAndAtMostThree() {
        XCTAssertTrue(GymCoach.tips([], status: [:], weightUp: ["X"], now: now, calendar: cal).isEmpty)
        let flat = (0..<4).map { workout(Double(2 + $0 * 3), [("db-bench-press", 8), ("db-shoulder-press", 4)], weight: 20, reps: 8) }
            + [workout(13, [("lat-pulldown", 3)])]
        let tips = GymCoach.tips(flat, status: GymCoach.status(flat, now: now, calendar: cal), weightUp: ["Bench"], now: now, calendar: cal)
        XCTAssertEqual(tips.count, 3)
        XCTAssertEqual(tips.first?.kind, .weightUp)
    }

    func testReturningLiftStartsLighter() {
        let p = Prescription(sets: 3, low: 8, high: 12)
        let last = [SetResult(weight: 40, reps: 12), SetResult(weight: 40, reps: 12), SetResult(weight: 40, reps: 12)]
        let back = Progression.next(for: p, increment: 2.5, last: last, previousMissed: false, daysSinceLast: 20)
        XCTAssertEqual(back.reason, .returning)
        XCTAssertEqual(back.weight, 35)
        XCTAssertEqual(back.reps, 8)
        XCTAssertEqual(Progression.next(for: p, increment: 2.5, last: last, previousMissed: false, daysSinceLast: 5).reason, .addWeight)
    }

    // MARK: Short on time

    func testTrimCutsSetsThenExercisesStartingWithRecentlyWorked() {
        let day = BeginnerProgram.dayA
        XCTAssertEqual(GymPlan.estimatedMinutes(day), 40)
        XCTAssertEqual(GymCoach.shorterLengths(for: day), [20, 30])
        // Legs yesterday; everything else long ago.
        let status = GymCoach.status([workout(1, [("goblet-squat", 3)])], now: now, calendar: cal)
        XCTAssertEqual(GymCoach.trim(day, to: 45, status: status, now: now, calendar: cal), day)

        let thirty = GymCoach.trim(day, to: 30, status: status, now: now, calendar: cal)
        XCTAssertLessThanOrEqual(GymPlan.estimatedMinutes(thirty), 30)
        XCTAssertEqual(thirty.slots.map(\.exerciseID), day.slots.map(\.exerciseID))
        // Bench is a big lift for a muscle that waited longest: it keeps all 3 sets.
        XCTAssertEqual(thirty.slots.first { $0.exerciseID == "db-bench-press" }?.prescription.sets, 3)
        XCTAssertEqual(thirty.slots.first { $0.exerciseID == "goblet-squat" }?.prescription.sets, 2)

        let twenty = GymCoach.trim(day, to: 20, status: status, now: now, calendar: cal)
        XCTAssertLessThanOrEqual(GymPlan.estimatedMinutes(twenty), 20)
        // The leg lifts go: legs were worked yesterday.
        XCTAssertEqual(twenty.slots.map(\.exerciseID), ["db-bench-press", "lat-pulldown", "plank"])
        XCTAssertTrue(twenty.slots.allSatisfy { $0.prescription.sets == 2 })

        // Never below one exercise.
        XCTAssertEqual(GymCoach.trim(day, to: 1, status: status, now: now, calendar: cal).slots.count, 1)
    }

    // MARK: Swapping

    func testAlternativesPutWhatYouKnowFirst() {
        let alt = FocusWorkout.alternatives(for: "db-bench-press", excluding: ["push-up"], familiar: ["barbell-bench-press": 2])
        XCTAssertEqual(alt.sameMove.first, "barbell-bench-press")
        XCTAssertFalse(alt.sameMove.contains("db-bench-press"))
        XCTAssertFalse(alt.sameMove.contains("push-up"))
        XCTAssertTrue(Set(alt.sameMove).isDisjoint(with: alt.sameMuscle))
        XCTAssertFalse(alt.sameMuscle.isEmpty)
        XCTAssertTrue(alt.sameMuscle.allSatisfy { ExerciseLibrary.exercise($0)?.category == .chest })
    }

    func testStrengthCalories() {
        // 46 min at 75 kg: 2.5 x 75 x 0.767 h.
        XCTAssertEqual(StrengthCalories.active(minutes: 46, weightKg: 75), 144)
        XCTAssertNil(StrengthCalories.active(minutes: 46, weightKg: nil))
        XCTAssertNil(StrengthCalories.active(minutes: 46, weightKg: 4))
        XCTAssertEqual(StrengthCalories.active(minutes: 600, weightKg: 60), StrengthCalories.active(minutes: 180, weightKg: 60))
    }
}
