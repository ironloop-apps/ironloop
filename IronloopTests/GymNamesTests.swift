import XCTest
@testable import Ironloop

final class GymNamesTests: XCTestCase {
    private var all: [Exercise] { ExerciseLibrary.guided + ExerciseLibrary.database }

    func testMachinesUseGymNames() {
        XCTAssertEqual(ExerciseLibrary.exercise("db.Butterfly")?.name, "Pec Deck (Machine Fly)")
        XCTAssertEqual(ExerciseLibrary.exercise("db.Thigh_Abductor")?.name, "Hip Abduction Machine")
        // Every rename points at an exercise that exists.
        for id in GymNames.renames.keys { XCTAssertNotNil(ExerciseLibrary.exercise(id), id) }
    }

    func testSearchFindsGymWords() {
        func found(_ q: String) -> [String] { all.filter { $0.matches(q) }.map(\.name) }
        XCTAssertTrue(found("pec deck").contains("Pec Deck (Machine Fly)"))
        XCTAssertTrue(found("butterfly").contains("Pec Deck (Machine Fly)"), "old name still finds it")
        XCTAssertTrue(found("chest press machine").contains("Chest Press Machine"))
        XCTAssertTrue(found("cable fly").contains("Cable Crossover (Cable Fly)"))
        XCTAssertTrue(found("lateral raise machine").contains("Machine Lateral Raise"))
        XCTAssertTrue(found("glutes machine").count >= 3, "muscle + equipment words combine")
    }

    func testMissingMachinesAreAdded() {
        let ids = all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "duplicate ids")
        for ex in GymNames.extras {
            XCTAssertNotNil(ExerciseLibrary.exercise(ex.id), ex.name)
            XCTAssertFalse(ex.instructions.isEmpty, ex.name)
            XCTAssertEqual(ex.source, .database)
        }
    }

    func testGearGroups() {
        XCTAssertEqual(ExerciseLibrary.exercise("db.Butterfly")?.gear, .machine)
        XCTAssertEqual(ExerciseLibrary.exercise("lat-pulldown")?.gear, .cable)
        XCTAssertEqual(ExerciseLibrary.exercise("goblet-squat")?.gear, .dumbbell)
        XCTAssertEqual(ExerciseLibrary.exercise("barbell-back-squat")?.gear, .barbell)
        XCTAssertEqual(ExerciseLibrary.exercise("plank")?.gear, .bodyweight)
        let machines = all.filter { $0.gear == .machine }.count
        let cables = all.filter { $0.gear == .cable }.count
        XCTAssertGreaterThan(machines, 70)
        XCTAssertGreaterThan(cables, 75)
    }
}

final class WeightFormatTests: XCTestCase {
    func testNoRoundingGaps() {
        XCTAssertEqual(WeightFormat.short(20), "20")
        XCTAssertEqual(WeightFormat.short(21.25), "21.25")
        XCTAssertEqual(WeightFormat.short(7.5), "7.5")
        XCTAssertEqual(WeightFormat.short(1.25), "1.25")
        XCTAssertEqual(WeightFormat.short(0.1 + 0.2), "0.3")
    }
}
