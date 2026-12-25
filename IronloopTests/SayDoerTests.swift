import SwiftData
import XCTest
@testable import Ironloop

/// What a row writes, and that Undo leaves everything as it was. Needs the real models, so it runs
/// in the iOS test target only.
@MainActor
final class SayDoerTests: XCTestCase {
    private var keep: ModelContainer?

    private func makeContext() throws -> ModelContext {
        let schema = Schema(AppStore.models)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        keep = container
        return container.mainContext
    }

    private func write(_ a: SayAction, beside: [SayRef] = [], _ c: ModelContext, line: UInt = #line) throws -> SayRef {
        guard case .done(let ref) = SayDoer.perform(a, said: .now, beside: beside, context: c) else {
            XCTFail("not written", line: line)
            throw CancellationError()
        }
        return ref
    }

    private func isAlready(_ a: SayAction, _ c: ModelContext) -> Bool {
        if case .already = SayDoer.perform(a, said: .now, context: c) { return true } else { return false }
    }

    func testADoseAndItsStock() throws {
        let c = try makeContext()
        let now = Date(), minute = Calendar.current.dateComponents([.hour, .minute], from: now)
        let med = Medication(name: "Vitamin D3", times: [(minute.hour ?? 0) * 60 + (minute.minute ?? 0)])
        med.stock = 10
        med.startDate = now.addingTimeInterval(-86_400 * 30)
        med.createdAt = med.startDate
        c.insert(med)
        try c.save()
        let time = try XCTUnwrap(med.schedule.doses(on: now).first)
        let take = SayAction.dose(med: med.id, time: time, at: now, .take)

        let ref = try write(take, c)
        XCTAssertEqual(med.stock, 9)
        XCTAssertEqual(DoseLog.standing(context: c).count, 1)
        // By the widget, by the other device, or the same sentence read again.
        XCTAssertTrue(isAlready(take, c))
        XCTAssertEqual(med.stock, 9)

        XCTAssertTrue(SayDoer.undo(ref, context: c))
        XCTAssertEqual(med.stock, 10)
        XCTAssertTrue(DoseLog.standing(context: c).isEmpty)

        // Put back at once: the time said lies before the undo, and it still counts.
        let again = try write(take, c)
        XCTAssertEqual(med.stock, 9)
        XCTAssertEqual(DoseLog.standing(context: c).filter { $0.takenAt != nil }.count, 1)

        // "Not taken after all", and taking that back.
        let not = try write(.dose(med: med.id, time: time, at: now, .undo), c)
        XCTAssertEqual(med.stock, 10)
        XCTAssertTrue(SayDoer.undo(not, context: c))
        XCTAssertEqual(med.stock, 9)
        XCTAssertTrue(SayDoer.undo(again, context: c))

        let skip = try write(.dose(med: med.id, time: time, at: now, .skip), c)
        XCTAssertEqual(med.stock, 10)
        XCTAssertEqual(DoseLog.standing(context: c).map(\.skipped), [true])
        XCTAssertTrue(SayDoer.undo(skip, context: c))
        XCTAssertTrue(DoseLog.standing(context: c).isEmpty)
    }

    func testExercisesOfOneSentenceAreOneWorkout() throws {
        let c = try makeContext(), end = Date()
        let walk = SayWorkout(exerciseID: "db.Walking_Treadmill", reps: 20, km: 1.9, end: end, duration: 1200)
        let squats = SayWorkout(exerciseID: "goblet-squat", reps: 10, sets: 3, weight: 16, end: end, duration: 450)
        let first = try write(.workout(walk), c)
        let second = try write(.workout(squats), beside: [first], c)
        let all = try c.fetch(FetchDescriptor<WorkoutSession>())
        XCTAssertEqual(all.count, 1)
        let s = try XCTUnwrap(all.first)
        XCTAssertEqual(s.finishedAt, end)
        XCTAssertEqual(s.startedAt.timeIntervalSince(end), -1650, accuracy: 0.01)
        XCTAssertEqual(s.sets.count, 4)
        XCTAssertEqual(s.dayID, GymPlan.freeDayID, "doesn't move the plan on")
        XCTAssertTrue(s.sets.allSatisfy { $0.done && ($0.loggedAt ?? .distantPast) >= s.startedAt && ($0.loggedAt ?? .distantFuture) <= end })

        XCTAssertTrue(SayDoer.undo(first, context: c))
        XCTAssertEqual(try c.fetch(FetchDescriptor<WorkoutSession>()).first?.order, ["goblet-squat"])
        XCTAssertTrue(SayDoer.undo(second, context: c))
        XCTAssertEqual(try c.fetchCount(FetchDescriptor<WorkoutSession>()), 0)
        XCTAssertFalse(SayDoer.undo(second, context: c))
    }

    func testIntoTheOpenWorkout() throws {
        let c = try makeContext()
        let open = WorkoutSession(dayID: "A")
        c.insert(open)
        try c.save()
        var w = SayWorkout(exerciseID: "db.Walking_Treadmill", reps: 20, end: .now, duration: 1200)
        w.intoOpen = true
        let ref = try write(.workout(w), c)
        XCTAssertEqual(open.sets.count, 1)
        XCTAssertFalse(open.isFinished)
        XCTAssertTrue(SayDoer.undo(ref, context: c))
        XCTAssertEqual(try c.fetchCount(FetchDescriptor<WorkoutSession>()), 1, "the open one stays")
    }

    func testBillsHabitsListsAndStock() throws {
        let c = try makeContext()
        CaptureLists.seedIfNeeded(c, force: true)
        let bill = DueItem(kind: .renewal, name: "Domain")
        bill.date = Calendar.current.startOfDay(for: .now)
        let habit = Habit(name: "Read"), soap = CabinetItem(kind: .home, name: "Dish soap", quantity: 2)
        soap.lowAt = 1
        let cut = Countdown(title: "Last haircut", date: .now.addingTimeInterval(-86_400 * 20), since: true)
        c.insert(bill)
        c.insert(habit)
        c.insert(soap)
        c.insert(cut)
        try c.save()

        let due = bill.current().due
        let paid = try write(.bill(id: bill.id, due: due, paidAt: .now), c)
        XCTAssertNotEqual(bill.current().status, .dueToday)
        XCTAssertTrue(isAlready(.bill(id: bill.id, due: due, paidAt: .now), c))
        XCTAssertTrue(SayDoer.undo(paid, context: c))
        XCTAssertEqual(bill.current().status, .dueToday)

        let day = Calendar.current.startOfDay(for: .now)
        let tick = try write(.habit(id: habit.id, day: day), c)
        XCTAssertEqual(HabitCheck.standing(context: c).count, 1)
        XCTAssertTrue(SayDoer.undo(tick, context: c))
        XCTAssertTrue(HabitCheck.standing(context: c).isEmpty)

        let eggs = try write(.shopping("eggs"), c)
        XCTAssertTrue(isAlready(.shopping("eggs"), c))
        XCTAssertTrue(SayDoer.undo(eggs, context: c))
        // Down to the last one: it goes on the shopping list, as with the minus button.
        let less = try write(.stock(id: soap.id, by: -1), c)
        XCTAssertEqual(try c.fetch(FetchDescriptor<CaptureItem>()).filter { !$0.done }.map(\.text), ["Buy Dish soap"])
        XCTAssertTrue(SayDoer.undo(less, context: c))
        XCTAssertEqual(soap.quantity, 2)
        XCTAssertTrue(try c.fetch(FetchDescriptor<CaptureItem>()).allSatisfy(\.done))

        let was = cut.date
        let again = try write(.sinceAgain(id: cut.id, date: day), c)
        XCTAssertEqual(cut.date, day)
        XCTAssertTrue(SayDoer.undo(again, context: c))
        XCTAssertEqual(cut.date, was)

        let note = try write(.note(text: "Call mom", list: "gone", remindAt: .now.addingTimeInterval(-60)), c)
        let item = try XCTUnwrap(try c.fetch(FetchDescriptor<CaptureItem>()).first { $0.text == "Call mom" })
        XCTAssertEqual(item.bucketRaw, "inbox", "its list was deleted")
        XCTAssertNil(item.remindAt, "its time has passed")
        XCTAssertNil(item.unsorted, "already read: not sorted again")
        XCTAssertTrue(SayDoer.undo(note, context: c))
        XCTAssertFalse(SayDoer.exists(note, context: c))
    }

    /// Everything from the database to the decision.
    func testFactsFromTheRecords() throws {
        let c = try makeContext(), cal = Calendar.current
        let now = Date(), minute = cal.dateComponents([.hour, .minute], from: now)
        let med = Medication(name: "Magnesium", times: [(minute.hour ?? 0) * 60 + (minute.minute ?? 0)])
        med.startDate = now.addingTimeInterval(-86_400 * 30)
        med.createdAt = med.startDate
        let paused = Medication(name: "Magnesium citrate")
        paused.isActive = false
        c.insert(med)
        c.insert(paused)
        c.insert(BodyReading(kind: .weight, value: 73.1, date: now.addingTimeInterval(-86_400)))
        let hdd = DueItem(kind: .warranty, name: "Hard disk")
        c.insert(hdd)
        try c.save()

        let names = SaySource.names(c)
        XCTAssertEqual(names.medicines, ["Magnesium"])
        XCTAssertEqual(names.bills, [], "a warranty is nothing to pay")

        let saying = Saying(text: "took my magnesium, weight 73.2", at: now)
        let entries = [SayEntry(kind: .dose, said: "took my magnesium", name: "magnesium", match: "Magnesium"), SayEntry(kind: .body, name: "weight", measure: "weight", amount: 73.2)]
        let rows = SayPlan.rows(SayRead(entries: entries), SaySource.facts(saying, context: c))
        XCTAssertEqual(rows.map(\.state), [.sure, .sure])
        _ = try write(try XCTUnwrap(rows[0].action), c)
        // Said again: it knows.
        XCTAssertEqual(SayPlan.rows(SayRead(entries: entries), SaySource.facts(saying, context: c))[0].state, .nothing)
    }
}
