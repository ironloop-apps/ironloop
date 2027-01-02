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

    /// The card of "Say it once" beside the sidebar, wide and upright.
    func testSayItOnce() {
        app.terminate()
        app.launchArguments += ["-sayTour"]
        app.launch()
        sidebar("sidebar.capture")
        let field = app.textFields["capture.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "no capture field")
        field.tap()
        field.typeText("Had poha and chai, took my magnesium and iron, 20 minutes on the treadmill, weight 73.2, buy bananas")
        element("capture.send")?.tap()
        XCTAssertTrue(app.buttons["say.undo.meals"].waitForExistence(timeout: 8), "the meal was not logged")
        app.navigationBars.firstMatch.tap()
        snap("ipad-24-say-card")
        XCTAssertTrue(app.buttons["say.choice.meds.0"].waitForExistence(timeout: 3), "no question about the iron")
        XCUIDevice.shared.orientation = .portrait
        snap("ipad-25-say-card-portrait")
        if app.buttons["say.row.body"].waitForExistence(timeout: 3), app.buttons["say.row.body"].isHittable {
            app.buttons["say.row.body"].tap()
            XCTAssertTrue(app.buttons["body.save"].waitForExistence(timeout: 5), "the reading's own form did not open")
            snap("ipad-26-say-correct-weight")
        } else {
            XCTFail("weight row missing")
        }
    }

    /// Each module keeps the page you had open, and never shows it over another one.
    func testModulesKeepTheirPage() {
        sidebar("sidebar.week")
        element("week.line.gym", timeout: 8)?.tap()
        XCTAssertTrue(app.buttons["gym.start"].waitForExistence(timeout: 5), "the link in Check-in did not open Gym")
        element("gym.plan")?.tap()
        XCTAssertTrue(app.buttons["gym.start"].waitForNonExistence(timeout: 5), "the plan did not open")
        sidebar("sidebar.meals")
        XCTAssertTrue(app.buttons["meals.profile"].waitForExistence(timeout: 5), "another module's page is on top of Meals")
        sidebar("sidebar.week")
        XCTAssertNotNil(element("plan.day.0", timeout: 5), "the page left open in Check-in is gone")
        snap("ipad-35-page-kept")
        // Once more: what was opened again is remembered again.
        sidebar("sidebar.meals")
        XCTAssertTrue(app.buttons["meals.profile"].waitForExistence(timeout: 5), "Meals did not open again")
        sidebar("sidebar.week")
        XCTAssertNotNil(element("plan.day.0", timeout: 5), "the page is gone the second time")
    }

    /// The magazine: turning the iPad keeps the paragraph, also the one it is reopened at.
    func testMagazine() {
        XCTAssertNotNil(element("sidebar.gym", timeout: 8), "no sidebar on iPad")
        sidebar("sidebar.magazine")
        XCTAssertNotNil(element("magazine.current", timeout: 5))
        snap("ipad-m1-shelf-landscape")
        XCUIDevice.shared.orientation = .portrait
        snap("ipad-m2-shelf-portrait")
        element("magazine.read")?.tap()
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.staticTexts["The lighthouse that moved"].firstMatch.waitForExistence(timeout: 10), "the issue doesn't open")
        snap("ipad-m3-cover")
        for _ in 0..<2 { page.swipeUp() }
        Thread.sleep(forTimeInterval: 1.5)
        let upright = topParagraph()
        XCTAssertGreaterThan(upright, 0)
        snap("ipad-m4-reading-portrait")
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 2)
        XCTAssertEqual(topParagraph(), upright, "turning the iPad lost the place")
        snap("ipad-m5-reading-landscape")
        page.swipeDown()
        element("magazine.close", timeout: 3)?.tap()
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 4), "the place isn't kept")
        snap("ipad-m6-shelf-started")
    }

    func testFollow() {
        XCTAssertNotNil(element("sidebar.gym", timeout: 8), "no sidebar on iPad")
        sidebar("sidebar.follow")
        XCTAssertNotNil(element("follow.ferry", timeout: 5))
        snap("ipad-fo1-list-landscape")
        element("follow.ferry")?.tap()
        XCTAssertNotNil(element("follow.read", timeout: 5))
        snap("ipad-fo2-subject-landscape")
        app.buttons.matching(identifier: "follow.line").firstMatch.tap()
        XCUIDevice.shared.orientation = .portrait
        snap("ipad-fo3-subject-portrait")
    }

    private func topParagraph() -> Int {
        let screen = app.windows.firstMatch.frame
        for t in app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Paragraph '")).allElementsBoundByIndex
        where t.frame.maxY > screen.minY + 1 && t.frame.minY < screen.maxY {
            return Int(t.label.dropFirst(10).prefix { $0.isNumber }) ?? 0
        }
        return 0
    }

    func testCheckIn() {
        sidebar("sidebar.week")
        XCTAssertNotNil(element("week.line.gym", timeout: 8), "no numbers for the week")
        XCTAssertNotNil(element("week.sentences", timeout: 5), "no sentences")
        snap("ipad-32-check-in")
        XCUIDevice.shared.orientation = .portrait
        snap("ipad-33-check-in-portrait")
        element("week.earlier")?.tap()
        XCTAssertNotNil(element("week.line.meals", timeout: 5), "the week before is empty")
        snap("ipad-34-check-in-earlier")
    }

    /// The week's proposals over the Gym screen, wide and upright.
    func testGymWeek() {
        app.terminate()
        app.launchArguments += ["-weekTour"]
        app.launch()
        sidebar("sidebar.gym")
        element("gym.week", timeout: 5)?.tap()
        XCTAssertTrue(app.buttons["week.use.0"].waitForExistence(timeout: 5), "no proposals shown")
        snap("ipad-30-gym-week")
        XCUIDevice.shared.orientation = .portrait
        app.buttons["week.useAll"].tap()
        snap("ipad-31-gym-week-used-portrait")
        app.buttons["week.done"].tap()
        XCTAssertTrue(app.buttons["gym.week"].waitForNonExistence(timeout: 5), "decided, and still offered")
    }

    /// The shopping, put away from the Home cabinet.
    func testGroceriesByPhoto() {
        sidebar("sidebar.homeCabinet")
        element("cabinet.groceries", timeout: 5)?.tap()
        XCTAssertTrue(app.buttons["scan.read"].waitForExistence(timeout: 5), "scanner did not open")
        app.buttons["scan.read"].tap()
        XCTAssertTrue(app.buttons["groceries.putAway"].waitForExistence(timeout: 8), "nothing to confirm")
        snap("ipad-27-groceries-confirm")
        app.buttons["groceries.putAway"].tap()
        XCTAssertTrue(app.buttons["groceries.undo"].waitForExistence(timeout: 5), "not put away")
        XCUIDevice.shared.orientation = .portrait
        snap("ipad-28-groceries-done-portrait")
        app.buttons["groceries.done"].tap()
        XCTAssertTrue(app.buttons["groceries.undoLast"].waitForExistence(timeout: 5), "undo gone with the sheet")
        snap("ipad-29-cabinet-after")
    }

    /// What there is to cook with, an idea with its time, and the recipe page, in the wide window.
    func testKitchenAndTimes() {
        sidebar("sidebar.meals")
        element("meals.profile", timeout: 5)?.tap()
        XCTAssertTrue(app.buttons["profile.kitchen.Instant Pot"].waitForExistence(timeout: 5), "no kitchen")
        app.buttons["profile.kitchen.Induction hob"].tap()
        snap("ipad-30-kitchen")
        XCUIDevice.shared.orientation = .portrait
        snap("ipad-31-kitchen-portrait")
        app.buttons["Save"].firstMatch.tap()
        sidebar("sidebar.recipes")
        let dal = element("recipes.item.Dal tadka", timeout: 5)
        XCTAssertNotNil(dal, "no recipe")
        dal?.tap()
        XCTAssertNotNil(element("recipe.time", timeout: 5), "how long the recipe takes isn't said")
        snap("ipad-32-recipe-time-portrait")
        XCUIDevice.shared.orientation = .landscapeLeft
        snap("ipad-33-recipe-time")
    }

    /// Things shared to the inbox at home, above the recipes and the bills, both ways up.
    func testInbox() {
        app.terminate()
        app.launchArguments += ["-uiInbox"]
        app.launch()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'inbox.row.'")).firstMatch
        sidebar("sidebar.recipes")
        XCTAssertTrue(row.waitForExistence(timeout: 5), "no waiting recipe")
        snap("ipad-60-recipes-inbox")
        XCUIDevice.shared.orientation = .portrait
        snap("ipad-61-recipes-inbox-portrait")
        XCUIDevice.shared.orientation = .landscapeLeft
        sidebar("sidebar.dues")
        XCTAssertTrue(row.waitForExistence(timeout: 5), "no waiting bill")
        snap("ipad-62-dues-inbox")
        row.tap()
        XCTAssertTrue(app.staticTexts["Filled in from your photo. Check it before saving."].waitForExistence(timeout: 8), "the bill was not filled in")
        snap("ipad-63-due-from-inbox")
        XCUIDevice.shared.orientation = .portrait
        snap("ipad-64-due-from-inbox-portrait")
        app.buttons["Cancel"].firstMatch.tap()
        // It was filled in, so leaving asks first.
        let discard = app.buttons["Discard Changes"].firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 3), "left a filled form without asking")
        discard.tap()
        XCTAssertTrue(discard.waitForNonExistence(timeout: 3))
        removeWaiting(row, picture: "ipad-65-inbox-remove")
    }

    /// A bill marked paid, a scan from the vault and a lab page, in the wide window.
    func testPaidBarAndPages() {
        sidebar("sidebar.dues")
        element("due.paid.Card B", timeout: 5)?.tap()
        XCTAssertTrue(app.buttons["dues.undo"].waitForExistence(timeout: 3), "no Undo after marking paid")
        snap("ipad-36-dues-paid-undo")
        app.buttons["dues.undo"].tap()

        sidebar("sidebar.vault")
        element("vault.unlock", timeout: 5)?.tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5) || app.buttons["Search"].exists, "no search in the open vault")
        snap("ipad-37-vault")
        app.staticTexts["Passport"].firstMatch.tap()
        let scan = app.buttons["vault.scan.0"]
        XCTAssertTrue(scan.waitForExistence(timeout: 5), "no scan on the entry")
        scan.tap()
        XCTAssertTrue(app.images["page.image.0"].firstMatch.waitForExistence(timeout: 5), "the scan did not open")
        snap("ipad-38-vault-scan")
        XCUIDevice.shared.orientation = .portrait
        snap("ipad-39-vault-scan-portrait")
        app.buttons["page.done"].tap()
    }

    /// A finished workout with a treadmill walk in it, opened from history.
    func testTreadmillInHistory() {
        XCTAssertNotNil(element("home.gym", timeout: 8), "Home tiles missing")
        element("home.gym")?.tap()
        element("gym.progress", timeout: 5)?.tap()
        element("progress.history", timeout: 5)?.tap()
        let past = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.'")).firstMatch
        XCTAssertTrue(past.waitForExistence(timeout: 5), "workout history is empty")
        snap("ipad-22-history-distance")
        past.tap()
        XCTAssertTrue(app.buttons["workout.doneEditing"].waitForExistence(timeout: 5), "past workout did not open")
        let distance = app.buttons["distance.db.Walking_Treadmill.0"]
        for _ in 0..<6 where !(distance.exists && distance.isHittable) { app.swipeUp() }
        XCTAssertTrue(distance.exists, "treadmill distance missing")
        snap("ipad-23-treadmill-set")
    }

    /// Item 11: switching iPad sidebar modules keeps each module's navigation stack and state.
    func testSidebarPreservesStackAndState() {
        sidebar("sidebar.ask")
        let field = element("ask.field")
        field?.tap()
        field?.typeText("What is due next?")
        element("ask.go")?.tap()
        XCTAssertNotNil(element("ask.answer", timeout: 5), "Ask reply missing")

        sidebar("sidebar.gym")
        element("gym.plan", timeout: 5)?.tap()
        XCTAssertNotNil(element("plan.day.0", timeout: 3), "Plan did not push")

        sidebar("sidebar.meds")
        XCTAssertNotNil(element("meds.summary", timeout: 3), "Meds did not open")

        sidebar("sidebar.gym")
        XCTAssertNotNil(element("plan.day.0", timeout: 3), "Gym navigation stack was lost")

        sidebar("sidebar.ask", scrollUp: true)
        XCTAssertNotNil(element("ask.answer", timeout: 3), "Ask reply state was lost")
        snap("ipad-35-preserved-ask")
    }

    /// Taps a sidebar row, scrolling the sidebar to reach it.
    private func sidebar(_ id: String, scrollUp: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let list = app.collectionViews.firstMatch
        // A slow start: scrolling before the rows are there would only move past the first ones.
        _ = list.waitForExistence(timeout: 20)
        var row = element(id)
        var tries = 0
        while (row == nil || !(row?.isHittable ?? false)) && tries < 8 {
            // The one way first, then back the other: a list scrolled past it has it above.
            if scrollUp == (tries < 4) { list.swipeDown() } else { list.swipeUp() }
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

    /// The cross on a waiting row asks before anything shared is thrown away.
    private func removeWaiting(_ row: XCUIElement, picture: String) {
        let cross = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'inbox.remove.'")).firstMatch
        XCTAssertTrue(cross.waitForExistence(timeout: 5), "no way to remove a waiting row")
        cross.tap()
        let sure = app.buttons["Remove"].firstMatch
        XCTAssertTrue(sure.waitForExistence(timeout: 3), "removed without asking")
        XCTAssertTrue(row.exists, "gone before it was confirmed")
        snap(picture)
        sure.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 3), "the row stayed after Remove")
    }

    private func snap(_ name: String) {
        Thread.sleep(forTimeInterval: 1.2)
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
