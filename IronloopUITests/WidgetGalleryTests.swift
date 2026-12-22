import XCTest

/// Screenshots every widget, drawn by the app from its sample data at real widget sizes.
final class WidgetGalleryTests: XCTestCase {
    func testWidgetGallery() {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTesting", "-widgetGallery"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["gallery.today"].waitForExistence(timeout: 10), "widget gallery missing")
        snap("w1-today")
        for i in 2...8 {
            app.swipeUp(velocity: .slow)
            snap("w\(i)-widgets")
        }
    }

    private func snap(_ name: String) {
        Thread.sleep(forTimeInterval: 1.0)
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
