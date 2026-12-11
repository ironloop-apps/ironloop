import XCTest
@testable import Ironloop

final class CaptureRulesTests: XCTestCase {
    func testGuesses() {
        XCTAssertEqual(CaptureRules.guess("buy whey"), .shopping)
        XCTAssertEqual(CaptureRules.guess("Call the bank about the fee"), .todo)
        XCTAssertEqual(CaptureRules.guess("idea: rest timer on watch"), .idea)
        XCTAssertEqual(CaptureRules.guess("remind me to renew insurance"), .reminder)
        XCTAssertEqual(CaptureRules.guess("random thought"), .inbox)
    }

    func testCardNumbersAreRefused() {
        XCTAssertTrue(CaptureRules.looksLikeCardNumber("4111 1111 1111 1111"))
        XCTAssertTrue(CaptureRules.looksLikeCardNumber("card 4111-1111-1111-1111 exp 12/29"))
        XCTAssertFalse(CaptureRules.looksLikeCardNumber("buy 2 packs of milk"))
        XCTAssertFalse(CaptureRules.looksLikeCardNumber("call 98765 43210"))
    }

    func testGuessFallsBackToInboxWhenListIsGone() {
        XCTAssertEqual(CaptureRules.guessKey("buy whey", available: ["inbox", "shopping"]), "shopping")
        XCTAssertEqual(CaptureRules.guessKey("buy whey", available: ["inbox", "todo"]), "inbox")
        XCTAssertEqual(CaptureRules.guessKey("random thought", available: ["inbox"]), "inbox")
    }
}
