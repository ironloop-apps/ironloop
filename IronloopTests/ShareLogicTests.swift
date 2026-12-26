import XCTest
@testable import Ironloop

final class ShareLogicTests: XCTestCase {
    func testPreflightStopsWhenNoScreenOrAlreadyOpen() {
        XCTAssertEqual(ShareLogic.preflight(hasFrontController: false, isActivitySheetOpen: false), .noScreen)
        XCTAssertEqual(ShareLogic.preflight(hasFrontController: false, isActivitySheetOpen: true), .noScreen)
        XCTAssertEqual(ShareLogic.preflight(hasFrontController: true, isActivitySheetOpen: true), .alreadyOpen)
        XCTAssertNil(ShareLogic.preflight(hasFrontController: true, isActivitySheetOpen: false))
    }

    func testErrorMessageMatchesFailureReason() {
        XCTAssertNil(ShareLogic.errorMessage(for: .shown, deviceWord: "iPhone"))
        XCTAssertNil(ShareLogic.errorMessage(for: .alreadyOpen, deviceWord: "iPhone"))
        let noScreen = ShareLogic.errorMessage(for: .noScreen, deviceWord: "iPhone") ?? ""
        XCTAssertFalse(noScreen.isEmpty)
        XCTAssertFalse(noScreen.localizedCaseInsensitiveContains("free space"))
        let writeFailed = ShareLogic.errorMessage(for: .writeFailed, deviceWord: "iPad") ?? ""
        XCTAssertTrue(writeFailed.contains("iPad"))
        XCTAssertTrue(writeFailed.localizedCaseInsensitiveContains("free space"))
    }
}
