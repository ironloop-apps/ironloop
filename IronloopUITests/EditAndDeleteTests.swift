import XCTest

/// Two things that went wrong behind the screen: an ended course switched back on, and a meal deleted while its
/// page was still showing. Same sample data as the tours.
final class EditAndDeleteTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments += ["-uiTesting"]
        app.launch()
    }

    private func element(_ id: String, timeout: TimeInterval = 5) -> XCUIElement? {
        let e = app.descendants(matching: .any).matching(identifier: id).firstMatch
        return e.waitForExistence(timeout: timeout) ? e : nil
    }

    private func tap(_ id: String) {
        var found = element(id, timeout: 3), looks = 0
        while found == nil, looks < 5 { app.swipeUp(); looks += 1; found = element(id, timeout: 2) }
        XCTAssertNotNil(found, "missing \(id)")
        found?.tap()
    }

    /// Switching "Active" on for a course whose last day has passed takes the end date away, where it can be seen.
    func testSwitchingAnEndedCourseOnClearsItsEnd() {
        app.terminate()
        app.launchArguments += ["-endedCourse"]
        app.launch()
        tap("home.meds")
        // The course is over, so it is paused, and Active is where it is switched on.
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Course'")).firstMatch
        for _ in 0..<5 where !row.exists { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 3), "the finished course isn't listed")
        row.tap()
        let active = element("med.active")
        XCTAssertNotNil(active, "no Active switch")
        XCTAssertEqual(element("med.hasEnd")?.value as? String, "1", "a course with a last day")
        XCTAssertEqual(active?.value as? String, "0", "a finished course is paused")
        if let active { (active.switches.firstMatch.exists ? active.switches.firstMatch : active).tap() }
        let ends = element("med.hasEnd")
        XCTAssertEqual(ends?.value as? String, "0", "the date that ended it is still there")
    }

    /// Deleting a meal leaves its page first.
    func testDeletingAMealLeavesItsPage() {
        tap("home.meals")
        tap("meal.item.Masala dosa and coffee")
        tap("meal.delete")
        XCTAssertTrue(app.staticTexts["Delete this meal?"].waitForExistence(timeout: 4))
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.buttons["meals.add"].waitForExistence(timeout: 5), "the page did not go away")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "meal.item.Masala dosa and coffee").firstMatch.waitForExistence(timeout: 3), "the meal is still listed")
    }
}
