import SwiftData
import XCTest
@testable import Ironloop

/// That the check-in counts what the modules hold and writes nothing. Needs the real models, so it
/// runs in the iOS test target only.
@MainActor
final class WeekSourceTests: XCTestCase {
    private var keep: ModelContainer?
    private let monday = WeekLogic.reported(.now)
    private func d(_ day: Int, _ hour: Int = 9) -> Date { Calendar.current.date(byAdding: .day, value: day, to: monday)!.addingTimeInterval(Double(hour) * 3600) }

    private func makeContext() throws -> ModelContext {
        let schema = Schema(AppStore.models)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        keep = container
        return container.mainContext
    }

    func testCountsWhatIsThereAndWritesNothing() throws {
        let c = try makeContext()
        let s = WorkoutSession(dayID: "A", startedAt: d(0))
        s.finishedAt = d(0, 10)
        let set = LoggedSet(exerciseID: "goblet-squat", index: 0, weight: 20, reps: 10)
        set.done = true
        s.sets = [set, LoggedSet(exerciseID: "goblet-squat", index: 1, weight: 90, reps: 10)]
        c.insert(s)
        c.insert(WorkoutSession(dayID: "A", startedAt: d(1)))
        c.insert(BodyReading(kind: .weight, value: 73, date: d(1)))
        c.insert(BodyReading(kind: .pulse, value: 60, date: d(1)))
        c.insert(BodyReading(kind: .weight, value: 70, date: d(8)))
        c.insert(Meal(title: "Dal", slot: .lunch, date: d(2)))
        try c.save()
        let look = WeekSource.look(monday, context: c)
        XCTAssertEqual(look.workouts.count, 1, "one still open isn't counted")
        XCTAssertEqual(look.workouts.first?.tops.values.map { $0 }, [20], "only what was ticked")
        XCTAssertEqual(look.weights.map(\.kg), [73])
        XCTAssertEqual(look.meals.count, 1)
        XCTAssertEqual(WeekSource.first(c), monday)
        XCTAssertFalse(c.hasChanges)
    }

    func testDosesOfAMedicineStoppedSinceStillCount() throws {
        let c = try makeContext()
        let now = Medication(name: "A", times: [9 * 60]), old = Medication(name: "B", times: [9 * 60])
        for m in [now, old] {
            m.startDate = d(-30)
            m.createdAt = m.startDate
            c.insert(m)
        }
        old.isActive = false
        let time = try XCTUnwrap(now.schedule.doses(on: d(0)).first)
        c.insert(DoseLog(medicationID: old.id, scheduledFor: time, takenAt: time))
        c.insert(DoseLog(medicationID: now.id, scheduledFor: time, takenAt: time))
        try c.save()
        let doses = WeekSource.look(monday, context: c).doses
        XCTAssertEqual(doses.filter(\.taken).count, 2)
        XCTAssertEqual(doses.count, 8, "seven of the one still taken, one of the other")
    }

    func testATimeChangedSinceLeavesNothingUnmarked() throws {
        let c = try makeContext()
        let med = Medication(name: "A", times: [9 * 60])
        med.startDate = d(-30)
        med.createdAt = med.startDate
        c.insert(med)
        for day in 0..<2 { c.insert(DoseLog(medicationID: med.id, scheduledFor: d(day, 8), takenAt: d(day, 8))) }
        try c.save()
        let doses = WeekSource.look(monday, context: c).doses
        XCTAssertEqual(doses.count, 7)
        XCTAssertEqual(doses.filter(\.taken).count, 2)
    }

    func testBillsOnlyForTheWeekAhead() throws {
        let c = try makeContext()
        func bill(_ name: String, _ date: Date) {
            let i = DueItem(kind: .renewal, name: name)
            i.date = date
            i.repeatRule = .none
            c.insert(i)
        }
        let today = Calendar.current.startOfDay(for: .now)
        bill("Soon", max(today, d(7, 0)))
        bill("Later", d(30, 0))
        try c.save()
        XCTAssertEqual(WeekSource.look(monday, context: c).bills.map(\.name), ["Soon"])
        XCTAssertTrue(WeekSource.look(WeekClock.after(monday, weeks: -1), context: c).bills.isEmpty)
    }
}
