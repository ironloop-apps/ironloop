import XCTest
@testable import Ironloop

final class AskIdTests: XCTestCase {
    func testIdStaysWithTheRecordAndNotItsPlace() {
        let a = UUID(), b = UUID()
        // The same record has the same id whatever was logged since, and whatever else is in the list.
        XCTAssertEqual(AskLogic.id("meal", a), AskLogic.id("meal", a))
        XCTAssertNotEqual(AskLogic.id("meal", a), AskLogic.id("meal", b))
        XCTAssertNotEqual(AskLogic.id("meal", a), AskLogic.id("body", a))
    }

    func testIdIsShortAndPlain() {
        let id = AskLogic.id("gym", UUID(uuidString: "ABCDEF12-3456-7890-ABCD-EF1234567890")!)
        XCTAssertEqual(id, "gym-abcdef123456")
    }
}
