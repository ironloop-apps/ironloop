import XCTest
@testable import Ironloop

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

    func testProgramAlternates() {
        XCTAssertEqual(BeginnerProgram.nextDay(afterLast: nil).id, "A")
        XCTAssertEqual(BeginnerProgram.nextDay(afterLast: "A").id, "B")
        XCTAssertEqual(BeginnerProgram.nextDay(afterLast: "B").id, "A")
    }

    func testLibraryLoadsAndProgramExercisesExist() {
        XCTAssertGreaterThanOrEqual(ExerciseLibrary.all.count, 12)
        for slot in BeginnerProgram.days.flatMap(\.slots) {
            XCTAssertNotNil(ExerciseLibrary.exercise(slot.exerciseID), "missing \(slot.exerciseID)")
        }
        for ex in ExerciseLibrary.all {
            XCTAssertFalse(ex.cues.isEmpty, "\(ex.id) has no cues")
            XCTAssertFalse(ex.mistakes.isEmpty, "\(ex.id) has no mistakes")
            for link in [ex.easier, ex.harder].compactMap({ $0 }) {
                XCTAssertNotNil(ExerciseLibrary.exercise(link), "\(ex.id) links to missing \(link)")
            }
        }
    }
}
