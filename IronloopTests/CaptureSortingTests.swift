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

    func testASecretIsKeptWithItsWordsAndMarkedForTheVault() {
        let p = CaptureSorting.vaultPrefix
        XCTAssertEqual(p, "For the Vault: ")
        // An older server's word for it.
        XCTAssertEqual(CaptureSorting.title("Sensitive note — move to Vault", for: "pin 4821"), p + "pin 4821")
        XCTAssertEqual(CaptureSorting.title("sensitive note, move to Vault", for: "pin 4821"), p + "pin 4821")
        // The server's own: whatever the length or the lines.
        XCTAssertEqual(CaptureSorting.title(p + "a\nb", for: "a\nb"), p + "a\nb")
        let long = String(repeating: "word ", count: 40).trimmingCharacters(in: .whitespaces)
        XCTAssertEqual(CaptureSorting.title(p + long, for: long), p + long)
        // Not marked twice.
        XCTAssertNil(CaptureSorting.title("Sensitive note", for: p + "pin"))
        XCTAssertEqual(CaptureSorting.title(" Sensitive note ", for: "pin 4821"), p + "pin 4821")
        // Only the server's own words, not any title that starts with them.
        XCTAssertEqual(CaptureSorting.title("Sensitive notes for HR", for: "prepare sensitive notes for HR"), "Sensitive notes for HR")
        XCTAssertFalse(CaptureSorting.isSensitiveTitle("Sensitive notes for HR"))
        for same in ["Sensitive note.", "Sensitive note - move to Vault", "Sensitive note: move to the Vault"] {
            XCTAssertTrue(CaptureSorting.isSensitiveTitle(same), same)
        }
        XCTAssertTrue(CaptureSorting.isSensitiveTitle("sensitive note"))
        XCTAssertTrue(CaptureSorting.isForVault(p + "pin 4821"))
        XCTAssertFalse(CaptureSorting.isForVault("pin 4821"))
        XCTAssertFalse(CaptureSorting.isForVault("Note: for the vault"))
    }

    func testATitleThatDropsANumberIsNoTitle() {
        XCTAssertNil(CaptureSorting.title("Call Dr Rao", for: "Call Dr Rao 98450 12345 about the scan"))
        XCTAssertEqual(CaptureSorting.title("Call Dr Rao 98450 12345", for: "call Dr Rao 98450 12345 about the scan"), "Call Dr Rao 98450 12345")
        // Numbers in groups, and times.
        XCTAssertNil(CaptureSorting.title("Pay rent", for: "pay rent 1,500 today"))
        XCTAssertNil(CaptureSorting.title("Pay", for: "pay ₹1,50,000"))
        XCTAssertNil(CaptureSorting.title("Call Anu", for: "call Anu at 10:30"))
        // The reminder says the time instead, but not the amount.
        func at(_ h: Int, _ m: Int) -> Date { Calendar.current.date(from: DateComponents(year: 2030, month: 1, day: 5, hour: h, minute: m))! }
        XCTAssertEqual(CaptureSorting.title("Call Anu", for: "call Anu at 10:30", remindAt: at(10, 30)), "Call Anu")
        XCTAssertEqual(CaptureSorting.title("Call Anu", for: "call Anu at 10:30", remindAt: at(22, 30)), "Call Anu")
        XCTAssertEqual(CaptureSorting.title("Call Anu", for: "call Anu at 22:30", remindAt: at(22, 30)), "Call Anu")
        XCTAssertEqual(CaptureSorting.title("Call Anu", for: "call Anu at 9:05", remindAt: at(9, 5)), "Call Anu")
        // A reminder at another time doesn't say this one.
        XCTAssertNil(CaptureSorting.title("Call Anu", for: "call Anu at 10:30", remindAt: at(11, 30)))
        XCTAssertNil(CaptureSorting.title("Call Anu", for: "call Anu at 10:30", remindAt: at(10, 45)))
        XCTAssertNil(CaptureSorting.title("Pay rent", for: "pay rent 1,500 at 10:30", remindAt: at(10, 30)))
        XCTAssertEqual(CaptureSorting.title("Pay rent 1500", for: "pay rent 1,500 today"), "Pay rent 1500")
        XCTAssertEqual(CaptureSorting.title("Pay rent 1,500", for: "pay rent 1500"), "Pay rent 1,500")
        XCTAssertEqual(CaptureSorting.numbers(in: "₹1,50,000, call 10:30. then 98450 12345."), ["150000", "1030", "98450", "12345"])
        // Short numbers are no loss.
        XCTAssertEqual(CaptureSorting.title("Buy eggs", for: "buy 12 eggs please"), "Buy eggs")
    }
}
