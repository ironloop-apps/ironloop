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
        tap("home.meds")
        tap("meds.add")
        let name = app.textFields["med.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 3))
        name.tap()
        name.typeText("Course")
        tap("med.hasEnd")
        // A day in the past: the first of the month before.
        let picker = app.datePickers.firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 3), "no date for the last day")
        picker.tap()
        let before = app.buttons["Previous Month"]
        XCTAssertTrue(before.waitForExistence(timeout: 3))
        before.tap()
        let day = app.datePickers.collectionViews.buttons.element(boundBy: 10)
        if day.waitForExistence(timeout: 2) { day.tap() }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        tap("med.save")
        // Opened again: the course is over, so it is paused, and Active is where it is switched on.
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Course'")).firstMatch
        for _ in 0..<5 where !row.exists { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 3), "the new medicine isn't listed")
        row.tap()
        let active = element("med.active")
        XCTAssertNotNil(active, "no Active switch")
        if active?.value as? String == "1" { active?.tap() }
        active?.tap()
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
