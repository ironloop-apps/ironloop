import XCTest
@testable import Ironloop

final class CaptureRulesTests: XCTestCase {
    func testDirectListKeySkipsInboxAndMissingLists() {
        let keys = ["inbox", "todo", "shopping", "idea"]
        XCTAssertNil(CaptureRules.directListKey(selected: "inbox", available: keys))
        XCTAssertEqual(CaptureRules.directListKey(selected: "shopping", available: keys), "shopping")
        XCTAssertNil(CaptureRules.directListKey(selected: "deleted", available: keys))
    }

    func testComposerPlaceholderReflectsSelectedList() {
        XCTAssertEqual(
            CaptureRules.composerPlaceholder(selected: "inbox", listName: "Inbox", sayOn: true),
            "What did you do, eat, take, need?"
        )
        XCTAssertEqual(
            CaptureRules.composerPlaceholder(selected: "inbox", listName: "Inbox", sayOn: false),
            "Dump a thought…"
        )
        XCTAssertEqual(
            CaptureRules.composerPlaceholder(selected: "shopping", listName: "Shopping", sayOn: true),
            "Add to Shopping…"
        )
        XCTAssertEqual(
            CaptureRules.composerPlaceholder(selected: "todo", listName: "To-do", sayOn: false),
            "Add to To-do…"
        )
    }
}
