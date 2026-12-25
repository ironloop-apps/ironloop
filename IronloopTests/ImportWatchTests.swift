import XCTest
@testable import Ironloop

/// When the app may change records by itself. Times are seconds on one clock.
final class ImportWatchTests: XCTestCase {
    private func at(_ s: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + s) }

    private func watch(online: Bool = true) -> ImportWatch {
        var w = ImportWatch()
        w.mirrors = true
        if online { w.network(up: true, at(-10_000)) }
        return w
    }

    func testWithoutICloudNothingWaits() {
        XCTAssertTrue(ImportWatch().caughtUp(at(0)))
    }

    func testAnImportInFrontCounts() {
        var w = watch()
        w.cameToFront(at(0))
        XCTAssertFalse(w.caughtUp(at(1)))
        w.importStarted()
        w.importEnded(true, at(3))
        XCTAssertTrue(w.caughtUp(at(5)))
        XCTAssertTrue(w.caughtUp(at(3600)), "for as long as the app stays in front")
        // A glance at Notification Center is not leaving.
        w.cameToFront(at(4000))
        XCTAssertTrue(w.caughtUp(at(4001)))
    }

    /// A push brought something in this morning; what came after that isn't here yet.
    func testAnImportInTheBackgroundDoesNotCountLater() {
        var w = watch()
        w.cameToFront(at(0))
        w.importEnded(true, at(1))
        w.left()
        XCTAssertFalse(w.caughtUp(at(100)))
        w.importStarted()
        w.importEnded(true, at(1000))
        XCTAssertTrue(w.caughtUp(at(1002)), "what follows from it can be done right away")
        XCTAssertFalse(w.caughtUp(at(20_000)))
        w.cameToFront(at(20_000))
        XCTAssertFalse(w.caughtUp(at(20_001)))
        w.importStarted()
        w.importEnded(true, at(20_004))
        XCTAssertTrue(w.caughtUp(at(20_006)))
    }

    /// It ended just before the app was left, and what was to follow only runs when it wakes up.
    func testAnImportFinishingAfterLeaving() {
        var w = watch()
        w.cameToFront(at(0))
        w.importStarted()
        w.left()
        w.importEnded(true, at(10))
        XCTAssertTrue(w.caughtUp(at(12)))
        XCTAssertFalse(w.caughtUp(at(7200)))
        w.cameToFront(at(7200))
        XCTAssertFalse(w.caughtUp(at(7201)))
    }

    /// iCloud may say nothing when nothing changed.
    func testNoImportAtAll() {
        var w = watch()
        w.cameToFront(at(0))
        XCTAssertFalse(w.caughtUp(at(59)))
        XCTAssertTrue(w.caughtUp(at(60)))
    }

    func testOfflineIsNotSilence() {
        var w = watch(online: false)
        w.cameToFront(at(0))
        XCTAssertFalse(w.caughtUp(at(100_000)))
        w.network(up: true, at(100_000))
        w.network(up: true, at(100_030))
        XCTAssertFalse(w.caughtUp(at(100_059)))
        XCTAssertTrue(w.caughtUp(at(100_060)))
        w.network(up: false, at(100_070))
        XCTAssertFalse(w.caughtUp(at(100_200)))
    }

    /// Started or failed: there is something, and it isn't here. However long ago the last one was.
    func testAnImportThatDoesNotSucceed() {
        var w = watch()
        w.cameToFront(at(0))
        w.importStarted()
        XCTAssertFalse(w.caughtUp(at(300)))
        w.importEnded(false, at(301))
        XCTAssertFalse(w.caughtUp(at(5 * 86_400)))
        w.importStarted()
        w.importEnded(true, at(5 * 86_400 + 1))
        XCTAssertTrue(w.caughtUp(at(5 * 86_400 + 60)))
    }

    /// Imports come in bursts: not between two of them.
    func testBetweenTwoImports() {
        var w = watch()
        w.cameToFront(at(0))
        w.importEnded(true, at(2))
        w.importStarted()
        XCTAssertFalse(w.caughtUp(at(4)))
        w.importEnded(true, at(6))
        XCTAssertTrue(w.caughtUp(at(8)))
    }
}
