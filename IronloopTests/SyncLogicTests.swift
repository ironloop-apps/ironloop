import XCTest
@testable import Ironloop

final class SyncLogicTests: XCTestCase {
    private struct Rec: Equatable { let key: String?; let score: Int; let tag: String }

    private func extras(_ recs: [Rec]) -> [String] {
        SyncLogic.extras(recs, key: { $0.key }, score: { $0.score }).map(\.tag)
    }

    func testNoDuplicatesRemovesNothing() {
        XCTAssertEqual(extras([Rec(key: "A", score: 0, tag: "a"), Rec(key: "B", score: 0, tag: "b")]), [])
    }

    func testHigherScoreWins() {
        let recs = [Rec(key: "A", score: 0, tag: "seed"), Rec(key: "A", score: 3, tag: "edited"), Rec(key: "B", score: 0, tag: "b")]
        XCTAssertEqual(extras(recs), ["seed"])
    }

    func testTieKeepsFirst() {
        let recs = [Rec(key: "A", score: 1, tag: "first"), Rec(key: "A", score: 1, tag: "second"), Rec(key: "A", score: 1, tag: "third")]
        XCTAssertEqual(extras(recs), ["second", "third"])
    }

    func testNilKeyNeverDuplicate() {
        XCTAssertEqual(extras([Rec(key: nil, score: 0, tag: "x"), Rec(key: nil, score: 5, tag: "y")]), [])
    }

    func testUntouchedSeedDayLosesToEditedOne() {
        let template = (name: "Full body A", exerciseIDs: ["squat", "bench"])
        let seed = SyncLogic.dayScore(name: "Full body A", exerciseIDs: ["squat", "bench"], template: template)
        let renamed = SyncLogic.dayScore(name: "Legs", exerciseIDs: ["squat", "bench"], template: template)
        let changed = SyncLogic.dayScore(name: "Full body A", exerciseIDs: ["squat"], template: template)
        XCTAssertEqual(seed, 0)
        XCTAssertGreaterThan(renamed, seed)
        XCTAssertGreaterThan(changed, seed)
        XCTAssertGreaterThan(SyncLogic.dayScore(name: "Push", exerciseIDs: [], template: nil), 0)
    }

    func testTakenDoseBeatsSkippedBeatsEmpty() {
        XCTAssertGreaterThan(SyncLogic.doseScore(taken: true, skipped: false), SyncLogic.doseScore(taken: false, skipped: true))
        XCTAssertGreaterThan(SyncLogic.doseScore(taken: false, skipped: true), SyncLogic.doseScore(taken: false, skipped: false))
    }

    func testFilledCardWins() {
        XCTAssertEqual(SyncLogic.filledCount(["", "  ", "O+"], extra: 2), 3)
        XCTAssertEqual(SyncLogic.filledCount(["", ""]), 0)
    }
}
