import XCTest

/// iPad layout: sidebar, wide Home grid and module screens, in both orientations.
/// Runs only on an iPad simulator (CI runs it as a second pass); skipped on iPhone.
final class IPadTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
        app.launchArguments += ["-uiTesting"]
        app.launch()
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    func testIPadTour() {
        XCTAssertNotNil(element("sidebar.gym", timeout: 8), "no sidebar on iPad")
        XCTAssertNotNil(element("home.gym"), "Home tiles missing beside the sidebar")
        snap("ipad-01-home-landscape")

        // A Home tile opens its module in the detail column.
        element("home.gym")?.tap()
        XCTAssertTrue(app.buttons["gym.start"].waitForExistence(timeout: 5), "Gym did not open from its tile")
        snap("ipad-02-gym")

        let tour: [(String, String)] = [
            ("sidebar.meds", "ipad-03-meds"),
            ("sidebar.health", "ipad-04-health"),
            ("sidebar.medCabinet", "ipad-05-cabinet"),
            ("sidebar.body", "ipad-06-body"),
            ("sidebar.habits", "ipad-07-habits"),
            ("sidebar.dues", "ipad-08-dues"),
            ("sidebar.recipes", "ipad-09-recipes"),
            ("sidebar.meals", "ipad-20-meals"),
            ("sidebar.countdowns", "ipad-10-countdowns"),
            ("sidebar.goals", "ipad-11-goals"),
            ("sidebar.capture", "ipad-12-capture"),
            ("sidebar.settings", "ipad-13-settings"),
        ]
        for (id, name) in tour {
            sidebar(id)
            snap(name)
        }

        XCUIDevice.shared.orientation = .portrait
        // Ask sits at the top of the sidebar.
        sidebar("sidebar.ask", scrollUp: true)
        snap("ipad-21-ask")
        sidebar("sidebar.home", scrollUp: true)
        snap("ipad-14-home-portrait")
        sidebar("sidebar.gym")
        snap("ipad-15-gym-portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        if app.buttons["gym.start"].waitForExistence(timeout: 5) {
            app.buttons["gym.start"].tap()
            snap("ipad-16-workout")
        } else {
            XCTFail("gym.start missing")
        }
    }

    /// Taps a sidebar row, scrolling the sidebar to reach it.
    private func sidebar(_ id: String, scrollUp: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let list = app.collectionViews.firstMatch
        var row = element(id)
        var tries = 0
        while (row == nil || !(row?.isHittable ?? false)) && tries < 4 {
            if scrollUp { list.swipeDown() } else { list.swipeUp() }
            tries += 1
            row = element(id, timeout: 1)
        }
        XCTAssertNotNil(row, "missing \(id)", file: file, line: line)
        row?.tap()
    }

    private func element(_ id: String, timeout: TimeInterval = 3) -> XCUIElement? {
        let e = app.descendants(matching: .any).matching(identifier: id).firstMatch
        return e.waitForExistence(timeout: timeout) ? e : nil
    }

    private func snap(_ name: String) {
        Thread.sleep(forTimeInterval: 1.2)
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
