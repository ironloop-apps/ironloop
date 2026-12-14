import XCTest
@testable import Ironloop

final class FocusWorkoutTests: XCTestCase {
    private func ids(_ d: ProgramDay) -> [String] { d.slots.map(\.exerciseID) }
    private func category(_ id: String) -> Exercise.Category? { ExerciseLibrary.exercise(id)?.category }

    func testEveryBucketExerciseIsGuided() {
        let guided = Set(ExerciseLibrary.guided.map(\.id))
        for area in FocusArea.allCases {
            for b in area.buckets {
                for id in b.ids { XCTAssertTrue(guided.contains(id), "\(id) in \(b.name) is not a guided exercise") }
            }
        }
    }

    func testChestAndArms() {
        let d = FocusWorkout.build([.arms, .chest], minutes: 60)
        XCTAssertEqual(d.title, "Chest + Arms")
        XCTAssertEqual(Set(ids(d)).count, d.slots.count, "no exercise twice")
        XCTAssertTrue(ids(d).contains("db-bench-press"), "starts from the main press")
        XCTAssertTrue(ids(d).contains { FocusBucket.biceps.ids.contains($0) })
        XCTAssertTrue(ids(d).contains { FocusBucket.triceps.ids.contains($0) })
        XCTAssertEqual(category(ids(d)[0]), .chest, "chest first, then arms")
        XCTAssertLessThanOrEqual(GymPlan.estimatedMinutes(d), 60)
        XCTAssertGreaterThanOrEqual(d.slots.count, 5)
    }

    func testShortWorkoutStillCoversEveryArea() {
        let d = FocusWorkout.build([.chest, .back, .arms], minutes: 30)
        let cats = Set(ids(d).compactMap(category))
        XCTAssertEqual(cats, [.chest, .back, .arms])
    }

    func testLongerMeansMore() {
        let short = FocusWorkout.build([.legs], minutes: 30).slots.count
        let long = FocusWorkout.build([.legs], minutes: 75).slots.count
        XCTAssertLessThan(short, long)
        XCTAssertLessThanOrEqual(long, FocusWorkout.maxExercises)
    }

    func testCoreIsOneFinisherWithOtherAreas() {
        let d = FocusWorkout.build([.core, .legs], minutes: 90)
        XCTAssertEqual(ids(d).filter { category($0) == .core }.count, 1)
        XCTAssertEqual(category(ids(d).last!), .core)
        XCTAssertGreaterThan(FocusWorkout.build([.core], minutes: 30).slots.count, 1)
    }

    func testFamiliarExercisesAreTheDefault() {
        let d = FocusWorkout.build([.chest], minutes: 30, familiar: ["db.Leverage_Chest_Press": 4])
        XCTAssertEqual(ids(d).first, "db.Leverage_Chest_Press")
    }

    func testShuffleVariesAndRepeats() {
        let a = FocusWorkout.build([.chest, .arms], minutes: 60, seed: 1)
        XCTAssertEqual(ids(a), ids(FocusWorkout.build([.chest, .arms], minutes: 60, seed: 1)), "same seed, same workout")
        let variants = Set((2...12).map { ids(FocusWorkout.build([.chest, .arms], minutes: 60, seed: UInt64($0))) })
        XCTAssertGreaterThan(variants.count, 3)
    }

    func testPrescriptionsFitTheMove() {
        XCTAssertEqual(FocusWorkout.slot("db-bench-press", compound: true).restSeconds, 120)
        XCTAssertEqual(FocusWorkout.slot("db-curl", compound: false).prescription.high, 15)
        XCTAssertEqual(FocusWorkout.slot("plank", compound: false).prescription.low, 30)
    }

    func testTemplates() {
        XCTAssertEqual(PlanTemplate.fullBody.days().map(\.title), ["Full body A", "Full body B"])
        let ul = PlanTemplate.upperLower.days()
        XCTAssertEqual(ul.map(\.title), ["Upper", "Lower"])
        XCTAssertFalse(ul[0].slots.contains { category($0.exerciseID) == .legs })
        let ppl = PlanTemplate.pushPullLegs.days()
        XCTAssertEqual(ppl.map(\.title), ["Push", "Pull", "Legs"])
        XCTAssertFalse(ppl[0].slots.contains { FocusBucket.biceps.ids.contains($0.exerciseID) }, "no curls on push day")
        XCTAssertFalse(ppl[1].slots.contains { FocusBucket.triceps.ids.contains($0.exerciseID) }, "no triceps on pull day")
        for d in ul + ppl {
            XCTAssertGreaterThanOrEqual(d.slots.count, 4, d.title)
            XCTAssertLessThanOrEqual(GymPlan.estimatedMinutes(d), 60, d.title)
        }
    }

    func testSwapKeepsThePattern() {
        let d = FocusWorkout.build([.chest], minutes: 30)
        let swapped = FocusWorkout.swap(d, at: 0, seed: 5)
        XCTAssertNotEqual(swapped.slots[0].exerciseID, d.slots[0].exerciseID)
        XCTAssertTrue(FocusBucket.chestPress.ids.contains(swapped.slots[0].exerciseID), "a press for a press")
        XCTAssertEqual(Array(swapped.slots.dropFirst()), Array(d.slots.dropFirst()), "others untouched")
        XCTAssertEqual(Set(swapped.slots.map(\.exerciseID)).count, swapped.slots.count)
        let incline = d.slots.firstIndex { $0.exerciseID == "db.Incline_Dumbbell_Press" }!
        XCTAssertEqual(ExerciseLibrary.exercise(FocusWorkout.swap(d, at: incline, seed: 1).slots[incline].exerciseID)?.category, .chest,
                       "only one incline press: falls back to another chest exercise")
    }

    func testFamiliarity() {
        XCTAssertEqual(FocusWorkout.familiarity([["a", "b", "a"], ["a"]]), ["a": 2, "b": 1])
    }
}
