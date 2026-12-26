import XCTest
@testable import Ironloop

final class VaultLogicTests: XCTestCase {
    func testIdleLockAfterFiveMinutesWithoutTouch() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(VaultLogic.idleTimeout, 300)
        XCTAssertFalse(VaultLogic.shouldIdleLock(isUnlocked: true, hasUnsavedForm: false, lastActivity: start, now: start.addingTimeInterval(299)))
        XCTAssertTrue(VaultLogic.shouldIdleLock(isUnlocked: true, hasUnsavedForm: false, lastActivity: start, now: start.addingTimeInterval(300)))
        XCTAssertTrue(VaultLogic.shouldIdleLock(isUnlocked: true, hasUnsavedForm: false, lastActivity: start, now: start.addingTimeInterval(600)))
    }

    func testIdleLockDoesNotFireWhenLockedOrFormHasChanges() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let later = start.addingTimeInterval(600)
        XCTAssertFalse(VaultLogic.shouldIdleLock(isUnlocked: false, hasUnsavedForm: false, lastActivity: start, now: later))
        XCTAssertFalse(VaultLogic.shouldIdleLock(isUnlocked: true, hasUnsavedForm: true, lastActivity: start, now: later))
        XCTAssertGreaterThanOrEqual(VaultLogic.nextCheckDelay(hasUnsavedForm: true, lastActivity: start, now: later), 1)
        XCTAssertEqual(VaultLogic.nextCheckDelay(hasUnsavedForm: false, lastActivity: start, now: start.addingTimeInterval(120)), 180)
        XCTAssertEqual(VaultLogic.nextCheckDelay(hasUnsavedForm: false, lastActivity: start, now: later), 1)
    }

    func testEmptyMainOnlyShownWhenNotSearching() {
        XCTAssertTrue(VaultLogic.showsEmptyMain(normalCount: 0, isSearching: false))
        XCTAssertFalse(VaultLogic.showsEmptyMain(normalCount: 0, isSearching: true))
        XCTAssertFalse(VaultLogic.showsEmptyMain(normalCount: 2, isSearching: false))
    }

    func testDeleteDialogOnlyStaysOpenWhenOpenActiveAndUncaptured() {
        XCTAssertTrue(VaultLogic.keepsDeleteDialogOpen(isOpen: true, isActive: true, isCaptured: false))
        XCTAssertFalse(VaultLogic.keepsDeleteDialogOpen(isOpen: false, isActive: true, isCaptured: false))
        XCTAssertFalse(VaultLogic.keepsDeleteDialogOpen(isOpen: true, isActive: false, isCaptured: false))
        XCTAssertFalse(VaultLogic.keepsDeleteDialogOpen(isOpen: true, isActive: true, isCaptured: true))
    }
}
