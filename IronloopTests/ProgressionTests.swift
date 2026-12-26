import XCTest
@testable import Ironloop

final class StaleWorkoutTests: XCTestCase {
    func testOpenWorkoutsCloseThemselves() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let h = { (x: Double) in start.addingTimeInterval(x * 3600) }
        XCTAssertEqual(StaleWorkout.decide(startedAt: start, doneAt: [h(0.5)], now: h(2)), .keep)
        XCTAssertEqual(StaleWorkout.decide(startedAt: start, doneAt: [h(0.2), h(0.9)], now: h(6)), .finish(at: h(0.9)))
        XCTAssertEqual(StaleWorkout.decide(startedAt: start, doneAt: [], now: h(5)), .discard)
        XCTAssertEqual(StaleWorkout.decide(startedAt: start, doneAt: [], now: h(1)), .keep)
        // Still going after a long session: the last set was recent.
        XCTAssertEqual(StaleWorkout.decide(startedAt: start, doneAt: [h(4.5)], now: h(5)), .keep)
        // Open in front of you: nothing is taken away.
        XCTAssertEqual(StaleWorkout.decide(startedAt: start, doneAt: [h(0.9)], now: h(6), onScreen: true), .keep)
        // On another device, offline in the gym: neither dropped nor finished from here the same day.
        XCTAssertEqual(StaleWorkout.decide(startedAt: start, doneAt: [], now: h(6), openedHere: false), .keep)
        XCTAssertEqual(StaleWorkout.decide(startedAt: start, doneAt: [h(0.2)], now: h(6), openedHere: false), .keep)
        XCTAssertEqual(StaleWorkout.decide(startedAt: start, doneAt: [h(0.2)], now: h(13), openedHere: false), .finish(at: h(0.2)))
        XCTAssertEqual(StaleWorkout.decide(startedAt: start, doneAt: [], now: h(5), onScreen: true), .restart)
        // Opened here, but the last set was ticked on the other device, which may have more by now.
        XCTAssertEqual(StaleWorkout.decide(startedAt: start, doneAt: [h(0.2), h(0.5)], now: h(6), tickedHere: h(0.2)), .keep)
        XCTAssertEqual(StaleWorkout.decide(startedAt: start, doneAt: [h(0.2)], now: h(6), tickedHere: nil), .keep)
        XCTAssertEqual(StaleWorkout.decide(startedAt: start, doneAt: [h(0.2), h(0.5)], now: h(6), tickedHere: h(0.5)), .finish(at: h(0.5)))
        XCTAssertEqual(StaleWorkout.decide(startedAt: start, doneAt: [h(0.2), h(0.5)], now: h(13), tickedHere: h(0.2)), .finish(at: h(0.5)))
        // Started over at 6, and then a set from before comes in.
        XCTAssertEqual(StaleWorkout.begin(startedAt: h(6), doneAt: [h(0.5), h(0.9)]), h(0.5))
        XCTAssertEqual(StaleWorkout.begin(startedAt: start, doneAt: [h(0.5)]), start)
        XCTAssertEqual(StaleWorkout.begin(startedAt: start, doneAt: []), start)
        XCTAssertEqual(StaleWorkout.end(startedAt: start, doneAt: [h(0.9)], now: h(1)), h(1))
        XCTAssertEqual(StaleWorkout.end(startedAt: start, doneAt: [h(0.9)], now: h(9)), h(0.9))
    }
}

final class ProgressionTests: XCTestCase {
    private let p = Prescription(sets: 3, low: 8, high: 12)

    private func sets(_ w: Double, _ reps: [Int]) -> [SetResult] { reps.map { SetResult(weight: w, reps: $0) } }

    func testFirstTimeAsksToFindWeight() {
        let t = Progression.next(for: p, increment: 2, last: [], previousMissed: false)
        XCTAssertEqual(t.reason, .firstTime)
        XCTAssertEqual(t.reps, 12)
    }

    func testNoteAdaptsToExerciseMeasure() {
        let t = Target(weight: 20, reps: 10, reason: .firstTime)
        XCTAssertTrue(t.note(for: .weightReps).contains("weight"))
        XCTAssertFalse(t.note(for: .reps).lowercased().contains("weight"))
        XCTAssertFalse(t.note(for: .seconds).lowercased().contains("weight"))
        XCTAssertFalse(Target(weight: 0, reps: 45, reason: .addReps).note(for: .seconds).lowercased().contains("weight"))
    }

    func testAllSetsAtTopAddsWeightAndResetsReps() {
        let t = Progression.next(for: p, increment: 2, last: sets(20, [12, 12, 12]), previousMissed: false)
        XCTAssertEqual(t.reason, .addWeight)
        XCTAssertEqual(t.weight, 22)
        XCTAssertEqual(t.reps, 8)
    }

    func testInsideRangeAddsOneRep() {
        let t = Progression.next(for: p, increment: 2, last: sets(20, [10, 9, 9]), previousMissed: false)
        XCTAssertEqual(t.reason, .addReps)
        XCTAssertEqual(t.weight, 20)
        XCTAssertEqual(t.reps, 10)
    }

    func testMissingSetsDoesNotAddWeight() {
        let t = Progression.next(for: p, increment: 2, last: sets(20, [12, 12]), previousMissed: false)
        XCTAssertNotEqual(t.reason, .addWeight)
    }

    func testOneMissRepeatsWeight() {
        let t = Progression.next(for: p, increment: 2, last: sets(20, [8, 7, 6]), previousMissed: false)
        XCTAssertEqual(t.reason, .repeatWeight)
        XCTAssertEqual(t.weight, 20)
    }

    func testTwoMissesInARowDeloadsTenPercent() {
        let t = Progression.next(for: p, increment: 2, last: sets(20, [8, 7, 6]), previousMissed: true)
        XCTAssertEqual(t.reason, .deload)
        XCTAssertEqual(t.weight, 18)
    }

    func testWarmupSetsAtLowerWeightAreIgnored() {
        let last = [SetResult(weight: 10, reps: 5)] + sets(20, [12, 12, 12])
        XCTAssertEqual(Progression.next(for: p, increment: 2, last: last, previousMissed: false).reason, .addWeight)
    }

    func testEstimatedOneRepMax() {
        XCTAssertEqual(Progression.estimatedOneRepMax(weight: 100, reps: 1), 100)
        XCTAssertEqual(Progression.estimatedOneRepMax(weight: 60, reps: 10)!, 80, accuracy: 0.001)
        XCTAssertNil(Progression.estimatedOneRepMax(weight: 60, reps: 20))
        XCTAssertNil(Progression.estimatedOneRepMax(weight: 0, reps: 5))
    }

    func testPlanRotatesThroughAnyNumberOfDays() {
        let a = ProgramDay(id: "A", title: "A", slots: [])
        let b = ProgramDay(id: "B", title: "B", slots: [])
        let c = ProgramDay(id: "x-3", title: "C", slots: [])
        XCTAssertNil(GymPlan.nextDay([], afterLast: "A"))
        XCTAssertEqual(GymPlan.nextDay([a, b], afterLast: nil)?.id, "A")
        XCTAssertEqual(GymPlan.nextDay([a, b], afterLast: "A")?.id, "B")
        XCTAssertEqual(GymPlan.nextDay([a, b], afterLast: "B")?.id, "A")
        XCTAssertEqual(GymPlan.nextDay([a, b, c], afterLast: "B")?.id, "x-3")
        XCTAssertEqual(GymPlan.nextDay([a, b, c], afterLast: "x-3")?.id, "A")
        // A deleted day falls back to the first one.
        XCTAssertEqual(GymPlan.nextDay([b, c], afterLast: "A")?.id, "B")
    }

    func testEstimatedMinutes() {
        let day = ProgramDay(id: "A", title: "A", slots: [
            .init(exerciseID: "x", prescription: .init(sets: 3, low: 8, high: 12), restSeconds: 90),
            .init(exerciseID: "y", prescription: .init(sets: 3, low: 8, high: 12), restSeconds: 60),
        ])
        // 300 + 3*130 + 3*100 = 990 s ≈ 16.5 min → 15.
        XCTAssertEqual(GymPlan.estimatedMinutes(day), 15)
    }

    func testGuidedLibraryIsCompleteWithPhotos() {
        XCTAssertEqual(ExerciseLibrary.guided.count, 68)
        for slot in BeginnerProgram.days.flatMap(\.slots) {
            XCTAssertNotNil(ExerciseLibrary.exercise(slot.exerciseID), "missing \(slot.exerciseID)")
        }
        for ex in ExerciseLibrary.guided {
            XCTAssertEqual(ex.source, .guided)
            XCTAssertFalse(ex.cues.isEmpty, "\(ex.id) has no cues")
            XCTAssertFalse(ex.mistakes.isEmpty, "\(ex.id) has no mistakes")
            XCTAssertEqual(ex.images.count, 2, "\(ex.id) needs start and end photos")
            for name in ex.images {
                XCTAssertNotNil(ExerciseLibrary.resourceBundle.url(forResource: name, withExtension: "jpg"), "\(ex.id): photo \(name) not bundled")
            }
            for link in [ex.easier, ex.harder].compactMap({ $0 }) {
                XCTAssertNotNil(ExerciseLibrary.exercise(link), "\(ex.id) links to missing \(link)")
            }
        }
    }

    func testDatabaseLoadsWithoutClashes() {
        XCTAssertGreaterThan(ExerciseLibrary.database.count, 800)
        XCTAssertNotNil(ExerciseLibrary.photoBase)
        let ids = (ExerciseLibrary.guided + ExerciseLibrary.database).map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "duplicate exercise ids")
        for ex in ExerciseLibrary.database {
            XCTAssertEqual(ex.source, .database)
            XCTAssertFalse(ex.name.isEmpty)
        }
        XCTAssertTrue(ExerciseLibrary.database.contains { $0.measure == .minutes })
    }

    func testWeightStepOverride() {
        WeightUnit.current = .kg
        defer { UserDefaults.standard.removeObject(forKey: WeightUnit.key) }
        XCTAssertEqual(ExerciseLibrary.increment(for: "db-shoulder-press"), 1)
        ExerciseLibrary.incrementOverrides["db-shoulder-press"] = 2.5
        defer { ExerciseLibrary.incrementOverrides = [:] }
        XCTAssertEqual(ExerciseLibrary.increment(for: "db-shoulder-press"), 2.5)
        // Bodyweight exercises still get a usable step if weight is ever added.
        XCTAssertEqual(ExerciseLibrary.increment(for: "push-up"), 2.5)
    }
}

final class WeightUnitTests: XCTestCase {
    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: WeightUnit.key)
        ExerciseLibrary.incrementOverrides = [:]
    }

    func testPoundsByDefaultFivePoundSteps() {
        XCTAssertEqual(WeightUnit.current, .lb)
        let step = ExerciseLibrary.increment(for: "lat-pulldown")
        XCTAssertEqual(WeightUnit.lb.value(step), 5, accuracy: 1e-9)
        // A step saved in kg before becomes the nearest 2.5 lb.
        ExerciseLibrary.incrementOverrides["lat-pulldown"] = 2.5
        XCTAssertEqual(WeightUnit.lb.value(ExerciseLibrary.increment(for: "lat-pulldown")), 5, accuracy: 1e-9)
    }

    func testShowingAndStepping() {
        XCTAssertEqual(WeightUnit.lb.format(WeightUnit.lb.kg(40)), "40 lb")
        // Logged in kg before: shown to the half pound.
        XCTAssertEqual(WeightUnit.lb.format(14), "31 lb")
        XCTAssertEqual(WeightUnit.kg.format(14), "14 kg")
        // Stepping lands on whole steps.
        XCTAssertEqual(WeightUnit.stepped(31, by: 5, up: true), 35)
        XCTAssertEqual(WeightUnit.stepped(31, by: 5, up: false), 30)
        XCTAssertEqual(WeightUnit.stepped(40, by: 5, up: true), 45)
        XCTAssertEqual(WeightUnit.stepped(5, by: 5, up: false), 0)
        XCTAssertEqual(WeightUnit.stepped(0, by: 5, up: false), 0)
    }

    func testSuggestedWeightIsLoadable() {
        let lb = WeightUnit.lb
        // 14 kg from the kg days (30.86 lb) is suggested as 30 lb.
        XCTAssertEqual(lb.value(lb.load(14)), 30, accuracy: 0.001)
        // Weights already on a 2.5 lb mark stay.
        XCTAssertEqual(lb.load(lb.kg(22.5)), lb.kg(22.5), accuracy: 0.0001)
        XCTAssertEqual(lb.load(lb.kg(45)), lb.kg(45), accuracy: 0.0001)
        // 14 kg + a 5 lb step (35.86 lb) lands on 35.
        XCTAssertEqual(lb.value(lb.load(14 + lb.kg(5))), 35, accuracy: 0.001)
        // Bodyweight and kg mode are untouched.
        XCTAssertEqual(lb.load(0), 0)
        XCTAssertEqual(WeightUnit.kg.load(14.3), 14.3)
    }

    func testProgressionGoesUpFivePounds() {
        // 40 lb for every rep last time: next is 45 lb.
        let step = WeightUnit.lb.kg(5)
        let last = Array(repeating: SetResult(weight: WeightUnit.lb.kg(40), reps: 12), count: 3)
        let t = Progression.next(for: .init(sets: 3, low: 8, high: 12), increment: step, last: last, previousMissed: false)
        XCTAssertEqual(WeightUnit.lb.shown(t.weight), 45)
    }
}

final class SetCarryTests: XCTestCase {
    func testChangeCarriesToLaterUndoneSetsWithTheOldValue() {
        let rows: [SetCarry.Row] = [
            .init(index: 0, done: true, value: 50),
            .init(index: 1, done: false, value: 50),
            .init(index: 2, done: false, value: 50),
            .init(index: 3, done: false, value: 45),
        ]
        // Set 2 (index 1) bumped from 50: index 2 follows, index 3 was set apart, index 0 is earlier and done.
        XCTAssertEqual(SetCarry.followers(after: 1, old: 50, in: rows), [2])
        XCTAssertEqual(SetCarry.followers(after: 3, old: 45, in: rows), [])
    }
}

final class UntouchedWorkoutTests: XCTestCase {
    private func sampleState(
        order: [String] = ["goblet-squat", "db-bench-press"],
        weight: Double = 20,
        reps: Int = 10,
        done: Bool = false,
        distanceKm: Double? = nil,
        incline: Double? = nil
    ) -> UntouchedWorkout.State {
        UntouchedWorkout.State(
            order: order,
            sets: [
                .init(exerciseID: "goblet-squat", index: 0, weight: weight, reps: reps, done: done, distanceKm: distanceKm, incline: incline),
                .init(exerciseID: "db-bench-press", index: 0, weight: 15, reps: 10, done: false, distanceKm: nil, incline: nil),
            ]
        )
    }

    func testUntouchedSessionMatchesInitialFingerprint() {
        let initial = sampleState()
        let fp = UntouchedWorkout.fingerprint(initial)
        XCTAssertTrue(UntouchedWorkout.isUntouched(current: initial, initialFingerprint: fp))
        // Row order in the sets array does not matter.
        let reorderedArray = UntouchedWorkout.State(order: initial.order, sets: initial.sets.reversed())
        XCTAssertTrue(UntouchedWorkout.isUntouched(current: reorderedArray, initialFingerprint: fp))
    }

    func testTickingTypingOrEditingMarksSessionTouched() {
        let initial = sampleState()
        let fp = UntouchedWorkout.fingerprint(initial)
        XCTAssertFalse(UntouchedWorkout.isUntouched(current: sampleState(done: true), initialFingerprint: fp))
        XCTAssertFalse(UntouchedWorkout.isUntouched(current: sampleState(weight: 22.5), initialFingerprint: fp))
        XCTAssertFalse(UntouchedWorkout.isUntouched(current: sampleState(weight: 20.0004), initialFingerprint: fp))
        XCTAssertFalse(UntouchedWorkout.isUntouched(current: sampleState(reps: 12), initialFingerprint: fp))
        XCTAssertFalse(UntouchedWorkout.isUntouched(current: sampleState(distanceKm: 1.5), initialFingerprint: fp))
        XCTAssertFalse(UntouchedWorkout.isUntouched(current: sampleState(incline: 3), initialFingerprint: fp))
        XCTAssertFalse(UntouchedWorkout.isUntouched(current: sampleState(order: ["db-bench-press", "goblet-squat"]), initialFingerprint: fp))

        // Added set or exercise also marks the session touched.
        let addedSet = UntouchedWorkout.State(
            order: initial.order,
            sets: initial.sets + [.init(exerciseID: "goblet-squat", index: 1, weight: 20, reps: 10, done: false, distanceKm: nil, incline: nil)]
        )
        XCTAssertFalse(UntouchedWorkout.isUntouched(current: addedSet, initialFingerprint: fp))

        let addedExercise = UntouchedWorkout.State(
            order: initial.order + ["plank"],
            sets: initial.sets + [.init(exerciseID: "plank", index: 0, weight: 0, reps: 30, done: false, distanceKm: nil, incline: nil)]
        )
        XCTAssertFalse(UntouchedWorkout.isUntouched(current: addedExercise, initialFingerprint: fp))
    }

    func testMissingInitialFingerprintNeverDiscards() {
        XCTAssertFalse(UntouchedWorkout.isUntouched(current: sampleState(), initialFingerprint: nil))
    }
}

final class RestAlertScheduleTests: XCTestCase {
    func testSchedulesRemainingTimeOnlyWhenAuthorizedAndStillRunning() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(RestAlertSchedule.delay(until: now.addingTimeInterval(45), now: now, authorized: true) ?? 0, 45, accuracy: 0.001)
        XCTAssertNil(RestAlertSchedule.delay(until: now, now: now, authorized: true))
        XCTAssertNil(RestAlertSchedule.delay(until: now.addingTimeInterval(-5), now: now, authorized: true))
        XCTAssertNil(RestAlertSchedule.delay(until: now.addingTimeInterval(45), now: now, authorized: false))
    }
}

final class WorkoutLinkPolicyTests: XCTestCase {
    func testDeepLinkDuringWorkoutAsksUnlessAlreadyInLiveWorkoutForGym() {
        XCTAssertEqual(WorkoutLinkPolicy.decide(workoutOnScreen: false, isLiveWorkout: false, opensGym: false), .openNow)
        XCTAssertEqual(WorkoutLinkPolicy.decide(workoutOnScreen: true, isLiveWorkout: true, opensGym: true), .stayInWorkout)
        XCTAssertEqual(WorkoutLinkPolicy.decide(workoutOnScreen: true, isLiveWorkout: true, opensGym: false), .askToLeave)
        XCTAssertEqual(WorkoutLinkPolicy.decide(workoutOnScreen: true, isLiveWorkout: false, opensGym: true), .askToLeave)
        XCTAssertEqual(WorkoutLinkPolicy.decide(workoutOnScreen: true, isLiveWorkout: false, opensGym: false), .askToLeave)
    }

    func testLeaveDialogBothAnswersAndExpiry() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        // Answer 1: "Open ..." -> dialogDismissed afterwards must NOT cancel the deferred link.
        var leave = WorkoutLinkSwitch<String>()
        leave.ask("meds")
        XCTAssertEqual(leave.confirmLeave(now: t0), "meds")
        XCTAssertFalse(leave.dialogDismissed())
        let flushed = leave.flush(now: t0.addingTimeInterval(0.5))
        XCTAssertEqual(flushed.target, "meds")
        XCTAssertFalse(flushed.expired)
        // Second flush is a no-op.
        XCTAssertNil(leave.flush(now: t0.addingTimeInterval(1)).target)

        // Answer 2: "Keep working out" or dismissing outside clears everything.
        var stay = WorkoutLinkSwitch<String>()
        stay.ask("meds")
        XCTAssertTrue(stay.cancel())
        XCTAssertFalse(stay.dialogDismissed())
        XCTAssertNil(stay.flush(now: t0.addingTimeInterval(0.5)).target)

        var outside = WorkoutLinkSwitch<String>()
        outside.ask("capture")
        XCTAssertTrue(outside.dialogDismissed())
        XCTAssertNil(outside.confirming)
        XCTAssertNil(outside.flush(now: t0.addingTimeInterval(0.5)).target)

        // Waiting link must not fire hours later.
        var late = WorkoutLinkSwitch<String>()
        late.ask("meds")
        _ = late.confirmLeave(now: t0)
        let expired = late.flush(now: t0.addingTimeInterval(7200))
        XCTAssertNil(expired.target)
        XCTAssertTrue(expired.expired)

        // Unanswered confirmation clears when workout closes so it cannot fire on a later workout.
        var unanswered = WorkoutLinkSwitch<String>()
        unanswered.ask("dues")
        let cleared = unanswered.flush(now: t0)
        XCTAssertNil(cleared.target)
        XCTAssertTrue(cleared.expired)
        XCTAssertNil(unanswered.confirming)
    }
}

final class SetRowLayoutTests: XCTestCase {
    func testStacksOnlyOnNarrowPhonesOrAccessibilitySizes() {
        XCTAssertFalse(SetRowLayout.usesTwoLines(availableWidth: 366, hasWeight: true, isAccessibilitySize: false))
        XCTAssertTrue(SetRowLayout.usesTwoLines(availableWidth: 329, hasWeight: true, isAccessibilitySize: false))
        XCTAssertFalse(SetRowLayout.usesTwoLines(availableWidth: 311, hasWeight: false, isAccessibilitySize: false))
        XCTAssertTrue(SetRowLayout.usesTwoLines(availableWidth: 500, hasWeight: false, isAccessibilitySize: true))
        XCTAssertFalse(SetRowLayout.usesTwoLines(availableWidth: 0, hasWeight: true, isAccessibilitySize: false))
    }

    func testReleaseDoesNotDoubleStepAfterHoldRepeat() {
        XCTAssertTrue(SetRowLayout.shouldStepOnRelease(didRepeat: false))
        XCTAssertFalse(SetRowLayout.shouldStepOnRelease(didRepeat: true))
    }
}

final class RestTimerLogicTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testAdjustExtendsRunningOrExpiredTimerAndClampsMinus() {
        XCTAssertNil(RestTimerLogic.adjusted(end: nil, by: 15, now: now))
        XCTAssertEqual(RestTimerLogic.adjusted(end: now.addingTimeInterval(30), by: 15, now: now), now.addingTimeInterval(45))
        XCTAssertEqual(RestTimerLogic.adjusted(end: now.addingTimeInterval(-10), by: 15, now: now), now.addingTimeInterval(15))
        XCTAssertEqual(RestTimerLogic.adjusted(end: now.addingTimeInterval(10), by: -15, now: now), now.addingTimeInterval(5))
        XCTAssertEqual(RestTimerLogic.remainingSeconds(until: now.addingTimeInterval(12.2), now: now), 13)
        XCTAssertEqual(RestTimerLogic.remainingSeconds(until: now.addingTimeInterval(-3), now: now), 0)
    }
}

final class WorkoutLeavePolicyTests: XCTestCase {
    func testLeaveKeepsLoggedWorkoutsAndDiscardsUntouchedDrafts() {
        XCTAssertEqual(WorkoutLeavePolicy.onLeave(isUntouched: true), .discardUntouched)
        XCTAssertEqual(WorkoutLeavePolicy.onLeave(isUntouched: false), .keepInBackground)
        XCTAssertFalse(WorkoutLeavePolicy.canFinish(doneCount: 0))
        XCTAssertTrue(WorkoutLeavePolicy.canFinish(doneCount: 1))
    }
}

final class ExerciseOrderTests: XCTestCase {
    func testPutOffAndBringBackPreserveCompletedExercises() {
        let all = ["a", "b", "c", "d"]
        let afterPutOff = ExerciseOrder.putOff("b", order: [], allIDs: all)
        XCTAssertEqual(afterPutOff, ["a", "c", "d", "b"])
        // "a" is done, "c" is currently first pending -> bringing "b" back puts it before "c".
        let afterBack = ExerciseOrder.bringBack("b", order: afterPutOff, allIDs: all) { $0 != "a" }
        XCTAssertEqual(afterBack, ["a", "b", "c", "d"])
    }

    func testVisiblePutOffHidesCurrentOrCompleted() {
        let pending: Set<String> = ["b", "c"]
        XCTAssertEqual(
            ExerciseOrder.visiblePutOff(["a", "b", "c"], currentID: "c", isPending: { pending.contains($0) }),
            ["b"]
        )
    }
}
