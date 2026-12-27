import SwiftData
import XCTest
@testable import Ironloop

// Tests that need SwiftData models or SwiftUI views, so they run only in the iOS test
// target. Pure-logic tests live in the other files and also run on Linux via `swift test`.

final class DueScanTests: XCTestCase {
    func testParsesScanDate() {
        let d = DueEditView.isoDay("2028-03-14")!
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        XCTAssertEqual([c.year, c.month, c.day], [2028, 3, 14])
        XCTAssertNil(DueEditView.isoDay("14/03/2028"))
    }

    func testDecodesServerReply() throws {
        let json = #"{"kind":"warranty","name":"LG washing machine","due_day":null,"date":"2028-03-14","repeat":"none","amount":38990,"notes":"Bought at Croma","unreadable":false}"#
        let r = try JSONDecoder().decode(ServerAPI.DueScan.self, from: Data(json.utf8))
        XCTAssertEqual(r.repeat, "none")
        XCTAssertEqual(r.amount, 38990)
    }
}

final class WeightGoalTests: XCTestCase {
    func testWeightFractionBothWays() {
        XCTAssertEqual(GoalProgress.weightFraction(start: 80, now: 77, target: 74), 0.5, accuracy: 0.001)
        XCTAssertEqual(GoalProgress.weightFraction(start: 60, now: 63, target: 66), 0.5, accuracy: 0.001)
        XCTAssertEqual(GoalProgress.weightFraction(start: 80, now: 82, target: 74), 0)
        XCTAssertEqual(GoalProgress.weightFraction(start: 80, now: 73, target: 74), 1)
    }
}

final class SharedFileTests: XCTestCase {
    func testNothingSharedStays() throws {
        let file = try SharedFile.write(Data("page".utf8), name: "Lab report 1.jpg")
        XCTAssertEqual(try Data(contentsOf: file), Data("page".utf8))
        XCTAssertTrue(file.path.hasPrefix(SharedFile.folder.path))
        SharedFile.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: SharedFile.folder.path))
    }
}

/// The widgets read as little as Home does, and still know what happened long ago.
@MainActor
final class WidgetSnapshotTests: XCTestCase {
    func testTheGymAfterALongBreak() throws {
        let schema = Schema(AppStore.models)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let c = container.mainContext
        GymSeed.seedPlanIfNeeded(c, force: true)
        let days = try c.fetch(FetchDescriptor<WorkoutDay>(sortBy: [SortDescriptor(\.order)])).map(\.program)
        try XCTSkipIf(days.count < 2)
        func workout(_ day: ProgramDay, _ ago: Double, finished: Bool = true) {
            let s = WorkoutSession(dayID: day.id, startedAt: .now.addingTimeInterval(-ago * 86400))
            if finished { s.finishedAt = s.startedAt.addingTimeInterval(3600) }
            c.insert(s)
            let set = LoggedSet(exerciseID: day.slots[0].exerciseID, index: 0, weight: 10, reps: 10)
            set.done = true
            s.sets = [set]
        }
        workout(days[1], 210)
        workout(days[0], 200)
        try c.save()
        let s = WidgetSync.snapshot(context: c)
        XCTAssertEqual(s.gym.title, days[1].title, "the plan goes on where it stopped")
        XCTAssertEqual(try XCTUnwrap(s.gym.lastWorkout).timeIntervalSinceNow, -200 * 86400, accuracy: 60)
        XCTAssertFalse(s.gym.inProgress)
        workout(days[0], 60, finished: false)
        try c.save()
        XCTAssertTrue(WidgetSync.snapshot(context: c).gym.inProgress, "left open for weeks")
    }
}

final class GymHistoryTests: XCTestCase {
    func testFreeWorkoutsDontMoveTheRotation() {
        let done = WorkoutSession(dayID: "A", startedAt: Date().addingTimeInterval(-86400))
        done.finishedAt = done.startedAt.addingTimeInterval(3600)
        let free = WorkoutSession(dayID: GymPlan.freeDayID, startedAt: Date().addingTimeInterval(-3600))
        free.finishedAt = .now
        XCTAssertEqual(GymHistory([done, free]).lastDayID, "A")
    }
}

@MainActor
final class PutAwayWorkoutTests: XCTestCase {
    /// Started here, opened and ticked on the other device, and left here with nothing ticked: it was deleted, with
    /// what was ticked. Put away instead, it isn't shown until a ticked set comes in, and then it closes by itself.
    func testAWorkoutThatWentOnElsewhereComesBack() throws {
        let schema = Schema(AppStore.models)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = container.mainContext, start = Date.now.addingTimeInterval(-6 * 3600)
        let session = WorkoutSession(dayID: "A", startedAt: start)
        context.insert(session)
        for i in 0..<2 { session.sets.append(LoggedSet(exerciseID: "goblet-squat", index: i, weight: 10, reps: 10)) }
        session.putAwayAt = start.addingTimeInterval(60)
        try context.save()

        StaleWorkout.tidy(context: context)
        XCTAssertFalse(session.isOpen)
        XCTAssertFalse(session.isFinished)
        XCTAssertEqual(try context.fetch(HomeReads.openWorkout).count, 0)

        let set = try XCTUnwrap(session.sets(for: "goblet-squat").first), at = start.addingTimeInterval(1800)
        set.done = true
        set.loggedAt = at
        try context.save()
        StaleWorkout.tidy(context: context)
        XCTAssertNil(session.putAwayAt)
        XCTAssertEqual(session.finishedAt, at)
        XCTAssertEqual(session.sets.filter(\.done).count, 1)
    }

    /// Finished yesterday, then opened to correct it, and iOS closed the app: whatever is unticked in it by then stays,
    /// and so does the workout, also with nothing ticked at all.
    func testACorrectedWorkoutStaysAsYouLeftIt() throws {
        let schema = Schema(AppStore.models)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = container.mainContext, start = Date.now.addingTimeInterval(-26 * 3600)
        for ticked in 0...1 {
            let session = WorkoutSession(dayID: "A", startedAt: start)
            session.finishedAt = start.addingTimeInterval(3600)
            context.insert(session)
            for i in 0..<3 {
                let set = LoggedSet(exerciseID: "goblet-squat", index: i, weight: 10, reps: 10)
                session.sets.append(set)
                set.done = i < ticked
                set.loggedAt = set.done ? start.addingTimeInterval(600) : nil
            }
            // Also one that closed by itself: opened since, it is yours.
            UserDefaults.standard.set([session.id.uuidString: start.timeIntervalSince1970], forKey: "gym.closedHere")
            StaleWorkout.opened(session, isLive: false)
            StaleWorkout.onScreen = nil
            try context.save()
            StaleWorkout.tidy(context: context)
            XCTAssertEqual(session.finishedAt, start.addingTimeInterval(3600))
            XCTAssertNil(session.putAwayAt)
            XCTAssertEqual(session.sets.count, 3)
        }
    }

    /// The other device closed it while you were still at it here: the next set is done now. In one you correct it isn't.
    func testASetTickedLaterIsDatedByWhatYouAreDoing() {
        let end = Date.now.addingTimeInterval(-3600), now = Date.now
        let session = WorkoutSession(dayID: "A", startedAt: end.addingTimeInterval(-3600))
        defer { (StaleWorkout.onScreen, StaleWorkout.liveOnScreen) = (nil, false) }
        StaleWorkout.opened(session)
        XCTAssertEqual(StaleWorkout.tickTime(session, now: now), now)
        session.finishedAt = end
        XCTAssertEqual(StaleWorkout.tickTime(session, now: now), now)
        StaleWorkout.opened(session, isLive: false)
        XCTAssertEqual(StaleWorkout.tickTime(session, now: now), end)
    }

    /// Closed by itself, it loses the sets nobody ticked, but only half a day later.
    func testOneThatClosedByItselfIsTidiedLater() throws {
        let schema = Schema(AppStore.models)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = container.mainContext, start = Date.now.addingTimeInterval(-26 * 3600)
        let session = WorkoutSession(dayID: "A", startedAt: start)
        session.finishedAt = start.addingTimeInterval(600)
        context.insert(session)
        for i in 0..<3 { session.sets.append(LoggedSet(exerciseID: "goblet-squat", index: i, weight: 10, reps: 10)) }
        session.sets[0].done = true
        session.sets[0].loggedAt = start.addingTimeInterval(600)
        try context.save()
        for (hours, left) in [(1.0, 3), (13.0, 1)] {
            UserDefaults.standard.set([session.id.uuidString: Date.now.timeIntervalSince1970 - hours * 3600], forKey: "gym.closedHere")
            StaleWorkout.tidy(context: context)
            XCTAssertEqual(session.sets.count, left)
        }
    }

    /// Closed here at its last set, and then a later one comes in from the other device.
    func testALateSetMovesTheEnd() throws {
        let schema = Schema(AppStore.models)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = container.mainContext, start = Date.now.addingTimeInterval(-6 * 3600), at = start.addingTimeInterval(1800)
        let session = WorkoutSession(dayID: "A", startedAt: start)
        session.finishedAt = start.addingTimeInterval(600)
        context.insert(session)
        let set = LoggedSet(exerciseID: "goblet-squat", index: 0, weight: 10, reps: 10)
        session.sets.append(set)
        set.done = true
        set.loggedAt = at
        try context.save()
        StaleWorkout.tidy(context: context)
        XCTAssertEqual(session.finishedAt, at)
    }
}

/// Records as the version before time zones were kept wrote them, down to the file.
enum RecordsBefore {
    @Model final class Medication {
        var id: UUID = UUID()
        var name: String = ""
        var dose: String = ""
        var formRaw: String = "tablet"
        var instructions: String = ""
        var times: [Int] = [540]
        var weekdays: [Int] = []
        var startDate: Date = Date()
        var endDate: Date?
        var stock: Int?
        var stockDoses: String?
        var unitsPerDose: Int = 1
        var refillWarnDays: Int = 5
        var isActive: Bool = true
        var createdAt: Date = Date()
        init() {}
    }

    @Model final class DoseLog {
        var id: UUID = UUID()
        var medicationID: UUID = UUID()
        var scheduledFor: Date = Date()
        var takenAt: Date?
        var skipped: Bool = false
        var loggedAt: Date?
        init() {}
    }

    @Model final class DueItem {
        var id: UUID = UUID()
        var kindRaw: String = "bill"
        var name: String = ""
        var dueDay: Int = 5
        var date: Date = Date()
        var repeatRaw: String = "yearly"
        var amount: Double?
        var notes: String = ""
        var paidCycle: Date?
        var paidAt: Date?
        var eventIDs: [String] = []
        var createdAt: Date = Date()
        var repeatChosen: Bool = false
        var autoPays: Bool = false
        init() {}
    }
}

@MainActor
final class RecordZoneTests: XCTestCase {
    private let india = TimeZone(identifier: "Asia/Kolkata")!
    private func india(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = india
        return c.date(from: DateComponents(year: 2026, month: 1, day: day, hour: hour, minute: minute))!
    }
    private func here(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: day, hour: hour, minute: minute))!
    }
    private func forget() { for key in [DayZone.zoneKey, DayZone.sinceKey] { UserDefaults.standard.removeObject(forKey: key) } }
    override func setUp() async throws { await MainActor.run { forget() } }
    override func tearDown() async throws { await MainActor.run { forget() } }

    private func container() throws -> ModelContainer {
        let schema = Schema(AppStore.models)
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    /// Taken at home, then you travel: it isn't asked for again, the stock counts it once, and undoing it here undoes it.
    func testADoseTakenBeforeTheTripStaysTaken() throws {
        let box = try container(), context = box.mainContext
        let med = Medication(name: "Aspirin")
        (med.startDate, med.createdAt, med.zone) = (india(1), india(1), india.identifier)
        (med.stock, med.stockDoses) = (9, "\(DoseStock.slot(india(11, 9))):1")
        let log = DoseLog(medicationID: med.id, scheduledFor: india(11, 9), takenAt: india(11, 10), loggedAt: india(11, 10))
        log.zone = india.identifier
        context.insert(med)
        context.insert(log)
        try context.save()

        XCTAssertEqual(med.schedule.doses(on: here(11, 5)), [here(11, 9)])
        XCTAssertEqual(DoseLog.standing(from: here(11), context: context).map(\.slot), [here(11, 9)])
        DoseSync.settle(context: context, imported: true, now: here(11, 12))
        XCTAssertEqual(med.stock, 9)
        XCTAssertTrue(MedActions.apply(.undo, med: med, scheduled: here(11, 9), when: here(11, 20), context: context))
        XCTAssertEqual(med.stock, 10)
        XCTAssertTrue(DoseLog.standing(context: context).isEmpty)
    }

    /// Paid at home: here it is due the same day and paid for it. Taken back and paid here, it is still that day at home.
    func testABillPaidBeforeTheTripStaysPaid() throws {
        let box = try container(), context = box.mainContext
        let item = DueItem(kind: .renewal, name: "Domain")
        item.repeatRule = .monthly
        (item.date, item.paidCycle, item.createdAt, item.zone) = (india(11), india(11), india(1), india.identifier)
        context.insert(item)
        XCTAssertEqual(item.current(now: here(11, 4)).due, here(11))
        XCTAssertEqual(item.current(now: here(11, 4)).status, .paid)
        DueActions.markUnpaid(item, due: here(11), context: context)
        XCTAssertEqual(item.current(now: here(11, 4)).status, .dueToday)
        DueActions.markPaid(item, due: here(11), context: context)
        XCTAssertEqual(item.paidCycle, india(11))
        item.dueDate = here(20)
        XCTAssertEqual(item.date, india(20))
    }

    /// An old bill is pinned to home when it is written to there and its days are days there. Nowhere else, and not
    /// while it isn't known where home is.
    func testAnOldBillGetsItsZoneOnlyWhenItFits() throws {
        let box = try container(), context = box.mainContext
        let elsewhere = DayZone.current == india.identifier ? "Europe/London" : india.identifier
        for (home, paid, zone) in [(DayZone.current, here(5), DayZone.current), (DayZone.current, here(5, 7, 15), nil), (elsewhere, here(5), nil), (nil, here(5), nil)] as [(String?, Date, String?)] {
            forget()
            // The bill came from a device that still had the version before.
            if let home { DayZone.remember(home, now: here(1)) }
            let item = DueItem(kind: .renewal, name: "Domain")
            (item.zone, item.createdAt, item.paidCycle) = (nil, here(3), paid)
            context.insert(item)
            item.dueDate = here(20)
            XCTAssertEqual(item.zone, zone)
            XCTAssertTrue(Calendar.current.isDate(item.dueDate, inSameDayAs: here(20)))
            XCTAssertEqual(item.paidCycle, paid)
        }
    }

    /// Paid for the first time on a trip, taken back, paid again: at home it is due on its own day, and paid.
    func testAnOldBillPaidOnATripKeepsItsDay() throws {
        for rule in [Repeat.yearly, .none] {
            forget()
            let box = try container(), context = box.mainContext
            let item = DueItem(kind: .renewal, name: "Domain")
            item.repeatRule = rule
            (item.zone, item.date, item.createdAt) = (nil, india(5), india(1))
            context.insert(item)
            let due = item.current(now: here(4, 12)).due
            XCTAssertTrue(DueActions.undo(DueActions.markPaid(item, due: due, at: here(4, 12), context: context), context: context))
            DueActions.markPaid(item, due: due, at: here(4, 12), context: context)
            DueActions.markPaid(item, due: due, at: here(4, 13), context: context)
            XCTAssertNil(item.zone)
            XCTAssertEqual(item.date, india(5))
            DayZone.remember(india.identifier, now: india(6))
            XCTAssertEqual(item.current(now: here(5, 1)).due, here(5))
            XCTAssertEqual(item.current(now: here(5, 1)).status, .paid, "\(rule)")
        }
    }

    /// A device with the version before writes its own midnight into a bill that has a zone: January stays January.
    func testAPaymentFromTheVersionBeforeIsReadWhereItWasWritten() throws {
        let item = DueItem(kind: .bill, name: "Card")
        item.repeatRule = .monthly
        (item.zone, item.createdAt, item.paidCycle) = ("Pacific/Honolulu", here(1), here(1))
        XCTAssertEqual(item.paidFor, here(1))
        item.zone = "Pacific/Auckland"
        XCTAssertEqual(item.paidFor, here(1))
    }

    /// Both doses of the day the clocks changed were taken in the version before, an hour apart: the moment in the later
    /// one's record is the time of the earlier one now. The stock fell by one more with every sync and every tap.
    func testTheStockStaysAfterAClockChangeDay() throws {
        let berlin = TimeZone(identifier: "Europe/Berlin")!
        func at(_ day: Int, _ hour: Int, _ zone: TimeZone) -> Date {
            var c = Calendar(identifier: .gregorian)
            c.timeZone = zone
            return c.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour))!
        }
        let box = try container(), context = box.mainContext, zone = Calendar.current.timeZone
        DayZone.remember(berlin.identifier, now: at(26, 6, berlin))
        let med = Medication(name: "Aspirin", times: [480, 540])
        (med.zone, med.startDate, med.createdAt, med.stock) = (nil, at(1, 0, berlin), at(1, 0, berlin), 20)
        // Minutes counted from midnight: an hour early on the clock.
        let taken = [8, 9].map { at(25, 0, berlin).addingTimeInterval(Double($0) * 3600) }
        med.stockDoses = taken.map { "\(DoseStock.slot($0)):1" }.joined(separator: ",")
        context.insert(med)
        for t in taken {
            let log = DoseLog(medicationID: med.id, scheduledFor: t, takenAt: t, loggedAt: t)
            log.zone = nil
            context.insert(log)
        }
        try context.save()
        for (hour, left) in [(8, 19), (9, 18)] {
            XCTAssertTrue(MedActions.apply(.take, med: med, scheduled: at(26, hour, zone), when: at(26, hour, zone), context: context))
            for _ in 0..<3 { DoseSync.settle(context: context, imported: true, now: at(26, 20, zone)) }
            XCTAssertEqual(med.stock, left)
        }
        DoseSync.refill(med, by: 10, now: at(26, 21, zone), context: context)
        XCTAssertEqual(med.stock, 28)
        XCTAssertTrue(MedActions.apply(.undo, med: med, scheduled: at(25, 9, zone), when: at(26, 21, zone), context: context))
        for _ in 0..<3 { DoseSync.settle(context: context, imported: true, now: at(26, 22, zone)) }
        XCTAssertEqual(med.stock, 29)
        XCTAssertEqual(DoseLog.standing(context: context).map(\.slot), [at(26, 9, zone), at(26, 8, zone), at(25, 8, zone)])
        XCTAssertNil(med.zone, "the stock says nothing about its days")
    }

    /// Taken at 1:30 at home, on the night the clock skips that here. A refill here, and home again: it is counted once.
    func testADoseAtATimeTheClockSkipsHereIsCountedOnce() throws {
        let box = try container(), context = box.mainContext, zone = Calendar.current.timeZone
        func shown(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
        }
        let taken = DayZone.moved(shown(28, 1, 30), from: zone, to: india).addingTimeInterval(86_400)
        let med = Medication(name: "Aspirin", times: [90])
        (med.zone, med.startDate, med.createdAt) = (india.identifier, india(1), india(1))
        let log = DoseLog(medicationID: med.id, scheduledFor: taken, takenAt: taken, loggedAt: taken)
        log.zone = india.identifier
        context.insert(med)
        context.insert(log)
        try context.save()
        DoseSync.refill(med, by: 10, now: shown(29, 20), context: context)
        XCTAssertEqual(med.stock, 10)
        // What is noted is the moment in its record, so it reads as that dose anywhere.
        XCTAssertEqual(DoseStock(left: 10, saved: med.stockDoses).counted?.keys.first, DoseStock.slot(taken))
    }

    /// A dose taken away from home is written as the time it is at home: an iPad there with the version before looks for
    /// exactly that moment, in the record and in the stock.
    func testADoseTakenAwayIsWrittenAsAtHome() throws {
        let box = try container(), context = box.mainContext
        let med = Medication(name: "Aspirin")
        (med.zone, med.startDate, med.createdAt, med.stock, med.stockDoses) = (india.identifier, india(1), india(1), 10, "")
        context.insert(med)
        XCTAssertTrue(MedActions.apply(.take, med: med, scheduled: here(11, 9), when: here(11, 9), context: context))
        let log = try XCTUnwrap(context.fetch(FetchDescriptor<DoseLog>()).first)
        XCTAssertEqual(log.scheduledFor, india(11, 9))
        XCTAssertEqual(log.slot, here(11, 9))
        XCTAssertEqual(med.stock, 9)
        // As the version before reads it.
        XCTAssertEqual(DoseStock(left: 9, saved: med.stockDoses).counted, [DoseStock.slot(india(11, 9)): 1])
    }

    /// The time of a taken dose is set right; one that another device undid while the wheel was open stays undone.
    func testTheTimeIsSetOnlyWhileItIsTaken() throws {
        let box = try container(), context = box.mainContext, slot = here(11, 9)
        let med = Medication(name: "Aspirin")
        (med.startDate, med.createdAt, med.stock, med.stockDoses) = (here(1), here(1), 10, "")
        context.insert(med)
        func taken() throws -> [Date] { DoseLog.standing(try context.fetch(FetchDescriptor<DoseLog>()), try context.fetch(FetchDescriptor<DoseUndo>())).compactMap(\.takenAt) }
        XCTAssertTrue(MedActions.apply(.take, med: med, scheduled: slot, when: here(11, 12), context: context))
        MedActions.setTime(here(11, 10), med: med, scheduled: slot, context: context)
        XCTAssertEqual(try taken(), [here(11, 10)])
        XCTAssertEqual(med.stock, 9)
        XCTAssertTrue(MedActions.apply(.undo, med: med, scheduled: slot, context: context))
        MedActions.setTime(here(11, 11), med: med, scheduled: slot, context: context)
        XCTAssertEqual(try taken(), [])
        XCTAssertEqual(med.stock, 10)
    }

    /// Updated while away: where an old medicine was made isn't known, and changing it here doesn't say it was here. Its
    /// stock still knows its doses, those from before and those taken here, whatever home turns out to be.
    func testAnOldMedicineIsNotGivenThisZone() throws {
        let box = try container(), context = box.mainContext, before = india(11, 9)
        let med = Medication(name: "Aspirin")
        (med.zone, med.startDate, med.createdAt, med.endDate) = (nil, india(1), india(1), india(20))
        (med.stock, med.stockDoses) = (9, "\(DoseStock.slot(before)):1")
        let old = DoseLog(medicationID: med.id, scheduledFor: before, takenAt: before, loggedAt: before)
        old.zone = nil
        let new = DoseLog(medicationID: med.id, scheduledFor: here(12, 9), takenAt: here(12, 9), loggedAt: here(12, 9))
        context.insert(med)
        context.insert(old)
        context.insert(new)
        try context.save()
        DoseSync.settle(context: context, imported: true, now: here(12, 20))
        XCTAssertEqual(med.stock, 8, "the new one")
        XCTAssertNil(med.zone)
        XCTAssertEqual(med.endDate, india(20))
        med.lastDay = here(25)
        XCTAssertNil(med.zone)
        XCTAssertTrue(Calendar.current.isDate(try XCTUnwrap(med.lastDay), inSameDayAs: here(25)))
        // Home, and now it is known.
        DayZone.remember(india.identifier, now: india(11, 12))
        DoseSync.settle(context: context, imported: true, now: here(12, 20))
        XCTAssertEqual(med.stock, 8, "neither comes off again")
        XCTAssertTrue(Calendar.current.isDate(try XCTUnwrap(med.lastDay), inSameDayAs: here(25)))
    }

    /// Updated while away, so where the old doses were taken wasn't known when the medicine was saved again. Then it is.
    func testTheStockFindsAnOldDoseWhereverItWasNoted() throws {
        let box = try container(), context = box.mainContext, time = india(11, 9)
        let med = Medication(name: "Aspirin")
        (med.stock, med.stockDoses, med.createdAt) = (9, "\(DoseStock.slot(time)):1", india(1))
        let log = DoseLog(medicationID: med.id, scheduledFor: time, takenAt: time, loggedAt: time)
        log.zone = nil
        context.insert(med)
        context.insert(log)
        try context.save()
        DayZone.remember(india.identifier, now: india(12))
        XCTAssertEqual(log.slot, here(11, 9))
        DoseSync.settle(context: context, imported: true, now: here(11, 12))
        XCTAssertEqual(med.stock, 9, "not taken off again")
        XCTAssertTrue(MedActions.apply(.undo, med: med, scheduled: here(11, 9), when: here(11, 20), context: context))
        XCTAssertEqual(med.stock, 10)
    }

    /// Updated on a trip and used there for most of a year, with a bill paid there: that doesn't make it home. At home
    /// it is learnt, also when the medicine has another time by now.
    func testHomeIsNotLearntFromATrip() throws {
        let trip = -5.5 * 3600
        for (away, learnt) in [(trip, false), (0, true)] {
            forget()
            let box = try container(), context = box.mainContext, first = here(1)
            func day(_ n: Int) -> Date { Calendar.current.date(byAdding: .day, value: n, to: first)! }
            let med = Medication(name: "Aspirin")
            (med.zone, med.createdAt, med.times) = (nil, day(-100), [600])
            context.insert(med)
            for n in -90 ..< 0 {
                let at = day(n).addingTimeInterval(9 * 3600 + away)
                let log = DoseLog(medicationID: med.id, scheduledFor: at, takenAt: at, loggedAt: at)
                log.zone = nil
                context.insert(log)
                context.insert(HabitCheck(habitID: med.id, day: day(n).addingTimeInterval(away)))
            }
            for n in 1...300 { context.insert(HabitCheck(habitID: med.id, day: day(n))) }
            let bill = DueItem(kind: .renewal, name: "Domain")
            (bill.zone, bill.createdAt, bill.paidCycle, bill.paidAt) = (nil, day(-100), day(280), day(281))
            context.insert(bill)
            try context.save()
            SyncTidy.run(context: context)
            XCTAssertEqual(UserDefaults.standard.string(forKey: DayZone.zoneKey), learnt ? DayZone.current : nil)
        }
    }

    /// No habits, and every bill was last paid on the long trip the update came on: the doses from before it tell.
    func testHomeIsNotLearntFromBillsPaidOnATrip() throws {
        for (away, learnt) in [(-5.5 * 3600, false), (0, true)] {
            forget()
            let box = try container(), context = box.mainContext, first = here(1)
            func day(_ n: Int) -> Date { Calendar.current.date(byAdding: .day, value: n, to: first)! }
            let med = Medication(name: "Aspirin")
            (med.zone, med.createdAt) = (nil, day(-400))
            context.insert(med)
            for n in -390 ..< 0 {
                let at = day(n).addingTimeInterval(9 * 3600 + (n < -60 ? away : 0))
                let log = DoseLog(medicationID: med.id, scheduledFor: at, takenAt: at, loggedAt: at)
                log.zone = nil
                context.insert(log)
            }
            for n in 1...8 {
                let bill = DueItem(kind: .renewal, name: "Bill \(n)")
                (bill.zone, bill.createdAt, bill.paidCycle, bill.paidAt) = (nil, day(-300), day(-n), day(-n))
                context.insert(bill)
            }
            try context.save()
            SyncTidy.run(context: context)
            XCTAssertEqual(UserDefaults.standard.string(forKey: DayZone.zoneKey), learnt ? DayZone.current : nil)
        }
    }

    /// Nothing but bills: their last payments can all be from the trip you are on, so they don't tell where home is.
    func testHomeIsNotLearntFromBillsAlone() throws {
        let box = try container(), context = box.mainContext
        for n in 1...8 {
            let bill = DueItem(kind: .bill, name: "Bill \(n)")
            (bill.zone, bill.createdAt, bill.paidCycle, bill.paidAt) = (nil, here(1), here(10 + n), here(10 + n))
            context.insert(bill)
        }
        try context.save()
        SyncTidy.run(context: context)
        XCTAssertNil(DayZone.home)
    }

    /// Updated at home, right after two months away with five habits a day: the last hundreds of ticks are from there.
    func testHomeIsLearntRightAfterALongTrip() throws {
        let first = here(1)
        func day(_ n: Int) -> Date { Calendar.current.date(byAdding: .day, value: n, to: first)! }
        for (before, learnt) in [(300, true), (40, false)] {
            forget()
            let box = try container(), context = box.mainContext
            let bill = DueItem(kind: .bill, name: "Rent")
            (bill.zone, bill.createdAt) = (nil, day(1))
            context.insert(bill)
            for n in -(before + 60) ..< 0 {
                for _ in 0..<5 { context.insert(HabitCheck(habitID: UUID(), day: day(n).addingTimeInterval(n < -60 ? 0 : -5.5 * 3600))) }
            }
            try context.save()
            SyncTidy.run(context: context)
            XCTAssertEqual(DayZone.home, learnt ? DayZone.current : nil, "\(before) days at home before it")
        }
    }

    /// An old record of a dose goes in the same sync that counts its new one: the stock isn't noted under the old.
    func testTheStockIsNotNotedUnderARecordThatGoes() throws {
        let box = try container(), context = box.mainContext, time = here(11, 9)
        let med = Medication(name: "Aspirin")
        (med.zone, med.startDate, med.createdAt, med.stock, med.stockDoses) = (nil, here(1), here(1), 10, "")
        context.insert(med)
        let old = DoseLog(medicationID: med.id, scheduledFor: time, takenAt: time, loggedAt: time)
        old.zone = nil
        context.insert(old)
        context.insert(DoseUndo(medicationID: med.id, scheduledFor: time, at: time.addingTimeInterval(60)))
        context.insert(DoseLog(medicationID: med.id, scheduledFor: time, takenAt: time.addingTimeInterval(120), loggedAt: time.addingTimeInterval(120)))
        try context.save()
        DoseSync.settle(context: context, imported: true, now: here(11, 20))
        XCTAssertEqual(try context.fetch(FetchDescriptor<DoseLog>()).count, 1)
        XCTAssertEqual(med.stock, 9)
        DayZone.remember(DayZone.current == india.identifier ? "Europe/London" : india.identifier, now: here(12))
        DoseSync.settle(context: context, imported: true, now: here(11, 21))
        XCTAssertEqual(med.stock, 9, "not once more")
    }

    /// A file from the version before, opened by this one: at home nothing changes, and later, away, it is all still on
    /// its day. A restored backup is opened the same way.
    func testAnOldFileKeepsItsDays() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("old.store"), id = UUID()
        func write() throws {
            let old = Schema([RecordsBefore.Medication.self, RecordsBefore.DoseLog.self, RecordsBefore.DueItem.self])
            let context = ModelContext(try ModelContainer(for: old, configurations: ModelConfiguration(schema: old, url: url, cloudKitDatabase: .none)))
            let med = RecordsBefore.Medication()
            (med.id, med.name, med.startDate, med.createdAt) = (id, "Aspirin", here(1), here(1))
            context.insert(med)
            for day in 5...11 {
                let log = RecordsBefore.DoseLog()
                (log.medicationID, log.scheduledFor, log.takenAt, log.loggedAt) = (id, here(day, 9), here(day, 9, 5), here(day, 9, 5))
                context.insert(log)
            }
            let bill = RecordsBefore.DueItem()
            (bill.name, bill.kindRaw, bill.repeatRaw, bill.date, bill.createdAt) = ("Domain", "renewal", "monthly", here(10, 18), here(1))
            (bill.paidCycle, bill.paidAt) = (here(10), here(10, 19))
            context.insert(bill)
            try context.save()
        }
        try write()
        let new = Schema(AppStore.models)
        let box = try ModelContainer(for: new, configurations: ModelConfiguration(schema: new, url: url, cloudKitDatabase: .none))
        let context = box.mainContext, days = (5...11).reversed().map { here($0, 9) }
        XCTAssertEqual(DoseLog.standing(context: context).map(\.slot), days)
        XCTAssertNil(UserDefaults.standard.string(forKey: DayZone.zoneKey))
        SyncTidy.run(context: context)
        XCTAssertEqual(UserDefaults.standard.string(forKey: DayZone.zoneKey), DayZone.current)
        let logs = DoseLog.standing(context: context), med = try XCTUnwrap(context.fetch(FetchDescriptor<Medication>()).first)
        XCTAssertEqual(logs.map(\.slot), days)
        XCTAssertTrue(logs.allSatisfy { $0.zone == nil }, "read only: nothing is written over the old records")
        XCTAssertEqual(med.schedule.doses(on: here(11)), [here(11, 9)])
        let bill = try XCTUnwrap(context.fetch(FetchDescriptor<DueItem>()).first)
        XCTAssertEqual(bill.current(now: here(10, 20)).status, .paid)
        XCTAssertEqual(bill.current(now: here(10, 20)).due, here(10))
        XCTAssertNil(bill.zone)
        XCTAssertTrue(DueActions.undo(DueActions.markPaid(bill, due: bill.current(now: here(12)).due, context: context), context: context))
        XCTAssertEqual(bill.paidCycle, here(10))
    }
}

@MainActor
final class DoseSyncTests: XCTestCase {
    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(AppStore.models)
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    /// Opening the app on old data, before iCloud's changes are in: the medicine isn't saved, or this
    /// copy of it would go over a refill or a new time from the other device.
    func testSettleLeavesTheMedicineAloneBeforeAnImport() throws {
        let container = try makeContainer(), context = container.mainContext
        let time = Calendar.current.startOfDay(for: .now)
        let med = Medication(name: "Vitamin D3")
        med.stock = 9
        med.stockDoses = ""
        let fresh = Medication(name: "Omega-3")
        fresh.stock = 40
        context.insert(med)
        context.insert(fresh)
        for m in [med, fresh] { context.insert(DoseLog(medicationID: m.id, scheduledFor: time, takenAt: time, loggedAt: time)) }
        try context.save()

        DoseSync.settle(context: context, imported: false)
        XCTAssertEqual(med.stock, 9)
        XCTAssertEqual(med.stockDoses, "")
        XCTAssertFalse(context.hasChanges)

        DoseSync.settle(context: context, imported: true)
        XCTAssertEqual(med.stock, 8)
        XCTAssertEqual(fresh.stock, 40)
        XCTAssertNil(fresh.stockDoses, "a first note is no reason to save it")
    }

    /// Another device's copy of a dose undone here comes in: it goes, and the stock is as before it.
    func testSettleClearsALateCopy() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let time = Calendar.current.startOfDay(for: .now), slot = DoseStock.slot(time)
        let med = Medication(name: "Vitamin D3")
        med.stock = 9
        med.stockDoses = "\(slot):1"
        context.insert(med)
        context.insert(DoseLog(medicationID: med.id, scheduledFor: time, takenAt: time, loggedAt: time))
        context.insert(DoseUndo(medicationID: med.id, scheduledFor: time, at: time.addingTimeInterval(60)))
        try context.save()
        XCTAssertTrue(DoseLog.standing(context: context).isEmpty)

        DoseSync.settle(context: context, imported: true)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<DoseLog>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<DoseUndo>()), 1)
        XCTAssertEqual(med.stock, 10)

        // Taken after all: the undo has done its work.
        let later = time.addingTimeInterval(120)
        context.insert(DoseLog(medicationID: med.id, scheduledFor: time, takenAt: later, loggedAt: later))
        DoseSync.settle(context: context, imported: true)
        XCTAssertEqual(DoseLog.standing(context: context).count, 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<DoseUndo>()), 0)
        XCTAssertEqual(med.stock, 9)
    }

    /// Unticked here, ticked offline on the other device before that: its copy goes when it comes in,
    /// and opening the app doesn't save the habit itself.
    func testUntickClearsALateTick() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let habit = Habit(name: "Read"), today = Calendar.current.startOfDay(for: .now)
        context.insert(habit)
        try context.save()
        HabitSync.set(habit.id, day: today, done: true, context: context)
        XCTAssertEqual(HabitCheck.standing(context: context).count, 1)
        HabitSync.set(habit.id, day: today, done: false, context: context)
        context.insert(HabitCheck(habitID: habit.id, day: today, tickedAt: .now.addingTimeInterval(-60)))
        try context.save()
        XCTAssertTrue(HabitCheck.standing(context: context).isEmpty)
        HabitSync.settle(context: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<HabitCheck>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<HabitUndo>()), 1)
        HabitSync.settle(context: context)
        XCTAssertFalse(context.hasChanges)
        HabitSync.set(habit.id, day: today, done: true, context: context)
        XCTAssertEqual(HabitCheck.standing(context: context).count, 1)
    }

    /// A tick made in another time zone starts at another hour. The widget shows it, so it unticks it.
    func testWidgetUnticksByDay() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let habit = Habit(name: "Read"), today = Calendar.current.startOfDay(for: .now)
        context.insert(habit)
        context.insert(HabitCheck(habitID: habit.id, day: today.addingTimeInterval(3 * 3600), tickedAt: .now.addingTimeInterval(-60)))
        try context.save()
        HabitSync.set(habit.id, day: .now, wholeDay: true, done: true, context: context)
        XCTAssertEqual(HabitCheck.standing(context: context).count, 1)
        HabitSync.set(habit.id, day: .now, wholeDay: true, done: false, context: context)
        XCTAssertTrue(HabitCheck.standing(context: context).isEmpty)
    }
}
