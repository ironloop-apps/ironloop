import SwiftData
import XCTest
@testable import Ironloop

/// Marking bills paid and taking it back. Needs the real models, so it runs in the iOS test target only.
@MainActor
final class DueActionsTests: XCTestCase {
    private var keep: ModelContainer?

    private func makeContext() throws -> ModelContext {
        let schema = Schema(AppStore.models)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        keep = container
        return container.mainContext
    }

    /// Due the day before yesterday, every two months, never paid.
    private func overdue(_ c: ModelContext, _ kind: DueKind = .bill) -> DueItem {
        let item = DueItem(kind: kind, name: "Power")
        item.date = Calendar.current.date(byAdding: .day, value: -2, to: Calendar.current.startOfDay(for: .now))!
        item.repeatRule = .bimonthly
        item.amount = 1200
        c.insert(item)
        return item
    }

    func testUndoPutsBackWhatWasThere() throws {
        let c = try makeContext(), item = overdue(c), due = item.current().due
        XCTAssertEqual(item.current().status, .overdue(days: 2))
        XCTAssertNil(item.lastPaid)
        var p = DueActions.markPaid(item, due: due, context: c)
        XCTAssertGreaterThan(item.current().due, due, "on to the next one at once")
        XCTAssertNotNil(item.lastPaid)
        p = try XCTUnwrap(DueActions.note(1530.5, for: p, context: c))
        XCTAssertEqual(item.amount, 1530.5)
        XCTAssertTrue(DueActions.undo(p, context: c))
        XCTAssertEqual(item.current().status, .overdue(days: 2))
        XCTAssertNil(item.paidCycle)
        XCTAssertNil(item.lastPaid)
        XCTAssertEqual(item.amount, 1200)
    }

    func testUndoKeepsThePaymentBefore() throws {
        let c = try makeContext(), item = overdue(c), due = item.current().due
        let before = item.rule.occurrence(before: due), at = before.addingTimeInterval(3600)
        item.paidCycle = before
        item.paidAt = at
        XCTAssertTrue(DueActions.undo(DueActions.markPaid(item, due: due, context: c), context: c))
        XCTAssertEqual(item.paidCycle, before)
        XCTAssertEqual(item.lastPaid, at)
    }

    func testWhatChangedSinceStands() throws {
        let c = try makeContext(), item = overdue(c), due = item.current().due
        let p = DueActions.markPaid(item, due: due, context: c)
        DueActions.markPaid(item, due: item.current().due, at: .now.addingTimeInterval(5), context: c)
        let now = item.paidCycle
        XCTAssertFalse(DueActions.undo(p, context: c), "says that it no longer applies")
        XCTAssertNil(DueActions.note(5, for: p, context: c))
        XCTAssertEqual(item.paidCycle, now)
        XCTAssertEqual(item.amount, 1200)
    }

    func testOnlyBillsVary() throws {
        let c = try makeContext(), rent = overdue(c, .renewal)
        let p = DueActions.markPaid(rent, due: rent.current().due, context: c)
        XCTAssertFalse(p.varies)
        XCTAssertEqual(DueActions.note(5, for: p, context: c), p)
        XCTAssertEqual(rent.amount, 1200)
        // What pays itself is never yours to mark, whatever is on file from before.
        rent.autoPays = true
        XCTAssertNil(rent.lastPaid)
        XCTAssertFalse(rent.varies)
    }
}
