import XCTest
@testable import Ironloop

final class BackupUploadLogicTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func state(_ file: String = "a.bin", age: TimeInterval = 0) -> BackupUploadLogic.State {
        .init(file: file, keyID: "k", started: now.addingTimeInterval(-age), size: 15_000_000, vaultOpens: true)
    }

    func testOnlyTheServersYesCountsAsBackedUp() {
        XCTAssertEqual(BackupUploadLogic.outcome(status: 201), .done)
        XCTAssertEqual(BackupUploadLogic.outcome(status: 200), .failed)
        XCTAssertEqual(BackupUploadLogic.outcome(status: 500), .failed)
        XCTAssertEqual(BackupUploadLogic.outcome(status: nil), .failed)
        XCTAssertEqual(BackupUploadLogic.outcome(status: 401), .badToken)
    }

    func testTooLargeHasItsOwnPlainMessage() {
        XCTAssertEqual(BackupUploadLogic.outcome(status: 413), .tooLarge)
        let text = BackupUploadLogic.message(.tooLarge, size: 1, vaultOpens: true)
        XCTAssertTrue(text.contains("larger than your server accepts"))
        XCTAssertNotEqual(text, BackupUploadLogic.message(.failed, size: 1, vaultOpens: true))
    }

    func testDoneNamesTheSizeAndTheVault() {
        XCTAssertTrue(BackupUploadLogic.message(.done, size: 15_000_000, vaultOpens: true).hasPrefix("Backed up "))
        XCTAssertTrue(BackupUploadLogic.message(.done, size: 15_000_000, vaultOpens: false).contains("vault"))
    }

    func testAnUploadTheSystemHasGivenUpOnIsLost() {
        XCTAssertFalse(BackupUploadLogic.isLost(state(age: 3600), now: now))
        XCTAssertFalse(BackupUploadLogic.isLost(state(age: BackupUploadLogic.window), now: now))
        XCTAssertTrue(BackupUploadLogic.isLost(state(age: BackupUploadLogic.window + 7200), now: now))
    }

    func testAnUploadOlderThanThreeHoursIsReplaced() {
        XCTAssertFalse(BackupUploadLogic.isOld(state(age: 2 * 3600), now: now))
        XCTAssertTrue(BackupUploadLogic.isOld(state(age: 3 * 3600 + 60), now: now))
    }

    func testOldFilesGoButTheOneOnItsWayStays() {
        XCTAssertEqual(BackupUploadLogic.leftOver(["a.bin", "b.bin"], keeping: state("a.bin")), ["b.bin"])
        XCTAssertEqual(BackupUploadLogic.leftOver(["a.bin"], keeping: nil), ["a.bin"])
        // The one being sealed has no state yet.
        XCTAssertEqual(BackupUploadLogic.leftOver(["a.bin", "b.bin", "c.bin"], keeping: state("a.bin"), sealing: "b.bin"), ["c.bin"])
    }

    func testStateSurvivesBeingWrittenDown() throws {
        let s = state()
        XCTAssertEqual(try JSONDecoder().decode(BackupUploadLogic.State.self, from: JSONEncoder().encode(s)), s)
    }

    func testTheOldBackupNoteComesAfterAWeekOnly() {
        let day: TimeInterval = 86400
        XCTAssertNil(BackupUploadLogic.staleNote(last: now.addingTimeInterval(-6 * day), now: now, automatic: true))
        XCTAssertNotNil(BackupUploadLogic.staleNote(last: now.addingTimeInterval(-8 * day), now: now, automatic: true))
        XCTAssertNil(BackupUploadLogic.staleNote(last: now.addingTimeInterval(-8 * day), now: now, automatic: false))
        XCTAssertNil(BackupUploadLogic.staleNote(last: nil, now: now, automatic: true))
    }
}
