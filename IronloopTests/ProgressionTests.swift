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
