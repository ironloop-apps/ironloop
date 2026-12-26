import XCTest
@testable import Ironloop

final class TextFindTests: XCTestCase {
    func testFindsByAnyOfItsWords() {
        let passport = ["Passport", "Document", "X 00-01234", "Kept in the blue folder"]
        for q in ["", "  ", "pass", "PASSPORT", "blue pass", "x0001234", "01234", "document"] { XCTAssertTrue(TextFind.matches(q, in: passport), q) }
        for q in ["licence", "pass red", "999"] { XCTAssertFalse(TextFind.matches(q, in: passport), q) }
        XCTAssertTrue(TextFind.matches("hemoglobin a1c", in: ["Hémoglobin A1c"]))
        XCTAssertTrue(TextFind.matches("4111 1111", in: ["4111111111111111"]))
        XCTAssertFalse(TextFind.matches("a", in: []))
    }
}
