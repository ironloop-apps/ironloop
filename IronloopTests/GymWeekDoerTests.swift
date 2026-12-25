import SwiftData
import XCTest
@testable import Ironloop

/// That looking writes nothing, that a change reaches the plan and that taking it back restores it.
/// Needs the real models, so it runs in the iOS test target only.
@MainActor
final class GymWeekDoerTests: XCTestCase {
    private var keep: ModelContainer?
    private let week = WeekClock.planned(.now)

    private func makeContext() throws -> ModelContext {
        let schema = Schema(AppStore.models)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        keep = container
        GymSeed.addBeginnerPlan(container.mainContext)
        return container.mainContext
    }

    private func day(_ id: String, _ c: ModelContext) throws -> WorkoutDay { try XCTUnwrap(c.fetch(FetchDescriptor<WorkoutDay>()).first { $0.id == id }) }
    private func records(_ c: ModelContext) throws -> [GymWeekRecord] { try c.fetch(FetchDescriptor<GymWeekRecord>()) }
    private func review(_ changes: WeekChange...) -> WeekReview { WeekReview(week: week, changes: changes) }

    func testLookingWritesNothing() throws {
        let c = try makeContext()
        let s = WorkoutSession(dayID: "A", startedAt: week.addingTimeInterval(-2 * 86400))
        s.finishedAt = s.startedAt.addingTimeInterval(3000)
        s.sets = [LoggedSet(exerciseID: "goblet-squat", index: 0, weight: 20, reps: 10)]
        s.sets.first?.done = true
        c.insert(s)
        try c.save()
        let found = GymWeekDoer.review([], sessions: [s], days: try c.fetch(FetchDescriptor<WorkoutDay>()))
        XCTAssertNotNil(found)
        XCTAssertFalse(c.hasChanges)
        XCTAssertTrue(try records(c).isEmpty)
    }

    func testASwapAndBack() throws {
        let c = try makeContext()
        let r = review(WeekChange(kind: .swap, dayID: "B", exerciseID: "leg-press", other: "db.Hack_Squat", title: "", reason: ""))
        XCTAssertTrue(GymWeekDoer.set([r.changes[0].id], used: true, in: r, context: c))
        XCTAssertEqual(try day("B", c).sortedSlots.first?.exerciseID, "db.Hack_Squat")
        XCTAssertEqual(try records(c).first?.changes.first?.state, .used)
        GymWeekDoer.set([r.changes[0].id], used: false, in: r, context: c)
        XCTAssertEqual(try day("B", c).program, BeginnerProgram.dayB)
        XCTAssertEqual(try records(c).count, 1)
    }

    func testFewerSetsAndBackUnlessChangedSince() throws {
        let c = try makeContext()
        let cut = WeekChange.Cut(exerciseID: "plank", from: 3, to: 2)
        let r = review(WeekChange(kind: .fewerSets, dayID: "A", exerciseID: "plank", cuts: [cut], title: "", reason: ""))
        let id = r.changes[0].id
        GymWeekDoer.set([id], used: true, in: r, context: c)
        let slot = try XCTUnwrap(try day("A", c).slots.first { $0.exerciseID == "plank" })
        XCTAssertEqual(slot.sets, 2)
        slot.sets = 4
        GymWeekDoer.set([id], used: false, in: r, context: c)
        XCTAssertEqual(slot.sets, 4, "your own change stands")
    }

    func testTakenOutAndPutBackInItsPlace() throws {
        let c = try makeContext()
        let r = review(WeekChange(kind: .drop, dayID: "A", exerciseID: "lat-pulldown", title: "", reason: ""))
        GymWeekDoer.set([r.changes[0].id], used: true, in: r, context: c)
        XCTAssertEqual(try day("A", c).slots.count, 4)
        GymWeekDoer.set([r.changes[0].id], used: false, in: r, context: c)
        XCTAssertEqual(try day("A", c).program, BeginnerProgram.dayA)
    }

    func testAChangeThatNoLongerFits() throws {
        let c = try makeContext()
        let r = review(WeekChange(kind: .swap, dayID: "gone", exerciseID: "leg-press", other: "db.Hack_Squat", title: "", reason: ""))
        XCTAssertFalse(GymWeekDoer.set([r.changes[0].id], used: true, in: r, context: c))
        XCTAssertEqual(try records(c).first?.changes.first?.state, .left)
    }

    func testClosingLeavesTheRestAlone() throws {
        let c = try makeContext()
        let r = review(WeekChange(kind: .hold, exerciseID: "db-bench-press", weight: 20, title: "", reason: ""), WeekChange(kind: .deload, title: "", reason: ""))
        GymWeekDoer.set([r.changes[0].id], used: true, in: r, context: c)
        GymWeekDoer.close(r, context: c)
        let all = try records(c)
        XCTAssertEqual(all.first?.changes.map(\.state), [.used, .left])
        XCTAssertEqual(all.first?.answered, true)
        let effect = GymWeekDoer.effect(c)
        XCTAssertEqual(effect.lifts["db-bench-press"]?.weight, 20)
        XCTAssertTrue(effect.light.isEmpty)
        XCTAssertEqual(GymWeekDoer.review(all, sessions: [], days: [])?.answered, true)
    }

    func testTheLaterOfTwoDevicesCounts() throws {
        let a = GymWeekRecord(week: "2026-12-28"), b = GymWeekRecord(week: "2026-12-28")
        a.at = .now.addingTimeInterval(-60)
        XCTAssertEqual(GymWeekRecord.latest([a, b]).map(\.record.id), [b.id])
    }

    /// One device used a change, the other later closed the week without it. The plan is changed, so
    /// it counts as used, and taking it back takes it back for good.
    func testUsedOnOneDeviceStaysUsed() throws {
        let c = try makeContext()
        let r = review(WeekChange(kind: .swap, dayID: "B", exerciseID: "leg-press", other: "db.Hack_Squat", title: "", reason: ""))
        GymWeekDoer.set([r.changes[0].id], used: true, in: r, context: c)
        try records(c).first?.at = .now.addingTimeInterval(-3600)
        let other = GymWeekRecord(week: WeekClock.key(week))
        var closed = r
        closed.changes[0].state = .left
        other.keep(closed)
        other.answered = true
        c.insert(other)
        try c.save()

        let shown = try XCTUnwrap(GymWeekDoer.review(records(c), sessions: [], days: []))
        XCTAssertEqual(shown.review.changes.map(\.state), [.used])
        XCTAssertTrue(shown.answered)
        GymWeekDoer.set([r.changes[0].id], used: false, in: shown.review, context: c)
        XCTAssertEqual(try day("B", c).program, BeginnerProgram.dayB)
        XCTAssertEqual(try records(c).count, 1)
        XCTAssertEqual(try GymWeekDoer.review(records(c), sessions: [], days: [])?.review.changes.map(\.state), [.open])
    }

    /// "Replace current plan" with the same template: other days, not the old ones again.
    func testAReplacedPlanHasDaysOfItsOwn() throws {
        let c = try makeContext()
        GymSeed.replaceDays(BeginnerProgram.days, context: c)
        let days = try c.fetch(FetchDescriptor<WorkoutDay>()).sorted { $0.order < $1.order }
        XCTAssertEqual(days.map(\.name), BeginnerProgram.days.map(\.title))
        XCTAssertTrue(Set(days.map(\.id)).isDisjoint(with: ["A", "B"]))
        XCTAssertEqual(days.map { $0.sortedSlots.map(\.exerciseID) }, BeginnerProgram.days.map { $0.slots.map(\.exerciseID) })
    }

    func testAWorkoutRemembersWhatWasAsked() {
        let s = WorkoutSession(dayID: "A")
        s.remember(plan: BeginnerProgram.dayA)
        XCTAssertEqual(s.weekWorkout.planned["goblet-squat"], 3)
        XCTAssertEqual(s.weekWorkout.planned.count, 5)
        XCTAssertTrue(WorkoutSession(dayID: "A").weekWorkout.planned.isEmpty)
    }
}
