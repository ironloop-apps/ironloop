import XCTest
@testable import Ironloop

final class CardioTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_790_000_000)
    private func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }
    private func lift(_ minute: Double) -> WorkoutSplit.SetInfo { .init(id: "lift\(minute)", name: "Squat", machine: nil, at: at(minute)) }
    private func cardio(_ id: String, _ minutes: Double, km: Double? = nil, ends: Double, on machine: CardioMachine = .treadmill) -> WorkoutSplit.SetInfo {
        .init(id: id, name: "Cardio", machine: machine, minutes: minutes, km: km, at: at(ends))
    }

    private func check(_ parts: [WorkoutSplit.Part], within length: Double, file: StaticString = #filePath, line: UInt = #line) {
        for p in parts {
            XCTAssertGreaterThan(p.end, p.start, file: file, line: line)
            XCTAssertGreaterThanOrEqual(p.start, start, file: file, line: line)
            XCTAssertLessThanOrEqual(p.end, at(length).addingTimeInterval(0.001), file: file, line: line)
        }
        for (a, b) in zip(parts, parts.dropFirst()) {
            XCTAssertLessThanOrEqual(a.end.timeIntervalSince(b.start), 0.001, "parts overlap", file: file, line: line)
        }
        XCTAssertEqual(Set(parts.map(\.key)).count, parts.count, "two parts share an id", file: file, line: line)
    }

    func testMachines() {
        func machine(_ id: String) -> CardioMachine? { ExerciseLibrary.exercise(id).flatMap(CardioMachine.of) }
        XCTAssertEqual(machine("db.Walking_Treadmill"), .treadmill)
        XCTAssertEqual(machine("db.Bicycling_Stationary"), .bike)
        XCTAssertEqual(machine("db.Rowing_Stationary"), .rower)
        XCTAssertEqual(machine("db.Elliptical_Trainer"), .elliptical)
        XCTAssertNil(machine("db.Stairmaster"))
        XCTAssertNil(machine("db.Rope_Jumping"))
        XCTAssertNil(machine("goblet-squat"))
        let mine = Exercise(id: ExerciseLibrary.customPrefix + "1", name: "Curved treadmill", category: .cardio, equipment: "", measure: .minutes)
        XCTAssertEqual(CardioMachine.of(mine), .treadmill)
        let plank = Exercise(id: ExerciseLibrary.customPrefix + "2", name: "Rowing hold", category: .core, equipment: "", measure: .seconds)
        XCTAssertNil(CardioMachine.of(plank))
    }

    func testLiftingOnlyStaysOneWorkout() {
        let parts = WorkoutSplit.parts(start: start, end: at(50), sets: [lift(5), lift(40)])
        XCTAssertEqual(parts, [.init(key: "", kind: .strength, start: start, end: at(50))])
        XCTAssertEqual(WorkoutSplit.parts(start: start, end: at(50), sets: []), [])
        XCTAssertEqual(WorkoutSplit.parts(start: start, end: start, sets: [lift(0)]), [])
    }

    func testCardioOnlyHasNoStrength() {
        let parts = WorkoutSplit.parts(start: start, end: at(32), sets: [cardio("a", 30, km: 5, ends: 31)])
        check(parts, within: 32)
        XCTAssertEqual(parts.map(\.kind), [.running])
        XCTAssertEqual(parts[0].start, at(1))
        XCTAssertEqual(parts[0].end, at(31))
        XCTAssertEqual(parts[0].km, 5)
    }

    func testTreadmillAtBothEnds() {
        let parts = WorkoutSplit.parts(start: start, end: at(62), sets: [
            cardio("warm", 10, km: 0.9, ends: 11), lift(20), lift(35), cardio("end", 15, km: 2.5, ends: 60),
        ])
        check(parts, within: 62)
        XCTAssertEqual(parts.map(\.kind), [.walking, .strength, .running])
        // The lifting is what's between them; the odd minutes at each end are nobody's.
        XCTAssertEqual(parts[1].start, at(11))
        XCTAssertEqual(parts[1].end, at(45))
        XCTAssertEqual(parts[1].key, "")
    }

    func testCardioInTheMiddleSplitsTheLifting() {
        let parts = WorkoutSplit.parts(start: start, end: at(60), sets: [lift(10), cardio("bike", 10, km: 4, ends: 30, on: .bike), lift(50)])
        check(parts, within: 60)
        XCTAssertEqual(parts.map(\.kind), [.strength, .cycling, .strength])
        XCTAssertEqual(parts.map(\.key), ["", "bike", "strength2"])
        XCTAssertEqual(parts.reduce(0) { $0 + $1.minutes }, 60, accuracy: 0.01)
    }

    func testTickedLateGoesWhereItFits() {
        // The warm-up was ticked off only at the end, right after the last set.
        let parts = WorkoutSplit.parts(start: start, end: at(60), sets: [lift(25), lift(40), lift(59), cardio("warm", 20, ends: 59.5)])
        check(parts, within: 60)
        XCTAssertEqual(parts.map(\.kind), [.walking, .strength])
        XCTAssertEqual(parts[0].end, at(25))
    }

    func testTooMuchCardioIsSqueezedIntoTheVisit() {
        let parts = WorkoutSplit.parts(start: start, end: at(20), sets: [cardio("a", 30, km: 5, ends: 1), cardio("b", 30, ends: 2, on: .rower), lift(3)])
        check(parts, within: 20)
        XCTAssertEqual(parts.map(\.kind), [.running, .rowing])
        XCTAssertEqual(parts[0].kmh ?? 0, 10, accuracy: 0.01)
    }

    func testBothTickedAtOnceFollowEachOther() {
        let parts = WorkoutSplit.parts(start: start, end: at(40), sets: [cardio("a", 10, ends: 40), cardio("b", 10, ends: 40, on: .bike)])
        check(parts, within: 40)
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts.reduce(0) { $0 + $1.minutes }, 20, accuracy: 0.01)
    }

    func testWalkOrRun() {
        XCTAssertEqual(WorkoutSplit.kind(cardio("a", 60, km: 6.9, ends: 60)), .walking)
        XCTAssertEqual(WorkoutSplit.kind(cardio("a", 60, km: 7, ends: 60)), .running)
        XCTAssertEqual(WorkoutSplit.kind(cardio("a", 60, ends: 60)), .walking)
        var run = cardio("a", 60, ends: 60)
        run.namedRun = true
        XCTAssertEqual(WorkoutSplit.kind(run), .running)
    }

    func testAddingADistanceLaterKeepsThePartsAndChangesTheContent() {
        let before = WorkoutSplit.parts(start: start, end: at(60), sets: [lift(20), cardio("t", 20, ends: 58)])
        let after = WorkoutSplit.parts(start: start, end: at(60), sets: [lift(20), cardio("t", 20, km: 3, ends: 58)])
        XCTAssertEqual(before.map(\.key), after.map(\.key))
        XCTAssertNil(before[1].km)
        XCTAssertEqual(after[1].km, 3)
        XCTAssertNotEqual(before, after)
    }

    func testATypingSlipStaysOutOfHealth() {
        let parts = WorkoutSplit.parts(start: start, end: at(60), sets: [cardio("t", 20, km: 200, ends: 58)])
        XCTAssertNil(parts[0].km)
        XCTAssertNil(CardioFormat.stored(0, max: 200))
        XCTAssertEqual(CardioFormat.stored(500, max: 200), 200)
    }

    func testCardioLastHintIncludesOnlyMissingValues() {
        XCTAssertEqual(CardioFormat.lastHint(needDistance: true, needIncline: true, lastDistance: 1.9, lastIncline: 4),
                       "Same as last time, 1.9 km · 4%")
        XCTAssertEqual(CardioFormat.lastHint(needDistance: true, needIncline: false, lastDistance: 1.9, lastIncline: 4),
                       "Same as last time, 1.9 km")
        XCTAssertEqual(CardioFormat.lastHint(needDistance: false, needIncline: true, lastDistance: 1.9, lastIncline: 4),
                       "Same as last time, 4%")
        XCTAssertNil(CardioFormat.lastHint(needDistance: false, needIncline: false, lastDistance: 1.9, lastIncline: 4))
        XCTAssertNil(CardioFormat.lastHint(needDistance: true, needIncline: true, lastDistance: nil, lastIncline: nil))
    }

    func testPastWorkoutTicks() {
        // An hour with 20 minutes of cardio last: two sets share the other 40.
        let t = WorkoutSplit.spread(cardioMinutes: [nil, nil, 20], over: 3600)
        XCTAssertEqual(t[0], 800, accuracy: 0.1)
        XCTAssertEqual(t[1], 1600, accuracy: 0.1)
        XCTAssertEqual(t[2], 2800, accuracy: 0.1)
        XCTAssertEqual(WorkoutSplit.spread(cardioMinutes: [90], over: 3600), [3600])
        XCTAssertEqual(WorkoutSplit.spread(cardioMinutes: [nil], over: 3600), [1800])
    }

    func testCalories() {
        let walk = WorkoutSplit.Part(key: "a", kind: .walking, start: start, end: at(60), km: 5, kmh: 5)
        var hill = walk
        hill.incline = 8
        let flat = CardioCalories.active(walk, weightKg: 80) ?? 0
        XCTAssertEqual(flat, 190, accuracy: 15)
        XCTAssertGreaterThan(CardioCalories.active(hill, weightKg: 80) ?? 0, flat * 1.5)
        XCTAssertNil(CardioCalories.active(walk, weightKg: nil))
        XCTAssertEqual(CardioCalories.met(.running, kmh: 10, incline: nil), 10.5, accuracy: 0.3)
        XCTAssertEqual(CardioCalories.met(.running, kmh: 79, incline: nil), 18)
    }

    func testText() {
        XCTAssertEqual(CardioFormat.line(minutes: 20, km: 3.2, incline: 4), "20 min · 3.2 km · 4% incline")
        XCTAssertEqual(CardioFormat.line(minutes: 20, km: nil, incline: 0), "20 min")
        XCTAssertEqual(CardioFormat.speedLine(km: 3.2, minutes: 20), "9.6 km/h")
        XCTAssertNil(CardioFormat.speedLine(km: nil, minutes: 20))
        XCTAssertNil(CardioFormat.speedLine(km: 3, minutes: 0))
    }
}
