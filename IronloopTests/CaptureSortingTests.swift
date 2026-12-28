import XCTest
@testable import Ironloop

final class CaptureSortingTests: XCTestCase {
    func testShortTitleReplacesAShortLine() {
        XCTAssertEqual(CaptureSorting.title("Call the bank", for: "call the bank tomorrow at 11am"), "Call the bank")
    }

    func testEmptyTitleKeepsTheNote() {
        XCTAssertNil(CaptureSorting.title("", for: "call the bank"))
        XCTAssertNil(CaptureSorting.title("  \n", for: "call the bank"))
    }

    func testSeveralLinesAreKept() {
        XCTAssertNil(CaptureSorting.title("Groceries", for: "milk\neggs\nbread"))
    }

    func testALongNoteIsKept() {
        let long = String(repeating: "word ", count: 20)
        XCTAssertNil(CaptureSorting.title("Words", for: long))
    }

    func testTitleThatLeavesOutAGoodPartIsKept() {
        // 70 characters against a 20-character title: more than max(60, 1.5 x 20).
        let note = String(repeating: "a", count: 70)
        XCTAssertNil(CaptureSorting.title(String(repeating: "b", count: 20), for: note))
        // A long title lets a longer note through: 90 <= 1.5 x 62.
        XCTAssertNotNil(CaptureSorting.title(String(repeating: "b", count: 62), for: String(repeating: "a", count: 90)))
        XCTAssertNotNil(CaptureSorting.title("Short", for: String(repeating: "a", count: 60)))
        XCTAssertNil(CaptureSorting.title("Short", for: String(repeating: "a", count: 61)))
    }

    func testSensitiveTitleIsNeverTaken() {
        XCTAssertNil(CaptureSorting.title("Sensitive note — move to Vault", for: "pin 4821"))
        XCTAssertNil(CaptureSorting.title("sensitive note, move to Vault", for: "pin 4821"))
    }
}
