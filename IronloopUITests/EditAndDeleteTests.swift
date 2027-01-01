import XCTest

/// Things that went wrong behind the screen: an ended course switched back on, and a meal or an exercise deleted
/// while its page was still showing. Same sample data as the tours.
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
        XCTAssertEqual(element("med.hasEnd")?.value as? String, "1", "a course with a last day")
        // A form only has the rows near the screen: Active is at its end.
        let active = scrolled(to: "med.active", up: true)
        XCTAssertNotNil(active, "no Active switch")
        XCTAssertEqual(active?.value as? String, "0", "a finished course is paused")
        if let active { (active.switches.firstMatch.exists ? active.switches.firstMatch : active).tap() }
        XCTAssertEqual(element("med.active")?.value as? String, "1", "Active is on")
        XCTAssertEqual(scrolled(to: "med.hasEnd", up: false)?.value as? String, "0", "the date that ended it is still there")
    }

    private func scrolled(to id: String, up: Bool) -> XCUIElement? {
        for _ in 0..<6 {
            if let found = element(id, timeout: 1), found.isHittable { return found }
            if up { app.swipeUp() } else { app.swipeDown() }
        }
        return element(id, timeout: 1)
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

    /// Your own exercise deleted from its guide while the sheet with its sets is open behind it: the sheet goes too.
    func testDeletingAnExerciseClosesTheSheetWithItsSets() {
        tap("home.gym")
        tap("gym.plan")
        tap("plan.day.0")
        tap("day.add")
        tap("library.new")
        guard let name = element("custom.name") else { return XCTFail("no form for a new exercise") }
        name.tap()
        name.typeText("Test carry")
        tap("custom.save")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'day.slot.' AND label CONTAINS 'Test carry'")).firstMatch
        for _ in 0..<5 where !row.exists { _ = row.waitForExistence(timeout: 2); if !row.exists { app.swipeUp() } }
        XCTAssertTrue(row.exists, "the new exercise isn't in the day")
        row.tap()
        tap("slot.photo")
        let delete = app.buttons["Delete exercise"]
        for _ in 0..<5 where !(delete.exists && delete.isHittable) { app.swipeUp() }
        delete.tap()
        let sure = app.buttons["Delete"].firstMatch
        XCTAssertTrue(sure.waitForExistence(timeout: 4), "no question before deleting")
        sure.tap()
        XCTAssertTrue(element("slot.sets", timeout: 1) == nil || app.descendants(matching: .any).matching(identifier: "slot.sets").firstMatch.waitForNonExistence(timeout: 5),
                      "the sheet of a deleted exercise stayed open")
        XCTAssertTrue(app.textFields["day.name"].waitForExistence(timeout: 5) || element("day.add") != nil, "not back on the day")
        XCTAssertFalse(row.exists, "the deleted exercise is still in the day")
        XCTAssertEqual(app.state, .runningForeground)
    }
}
