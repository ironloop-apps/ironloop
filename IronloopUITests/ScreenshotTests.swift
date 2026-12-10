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

    func testMedsTour() {
        tap("home.meds")
        XCTAssertTrue(app.otherElements["meds.summary"].waitForExistence(timeout: 5) || app.staticTexts["TODAY"].exists, "meds summary missing")
        snap("20-meds")
        app.swipeUp()
        snap("21-meds-scrolled")
        app.swipeDown()
        tap("meds.add")
        snap("22-med-new")
        let name = app.textFields["med.name"]
        if name.waitForExistence(timeout: 3) {
            name.tap()
            name.typeText("Iron")
            tap("med.save")
        }
        snap("23-meds-after-add")
    }

    func testCabinetsTour() {
        app.swipeUp()
        snap("30-home-scrolled")
        tap("home.medCabinet")
        snap("31-medicine-cabinet")
        back()
        app.swipeUp()
        tap("home.homeCabinet")
        snap("32-home-cabinet")
        tap("cabinet.add")
        snap("33-cabinet-new")
    }

    func testDuesTour() {
        app.swipeUp()
        tap("home.dues")
        snap("40-dues")
        app.swipeUp()
        snap("41-dues-scrolled")
        app.swipeDown()
        tap("dues.add")
        let bill = app.buttons["Bill"]
        if bill.waitForExistence(timeout: 3) {
            bill.tap()
            snap("42-due-new-bill")
        }
    }

    func testHabitsTour() {
        tap("home.habits")
        snap("50-habits")
        tap("habits.add")
        snap("51-habit-new")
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
