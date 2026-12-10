import XCTest

/// Walks every tab and attaches a screenshot of each. CI exports these
/// attachments so the app can be checked without a person looking at a phone.
final class ScreenshotTests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    func testTourAllTabs() {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTesting"]
        app.launch()
        for tab in ["Today", "Gym", "Meds", "Dues", "Vault"] {
            let button = app.tabBars.buttons[tab]
            XCTAssertTrue(button.waitForExistence(timeout: 10), "missing tab \(tab)")
            button.tap()
            snap("tab-\(tab.lowercased())")
        }
    }

    private func snap(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
