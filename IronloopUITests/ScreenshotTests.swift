import XCTest

/// Tours the app with made-up sample data and attaches a screenshot of each screen.
/// CI exports these so every screen can be reviewed without a device.
final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments += ["-uiTesting"]
        app.launch()
    }

    func testGymTour() {
        snap("01-home")

        tap("home.gym")
        XCTAssertTrue(app.buttons["gym.start"].waitForExistence(timeout: 5), "start button missing")
        snap("02-gym")

        tap("gym.library")
        snap("03-library")
        tap("library.goblet-squat")
        snap("04-form-guide")
        app.swipeUp()
        snap("05-form-guide-scrolled")
        back()
        back()

        tap("gym.progress")
        snap("06-progress")
        back()

        tap("gym.start")
        XCTAssertTrue(app.buttons["workout.finish"].waitForExistence(timeout: 5), "workout did not open")
        snap("07-workout")
        let firstDone = app.buttons.matching(identifier: "done.leg-press.0").firstMatch
        let alt = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'done.'")).firstMatch
        (firstDone.exists ? firstDone : alt).tap()
        XCTAssertTrue(app.otherElements["rest.banner"].waitForExistence(timeout: 3) || app.staticTexts["Rest"].exists, "rest timer missing")
        snap("08-rest-timer")

        let guide = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'guide.'")).firstMatch
        if guide.waitForExistence(timeout: 3) {
            guide.tap()
            snap("09-guide-sheet")
        }
    }

    private func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let el = app.descendants(matching: .any).matching(identifier: id).firstMatch
        XCTAssertTrue(el.waitForExistence(timeout: 5), "missing \(id)", file: file, line: line)
        if el.exists { el.tap() }
    }

    private func back() {
        let b = app.navigationBars.buttons.element(boundBy: 0)
        if b.waitForExistence(timeout: 3) { b.tap() }
    }

    private func snap(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
