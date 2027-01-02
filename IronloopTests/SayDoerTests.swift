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

    private func dueNow(_ c: ModelContext) throws -> (Medication, Date) {
        let now = Date(), minute = Calendar.current.dateComponents([.hour, .minute], from: now)
        let med = Medication(name: "Vitamin D3", times: [(minute.hour ?? 0) * 60 + (minute.minute ?? 0)])
        med.stock = 10
        med.startDate = now.addingTimeInterval(-86_400 * 30)
        med.createdAt = med.startDate
        c.insert(med)
        try c.save()
        return (med, try XCTUnwrap(med.schedule.doses(on: now).first))
    }

    private func standing(_ c: ModelContext) -> DoseLog? { DoseLog.counting(DoseLog.standing(context: c)) }

    /// Said at nine, undone in Meds at half past, read at ten: the undo is the later word. Only a tap
    /// now is later still.
    func testWhatWasUndoneSinceStaysUndone() throws {
        let c = try makeContext(), (med, time) = try dueNow(c), now = Date()
        let said = now.addingTimeInterval(-3600)
        MedActions.apply(.take, med: med, scheduled: time, when: now.addingTimeInterval(-2400), context: c)
        MedActions.apply(.undo, med: med, scheduled: time, when: now.addingTimeInterval(-1800), context: c)
        for at in [said, said.addingTimeInterval(-600)] {
            guard case .already = SayDoer.perform(.dose(med: med.id, time: time, at: at, .take), said: said, context: c) else { return XCTFail("marked over a later undo") }
        }
        XCTAssertNil(standing(c))
        XCTAssertEqual(med.stock, 10)
        guard case .done = SayDoer.perform(.dose(med: med.id, time: time, at: said, .take), said: said, tapped: true, context: c) else { return XCTFail("a tap counts") }
        // With the time you said, not that of the tap.
        XCTAssertEqual(standing(c)?.takenAt, Date(timeIntervalSince1970: said.timeIntervalSince1970.rounded(.down)))
        XCTAssertEqual(med.stock, 9)

        // The same for a habit.
        let habit = Habit(name: "Read"), day = Calendar.current.startOfDay(for: now)
        c.insert(habit)
        HabitSync.set(habit.id, day: day, done: true, when: now.addingTimeInterval(-2400), context: c)
        HabitSync.set(habit.id, day: day, done: false, when: now.addingTimeInterval(-1800), context: c)
        guard case .already = SayDoer.perform(.habit(id: habit.id, day: day), said: said, context: c) else { return XCTFail("ticked over a later untick") }
        XCTAssertTrue(HabitCheck.standing(context: c).isEmpty)
        guard case .done = SayDoer.perform(.habit(id: habit.id, day: day), said: said, tapped: true, context: c) else { return XCTFail("a tap counts") }
    }

    /// "Forgot my metformin" asks, the dose is taken from the lock screen, and then the old card is tapped.
    func testAnOldCardLeavesADoseTakenSince() throws {
        let c = try makeContext(), (med, time) = try dueNow(c), now = Date(), said = now.addingTimeInterval(-3600)
        MedActions.apply(.take, med: med, scheduled: time, when: now.addingTimeInterval(-600), context: c)
        for what in [SayAction.Dose.skip, .undo] {
            guard case .already = SayDoer.perform(.dose(med: med.id, time: time, at: said, what), said: said, tapped: true, context: c) else { return XCTFail("undid a dose taken since") }
        }
        XCTAssertNotNil(standing(c)?.takenAt)
        XCTAssertEqual(med.stock, 9)
        // Said after it was taken: that one is meant.
        let ref = SayDoer.perform(.dose(med: med.id, time: time, at: now, .undo), said: now, tapped: true, context: c)
        guard case .done(let ref) = ref else { return XCTFail("a correction counts") }
        XCTAssertNil(standing(c))
        // Taken again elsewhere: its Undo has nothing left to take back.
        MedActions.apply(.take, med: med, scheduled: time, when: .now.addingTimeInterval(3), context: c)
        XCTAssertFalse(SayDoer.undo(ref, context: c))
        XCTAssertNotNil(standing(c)?.takenAt)
        XCTAssertEqual(med.stock, 9)
    }

    /// Undo and Redo of a skip over a dose taken before it.
    func testRedoOfASkipAfterItsUndo() throws {
        let c = try makeContext(), (med, time) = try dueNow(c), said = Date().addingTimeInterval(-60)
        MedActions.apply(.take, med: med, scheduled: time, when: said.addingTimeInterval(-1200), context: c)
        let skip = SayAction.dose(med: med.id, time: time, at: said, .skip)
        guard case .done(let ref) = SayDoer.perform(skip, said: said, tapped: true, context: c) else { return XCTFail("not skipped") }
        XCTAssertTrue(SayDoer.undo(ref, context: c))
        guard case .done = SayDoer.perform(skip, said: said, tapped: true, undone: .now, context: c) else { return XCTFail("Redo refused") }
        XCTAssertEqual(standing(c)?.skipped, true)
    }

    /// iOS closed the app between writing the dose and noting it on the card.
    func testADoseWrittenJustBeforeTheAppClosedKeepsItsUndo() throws {
        let c = try makeContext(), (med, time) = try dueNow(c), now = Date()
        let take = SayAction.dose(med: med.id, time: time, at: now, .take)
        _ = try write(take, c)
        guard case .done(let ref) = SayDoer.perform(take, said: now, again: true, context: c) else { return XCTFail("its Undo is gone") }
        XCTAssertEqual(med.stock, 9)
        XCTAssertTrue(SayDoer.undo(ref, context: c))
        XCTAssertNil(standing(c))
        MedActions.apply(.take, med: med, scheduled: time, when: now.addingTimeInterval(90), context: c)
        guard case .already = SayDoer.perform(take, said: now, again: true, context: c) else { return XCTFail("another mark isn't its own") }
    }

    /// Undo brings back how it was, not just an open dose.
    func testUndoRestoresWhatWasThereBefore() throws {
        let c = try makeContext(), (med, time) = try dueNow(c)
        let first = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - 1200).rounded(.down))
        MedActions.apply(.take, med: med, scheduled: time, when: first, context: c)
        XCTAssertEqual(med.stock, 9)
        let skip = try write(.dose(med: med.id, time: time, at: .now, .skip), c)
        XCTAssertEqual(standing(c)?.skipped, true)
        XCTAssertEqual(med.stock, 10)
        XCTAssertTrue(SayDoer.stands(skip, context: c))
        XCTAssertTrue(SayDoer.undo(skip, context: c))
        XCTAssertEqual(standing(c)?.takenAt, first)
        XCTAssertEqual(med.stock, 9)
        // And another device tidying up later agrees.
        DoseSync.settle(context: c, imported: true)
        XCTAssertEqual(standing(c)?.takenAt, first)
        XCTAssertEqual(med.stock, 9)

        MedActions.apply(.skip, med: med, scheduled: time, context: c)
        let take = try write(.dose(med: med.id, time: time, at: .now, .take), c)
        XCTAssertTrue(SayDoer.undo(take, context: c))
        XCTAssertNil(standing(c)?.takenAt)
        XCTAssertEqual(standing(c)?.skipped, true)
        XCTAssertEqual(med.stock, 10)
    }

    func testTheCardNoticesWhatWasUndoneElsewhere() throws {
        let c = try makeContext(), (med, time) = try dueNow(c)
        let ref = try write(.dose(med: med.id, time: time, at: .now, .take), c)
        XCTAssertTrue(SayDoer.stands(ref, context: c))
        MedActions.apply(.undo, med: med, scheduled: time, when: .now.addingTimeInterval(2), context: c)
        XCTAssertFalse(SayDoer.stands(ref, context: c))
        let bill = DueItem(kind: .renewal, name: "Domain")
        bill.date = Calendar.current.startOfDay(for: .now)
        c.insert(bill)
        let paid = try write(.bill(id: bill.id, due: bill.current().due, paidAt: .now), c)
        XCTAssertTrue(SayDoer.stands(paid, context: c))
        DueActions.markUnpaid(bill, due: Calendar.current.startOfDay(for: .now), context: c)
        XCTAssertFalse(SayDoer.stands(paid, context: c))
    }

    /// iOS closed the app after the records were written and before the card was: the same rows again.
    func testWrittenTwiceIsThereOnce() throws {
        let c = try makeContext(), end = Date(), row = UUID()
        let soap = CabinetItem(kind: .home, name: "Dish soap", quantity: 2)
        c.insert(soap)
        let squats = SayWorkout(exerciseID: "goblet-squat", reps: 10, sets: 3, weight: 16, end: end, duration: 450)
        let once: [SayAction] = [.workout(squats), .meal(title: "Poha", slot: .breakfast, date: end, eaten: true), .body(.weight, 73.2, nil, date: end), .shopping("eggs"),
                                 .note(text: "Door", list: "inbox", remindAt: nil), .countdown(title: "Goa", date: end, since: false, yearly: false)]
        for a in once {
            guard case .done(let first) = SayDoer.perform(a, said: end, id: row, context: c), case .done(let second) = SayDoer.perform(a, said: end, id: row, before: nil, context: c) else { return XCTFail("\(a)") }
            XCTAssertEqual(first, second)
        }
        XCTAssertEqual(try c.fetchCount(FetchDescriptor<WorkoutSession>()), 1)
        XCTAssertEqual(try c.fetch(FetchDescriptor<WorkoutSession>()).first?.sets.count, 3)
        XCTAssertEqual(try c.fetchCount(FetchDescriptor<Meal>()), 1)
        XCTAssertEqual(try c.fetchCount(FetchDescriptor<BodyReading>()), 1)
        // What is only counted goes by the number it started from.
        let less = SayAction.stock(id: soap.id, by: -1), before = SayDoer.count(for: less, context: c)
        XCTAssertEqual(before, 2)
        for _ in 0..<2 { guard case .done = SayDoer.perform(less, said: end, before: before, context: c) else { return XCTFail() } }
        XCTAssertEqual(soap.quantity, 1)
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
        XCTAssertFalse(SayDoer.stands(note, context: c))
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

extension SayDoerTests {
    /// Either row of "squats and 20 minutes on the treadmill" taken back: the other is as if said alone.
    func testUndoingOneOfTwoRestoresStartAndName() throws {
        for first in [true, false] {
            let schema = Schema(AppStore.models)
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
            let c = container.mainContext, end = Date()
            let squats = SayWorkout(exerciseID: "goblet-squat", reps: 10, sets: 3, weight: 16, end: end, duration: 450)
            let walk = SayWorkout(exerciseID: "db.Walking_Treadmill", reps: 20, km: 1.9, end: end, duration: 1200)
            guard case .done(let a) = SayDoer.perform(.workout(squats), said: end, context: c),
                  case .done(let b) = SayDoer.perform(.workout(walk), said: end, beside: [a], context: c) else { return XCTFail() }
            let s = try XCTUnwrap(try c.fetch(FetchDescriptor<WorkoutSession>()).first)
            XCTAssertEqual(s.startedAt.timeIntervalSince(end), -1650, accuracy: 0.01)
            XCTAssertTrue(SayDoer.undo(first ? a : b, context: c))
            XCTAssertEqual(s.startedAt.timeIntervalSince(end), first ? -1200 : -450, accuracy: 0.01)
            XCTAssertEqual(s.title, ExerciseLibrary.exercise(first ? "db.Walking_Treadmill" : "goblet-squat")?.name)
            XCTAssertTrue(s.sets.allSatisfy { ($0.loggedAt ?? .distantPast) >= s.startedAt && ($0.loggedAt ?? .distantFuture) <= end }, "its sets lie within it")
            // Taken back twice, nothing more moves.
            _ = SayDoer.undo(first ? a : b, context: c)
            XCTAssertEqual(s.startedAt.timeIntervalSince(end), first ? -1200 : -450, accuracy: 0.01)
        }
    }

    /// A card on file from before `took` is read all the same.
    func testAnOlderWorkoutRefIsRead() throws {
        let id = UUID(), set = UUID()
        let old = #"{"workout":{"_0":"\#(id.uuidString)","exercise":"goblet-squat","sets":["\#(set.uuidString)"]}}"#
        XCTAssertEqual(try JSONDecoder().decode(SayRef.self, from: Data(old.utf8)), .workout(id, exercise: "goblet-squat", sets: [set], took: nil))
    }
}
