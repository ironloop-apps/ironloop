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
