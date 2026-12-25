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
final class DoseSyncTests: XCTestCase {
    /// Another device's copy of a dose undone here comes in: it goes, and the stock is as before it.
    func testSettleClearsALateCopy() throws {
        let schema = Schema(AppStore.models)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = container.mainContext
        let time = Calendar.current.startOfDay(for: .now), slot = DoseStock.slot(time)
        let med = Medication(name: "Vitamin D3")
        med.stock = 9
        med.stockDoses = "\(slot)"
        context.insert(med)
        context.insert(DoseLog(medicationID: med.id, scheduledFor: time, takenAt: time, loggedAt: time))
        context.insert(DoseUndo(medicationID: med.id, scheduledFor: time, at: time.addingTimeInterval(60)))
        try context.save()
        XCTAssertTrue(DoseLog.standing(context: context).isEmpty)

        DoseSync.settle(context: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<DoseLog>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<DoseUndo>()), 1)
        XCTAssertEqual(med.stock, 10)

        // Taken after all: the undo has done its work.
        let later = time.addingTimeInterval(120)
        context.insert(DoseLog(medicationID: med.id, scheduledFor: time, takenAt: later, loggedAt: later))
        DoseSync.settle(context: context)
        XCTAssertEqual(DoseLog.standing(context: context).count, 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<DoseUndo>()), 0)
        XCTAssertEqual(med.stock, 9)
    }
}
