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
        // Today's exercises on the Gym screen open their form guide.
        tap("gym.exercise.0")
        XCTAssertNotNil(element("detail.photos", timeout: 3), "Gym screen exercise did not open the guide")
        snap("02b-gym-exercise-guide")
        back()
        XCTAssertTrue(app.buttons["gym.start"].waitForExistence(timeout: 3), "guide did not go back to Gym")
        // Tips from the sample log: the last squat session hit every rep.
        app.swipeUp()
        XCTAssertNotNil(element("gym.tip.0", timeout: 3), "For you tips missing")
        snap("02c-gym-for-you")
        app.swipeDown()

        tap("gym.plan")
        snap("03a-plan")
        tap("plan.day.0")
        snap("03b-plan-day")
        tap("day.slot.0")
        _ = app.buttons["Done"].waitForExistence(timeout: 3)
        XCTAssertTrue(app.buttons["slot.photo"].exists, "exercise photo missing in plan sheet")
        snap("03c-plan-slot")
        tap("slot.photo")
        snap("03d-plan-slot-guide")
        back()
        press("Done")
        // Adding an exercise: its photo opens the form guide without picking it.
        tap("day.add")
        tap("pickguide.goblet-squat")
        XCTAssertNotNil(element("detail.photos", timeout: 3), "picker photo did not open the guide")
        snap("03e-pick-guide")
        back()
        XCTAssertTrue(app.buttons["pick.goblet-squat"].waitForExistence(timeout: 3), "guide did not go back to the picker")
        press("Cancel")
        back()
        back()

        tap("gym.library")
        snap("03-library")
        tap("library.goblet-squat")
        snap("04-form-guide")
        app.swipeUp()
        snap("05-form-guide-scrolled")
        app.swipeUp()
        snap("05b-form-guide-bottom")
        back()
        // Equipment filter and gym-floor names.
        tap("library.gear.machine")
        XCTAssertTrue(app.staticTexts["Chest Press Machine"].waitForExistence(timeout: 3) || app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Machine'")).count > 3, "machine filter shows no machines")
        snap("05c-library-machines")
        tap("library.gear.machine")
        let field = app.searchFields.firstMatch
        if field.waitForExistence(timeout: 3) {
            field.tap()
            field.typeText("pec deck")
            XCTAssertTrue(app.staticTexts["Pec Deck (Machine Fly)"].waitForExistence(timeout: 3), "pec deck not found")
            snap("05e-library-search")
            // A guide promoted from the database: full form guide with bundled photos.
            tap("library.db.Butterfly")
            XCTAssertNotNil(element("detail.photos", timeout: 3), "pec deck has no bundled photos")
            snap("05f-guide-pec-deck")
            back()
            // Back to the results with the search kept but the keyboard down.
            XCTAssertTrue(app.staticTexts["Pec Deck (Machine Fly)"].waitForExistence(timeout: 3), "search results gone after going back")
            Thread.sleep(forTimeInterval: 1)
            XCTAssertEqual(app.keyboards.count, 0, "keyboard came back after returning from a result")
            snap("05g-library-search-back")
            press("close", "cancel")  // newer iOS closes search with an X labelled "close"
        }
        tap("library.new")
        _ = app.buttons["custom.save"].waitForExistence(timeout: 3)
        snap("05d-new-exercise")
        press("Cancel")
        back()

        tap("gym.progress")
        snap("06-progress")
        breakdown("progress.area.arms", "06a-progress-arms-breakdown")
        // Past workouts: list, open one, edit it.
        tap("progress.history")
        let firstPast = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.'")).firstMatch
        XCTAssertTrue(firstPast.waitForExistence(timeout: 3), "workout history is empty")
        snap("06c-history")
        firstPast.tap()
        XCTAssertTrue(app.buttons["workout.doneEditing"].waitForExistence(timeout: 5), "past workout did not open for editing")
        XCTAssertFalse(app.buttons["workout.finish"].exists, "history opened as a live workout")
        snap("06d-history-edit")
        tap("workout.date")
        snap("06e-history-date")
        press("Cancel")
        tap("workout.doneEditing")
        XCTAssertTrue(firstPast.waitForExistence(timeout: 5), "did not return to history")
        back()
        back()

        tap("gym.coach")
        snap("06b-coach")
        back()
        // The pop animation can swallow the first tap; make sure we're back on Gym.
        if !app.buttons["gym.start"].waitForExistence(timeout: 3) { back() }
        // The Gym screen keeps its scroll position; Start is at the top.
        app.swipeDown()

        // Short on time: the day is cut to fit, keeping what waited longest.
        tap("gym.time")
        press("30 min")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'cut from'")).firstMatch.waitForExistence(timeout: 3), "day not cut to time")
        snap("06c-gym-short-on-time")

        tap("gym.start")
        XCTAssertTrue(app.buttons["workout.finish"].waitForExistence(timeout: 5), "workout did not open")
        snap("07-workout")
        let firstDone = app.buttons.matching(identifier: "done.leg-press.0").firstMatch
        let alt = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'done.'")).firstMatch
        (firstDone.exists ? firstDone : alt).tap()
        XCTAssertTrue(app.otherElements["rest.banner"].waitForExistence(timeout: 3) || app.staticTexts["Rest"].exists, "rest timer missing")
        snap("08-rest-timer")
        // Busy bench: add time to the rest, and see what's up next.
        let more = app.buttons.matching(NSPredicate(format: "identifier == 'rest.more' OR label == '15 seconds more'")).firstMatch
        if more.waitForExistence(timeout: 2) {
            more.tap()
            more.tap()
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Up next'")).firstMatch.exists, "up next missing")
            snap("08a-rest-longer")
        } else {
            XCTFail("rest +15 missing")
        }

        // Tap a weight to type it: any value, no step gaps.
        let weight = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'edit.w.'")).element(boundBy: 1)
        if weight.waitForExistence(timeout: 3) {
            weight.tap()
            let entry = app.textFields["entry.field"]
            XCTAssertTrue(entry.waitForExistence(timeout: 3), "weight entry missing")
            entry.typeText("22.5")
            snap("08b-weight-entry")
            tap("entry.done")
            XCTAssertTrue(app.staticTexts["22.5"].waitForExistence(timeout: 3), "typed weight not shown")
            snap("08c-weight-typed")
        }

        let guide = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'guide.'")).firstMatch
        if guide.waitForExistence(timeout: 3) {
            guide.tap()
            snap("09-guide-sheet")
            press("Done")
        }

        let menu = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'menu.'")).firstMatch
        if menu.waitForExistence(timeout: 3) {
            menu.tap()
            snap("10-exercise-menu")
            press("Add a set")
            // Machine taken: alternatives for the same job, ones done before first.
            menu.tap()
            press("Swap exercise")
            XCTAssertTrue(app.navigationBars.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Instead of'")).firstMatch.waitForExistence(timeout: 3), "swap sheet missing")
            snap("10b-swap-sheet")
            press("Cancel")
        }
        let later = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'later.'")).firstMatch
        if later.waitForExistence(timeout: 3) {
            let id = later.identifier.replacingOccurrences(of: "later.", with: "")
            later.tap()
            // Pushed to the end: another exercise is now up first.
            XCTAssertFalse(app.buttons["later.\(id)"].waitForExistence(timeout: 2), "exercise was not moved to later")
            snap("10c-done-later")
        }
        app.swipeUp()
        app.swipeUp()
        snap("11-workout-bottom")

        // Start over clears every ticked set and keeps the workout open.
        tap("workout.more")
        tap("workout.reset")
        snap("11b-workout-reset-confirm")
        press("workout.resetConfirm", "Start over")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '0 of '")).firstMatch.waitForExistence(timeout: 3), "workout did not reset")
        XCTAssertTrue(app.buttons["workout.finish"].exists, "workout closed after reset")
        snap("11c-workout-reset")
        app.swipeDown()
        app.swipeDown()
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'done.'")).firstMatch.tap()

        // Closing a workout keeps it in progress; the Gym screen lists its exercises.
        tap("workout.close")
        XCTAssertTrue(app.buttons["gym.resume"].waitForExistence(timeout: 5), "resume missing")
        XCTAssertTrue(app.buttons["gym.resumeRow.0"].exists, "in-progress exercise list missing")
        snap("12-gym-in-progress")
        // Its photos open the form guide; the rest of a row resumes.
        tap("gym.progressGuide.0")
        XCTAssertNotNil(element("detail.photos", timeout: 3), "in-progress photo did not open the guide")
        snap("12b-gym-progress-guide")
        back()
    }

    /// Once a week the plan is held against what was done: changes with reasons, each used or not.
    func testGymWeek() {
        app.terminate()
        app.launchArguments += ["-weekTour"]
        app.launch()
        tap("home.gym")
        XCTAssertNotNil(element("gym.week", timeout: 5), "nothing proposed for the week")
        snap("19-gym-week-card")
        tap("gym.week")
        XCTAssertTrue(app.buttons["week.use.0"].waitForExistence(timeout: 5), "no proposals shown")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'You missed the last set twice'")).firstMatch.exists, "no reason given")
        XCTAssertNotNil(element("week.words", timeout: 5), "the coach said nothing")
        snap("19b-gym-week-proposals")
        // One by one, and back again.
        tap("week.use.0")
        XCTAssertTrue(app.buttons["week.use.0"].label.hasPrefix("Used"), "change was not used")
        tap("week.use.0")
        XCTAssertTrue(app.buttons["week.use.0"].label.hasPrefix("Use:"), "change was not taken back")
        tap("week.useAll")
        XCTAssertTrue(app.buttons["week.useAll"].waitForNonExistence(timeout: 3), "something is still open")
        snap("19c-gym-week-used")
        tap("week.done")
        XCTAssertTrue(app.buttons["gym.week"].waitForNonExistence(timeout: 5), "decided, and still offered")
        tap("gym.plan")
        tap("plan.week")
        XCTAssertTrue(app.buttons["week.use.0"].waitForExistence(timeout: 5), "this week's changes can't be looked at again")
        snap("19d-gym-week-again")
        tap("week.done")
        tap("plan.day.1")
        XCTAssertTrue(app.staticTexts["Hack Squat"].waitForExistence(timeout: 3) || app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Hack Squat'")).firstMatch.exists,
                      "the plan did not take the swap")
        snap("19e-gym-week-plan")
    }

    /// A treadmill set takes the distance and incline from its display; both show in history.
    func testTreadmillDistance() {
        tap("home.gym")
        XCTAssertTrue(app.buttons["gym.start"].waitForExistence(timeout: 5), "gym did not open")
        tap("gym.start")
        XCTAssertTrue(app.buttons["workout.finish"].waitForExistence(timeout: 5), "workout did not open")
        tap("workout.addExercise")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), "no exercise search")
        search.tap()
        search.typeText("Treadmill")
        press("pick.db.Walking_Treadmill")
        XCTAssertTrue(app.buttons["workout.finish"].waitForExistence(timeout: 5), "picker did not close")
        tap("distance.db.Walking_Treadmill.0")
        let entry = app.textFields["entry.field"]
        XCTAssertTrue(entry.waitForExistence(timeout: 3), "distance entry missing")
        XCTAssertTrue(app.buttons["entry.last"].exists, "last time's distance is not offered")
        snap("07t-treadmill-distance-entry")
        entry.typeText("2.4")
        tap("entry.done")
        XCTAssertTrue(app.buttons["2.4 km"].waitForExistence(timeout: 3), "distance not shown")
        tap("incline.db.Walking_Treadmill.0")
        tap("entry.last")
        tap("entry.done")
        XCTAssertTrue(app.buttons["4% incline"].waitForExistence(timeout: 3), "incline not shown")
        tap("done.db.Walking_Treadmill.0")
        snap("07u-treadmill-logged")
        tap("workout.finish")
        press("Finish and save")
        XCTAssertTrue(app.buttons["gym.start"].waitForExistence(timeout: 5), "workout did not finish")
        tap("gym.progress")
        tap("progress.history")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '2.4 km'")).firstMatch.waitForExistence(timeout: 5)
            || app.buttons.matching(NSPredicate(format: "label CONTAINS '2.4 km'")).firstMatch.exists, "history has no distance")
        snap("07v-treadmill-history")
    }

    func testGymPickDayAndLogPast() {
        tap("home.gym")
        XCTAssertTrue(app.buttons["gym.start"].waitForExistence(timeout: 5), "gym did not open")
        // Pick the other plan day for today.
        tap("gym.day.1")
        snap("13-gym-picked-day")
        XCTAssertTrue(app.staticTexts["TODAY"].exists, "picked day not shown")

        // Log a workout done yesterday.
        tap("gym.startMenu")
        press("Log a past workout")
        XCTAssertTrue(app.buttons["past.next"].waitForExistence(timeout: 3), "past sheet missing")
        snap("14-gym-log-past")
        tap("past.next")
        XCTAssertTrue(app.buttons["workout.save"].waitForExistence(timeout: 8), "past workout did not open")
        XCTAssertFalse(app.buttons["workout.finish"].exists, "past log shows the live Finish button")
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'done.'")).firstMatch.tap()
        XCTAssertFalse(app.otherElements["rest.banner"].waitForExistence(timeout: 2), "rest timer ran for a past workout")
        snap("15-gym-past-sets")
        tap("workout.save")
        // Saved straight into history: nothing is left in progress.
        XCTAssertTrue(app.buttons["gym.start"].waitForExistence(timeout: 5), "past workout left in progress")
        XCTAssertFalse(app.buttons["gym.resume"].exists)
        snap("16-gym-after-past")
    }

    func testGymBuildByMuscle() {
        tap("home.gym")
        XCTAssertTrue(app.buttons["gym.start"].waitForExistence(timeout: 5), "gym did not open")
        tap("gym.focus")
        XCTAssertTrue(app.buttons["focus.area.chest"].waitForExistence(timeout: 3), "builder did not open")
        // Opens with muscles suggested from the log already ticked.
        XCTAssertTrue(app.buttons["focus.swap.0"].waitForExistence(timeout: 3), "no suggested workout")
        snap("17-focus-suggested")
        for area in ["chest", "back", "shoulders", "arms", "legs", "core"] where app.buttons["focus.area.\(area)"].isSelected {
            tap("focus.area.\(area)")
        }
        tap("focus.area.chest")
        tap("focus.area.arms")
        XCTAssertTrue(app.buttons["focus.swap.0"].waitForExistence(timeout: 3), "no exercises built")
        snap("17-focus-chest-arms")
        // The photo opens the form guide while planning, like in a workout.
        tap("focus.guide.0")
        XCTAssertNotNil(element("detail.photos", timeout: 3), "builder photo did not open the guide")
        snap("17a-focus-guide")
        back()
        tap("focus.swap.0")
        snap("17b-focus-swapped")
        tap("focus.start")
        XCTAssertTrue(app.buttons["workout.finish"].waitForExistence(timeout: 8), "built workout did not start")
        let title = NSPredicate(format: "label == 'Chest + Arms'")
        let titled = app.staticTexts.matching(title).firstMatch.exists || app.navigationBars.matching(title).firstMatch.exists
        XCTAssertTrue(titled, "workout not titled by its muscles")
        snap("17c-focus-workout")
    }

    func testPlanTemplates() {
        tap("home.gym")
        tap("gym.plan")
        tap("plan.templates")
        XCTAssertTrue(app.buttons["template.pushPullLegs"].waitForExistence(timeout: 3), "split picker missing")
        snap("18-plan-templates")
        tap("template.pushPullLegs")
        press("Add after current days")
        XCTAssertTrue(app.staticTexts["Push"].waitForExistence(timeout: 3), "push day not added")
        snap("18b-plan-with-ppl")
        tap("plan.build")
        XCTAssertTrue(app.buttons["focus.area.back"].waitForExistence(timeout: 3), "day builder missing")
        tap("focus.area.back")
        tap("focus.area.shoulders")
        snap("18c-plan-build-day")
        tap("focus.save")
        XCTAssertTrue(app.staticTexts["Back + Shoulders"].waitForExistence(timeout: 3), "built day not added")
        snap("18d-plan-after-build")
        // Six plan days: the chips on Gym must wrap inside the card, not run off the screen.
        back()
        XCTAssertTrue(app.buttons["gym.day.5"].waitForExistence(timeout: 3), "sixth day chip missing")
        snap("18e-gym-many-days")
    }

    func testMedsTour() {
        tap("home.meds")
        XCTAssertTrue(app.otherElements["meds.summary"].waitForExistence(timeout: 5) || app.staticTexts["TODAY"].exists, "meds summary missing")
        snap("20-meds")
        app.swipeUp()
        snap("21-meds-scrolled")
        app.swipeDown()
        // The time of one that is taken can be set right.
        let time = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'dose.time.'")).firstMatch
        if time.waitForExistence(timeout: 2), time.isHittable {
            time.tap()
            XCTAssertTrue(app.buttons["dose.time.save"].waitForExistence(timeout: 3), "no way to set the time")
            snap("21b-meds-time")
            tap("dose.time.save")
        }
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
        tap("cabinet.add")
        snap("31b-medicine-new")
        tap("scan.open")
        XCTAssertTrue(app.buttons["scan.read"].waitForExistence(timeout: 5), "scanner did not open")
        snap("31c-scan-sheet")
        press("Cancel")
        press("Cancel")
        back()
        tap("home.homeCabinet")
        snap("32-home-cabinet")
        tap("cabinet.add")
        snap("33-cabinet-new")
    }

    func testDuesTour() {
        tap("home.dues")
        snap("40-dues")
        breakdown("dues.breakdown", "40a-dues-breakdown")
        // An overdue bill moves on at once: the bar says so, takes the amount and puts it back.
        tap("due.paid.Card B")
        XCTAssertTrue(app.buttons["dues.undo"].waitForExistence(timeout: 3), "no Undo after marking paid")
        // On its due day it stays, as "Paid 1 Jan"; once overdue the next one comes, with "Last paid 1 Jan".
        let lastPaid = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Last paid ' OR label BEGINSWITH 'Paid '")).firstMatch
        XCTAssertTrue(lastPaid.waitForExistence(timeout: 3), "the row doesn't say when it was last paid")
        snap("40b-dues-paid-undo")
        app.buttons["dues.paidAmount"].tap()
        let amount = app.alerts.textFields.firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 3), "no question about the amount")
        // It has the keyboard already, with the usual amount selected: typing replaces it.
        app.typeText("7150")
        XCTAssertEqual((amount.value as? String)?.filter(\.isNumber), "7150", "typing was added to the old amount")
        snap("40c-dues-paid-amount")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["dues.undo"].waitForExistence(timeout: 3), "the bar left with the question")
        app.buttons["dues.undo"].tap()
        XCTAssertTrue(app.buttons["dues.undo"].waitForNonExistence(timeout: 3), "still offering Undo")
        XCTAssertFalse(lastPaid.exists, "undone, and still says it was paid")
        // What costs the same each time isn't asked about.
        tap("due.paid.Bike insurance")
        XCTAssertTrue(app.buttons["dues.undo"].waitForExistence(timeout: 3), "no Undo for a renewal")
        XCTAssertFalse(app.buttons["dues.paidAmount"].exists, "asks what a renewal cost")
        app.buttons["dues.undo"].tap()

        // Mark one bill paid, then another right after (separate tap clocks); unreadable amount keeps its text and says so.
        tap("due.paid.Card A")
        XCTAssertTrue(app.buttons["dues.undo"].waitForExistence(timeout: 3), "Card A was not marked paid")
        app.buttons["dues.paidAmount"].tap()
        let badAmount = app.alerts.textFields.firstMatch
        XCTAssertTrue(badAmount.waitForExistence(timeout: 3), "no amount alert for Card A")
        badAmount.tap()
        badAmount.typeText("abc")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 3), "unreadable amount closed the alert without saying so")
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS 'That isn’t an amount' OR label CONTAINS \"That isn't an amount\"")).firstMatch.exists)
        XCTAssertTrue((badAmount.value as? String ?? "").contains("abc"), "unreadable amount dropped the typed text")
        app.alerts.buttons["Cancel"].tap()

        // Marking a second bill paid immediately still counts, and unpaying the first leaves the second's Undo bar.
        tap("due.paid.Card B")
        XCTAssertTrue(app.buttons["dues.undo"].waitForExistence(timeout: 3), "Card B's tap was blocked by Card A's clock")
        Thread.sleep(forTimeInterval: 1.1)
        let since = Date()
        tap("due.paid.Card A")
        press("Not paid")
        // It goes by itself after ten seconds, which a slow machine takes for these two taps.
        if Date().timeIntervalSince(since) < 6 {
            XCTAssertTrue(app.buttons["dues.undo"].exists, "Not paid on Card A closed Card B's Undo bar")
            app.buttons["dues.undo"].tap()
            XCTAssertTrue(app.buttons["dues.undo"].waitForNonExistence(timeout: 3))
        }
        app.swipeUp()
        snap("41-dues-scrolled")
        app.swipeDown()
        tap("dues.add")
        let bill = app.buttons["Bill"]
        if bill.waitForExistence(timeout: 3) {
            bill.tap()
            snap("42-due-new-bill")
            // Bills can repeat every few months, yearly or not at all, not just monthly.
            if let repeats = element("due.repeat", timeout: 3) {
                repeats.tap()
                snap("43-due-repeat-menu")
                let every2 = app.buttons["Every 2 months"]
                if every2.waitForExistence(timeout: 3) {
                    every2.tap()
                    snap("44-due-bill-every-2-months")
                }
            }
        }
    }

    /// Renewals sent in a link are shown first; ones already there are left out.
    func testDuesImport() {
        app.open(URL(string: "ironloop://dues/add?items=W3sibmFtZSI6ICJNdXNpYyIsICJkYXRlIjogIjIwMjctMDEtMDYiLCAicmVwZWF0cyI6ICJtb250aGx5IiwgImFtb3VudCI6IDk5LCAiYXV0b1BheXMiOiB0cnVlfSwgeyJuYW1lIjogIkJpa2UgaW5zdXJhbmNlIiwgImRhdGUiOiAiMjAyNy0wNS0wOCIsICJyZXBlYXRzIjogInllYXJseSIsICJhbW91bnQiOiAyMzAwfV0")!)
        XCTAssertTrue(element("dues.import.add", timeout: 10) != nil)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Already in Dues'")).firstMatch.exists
            || app.otherElements.containing(NSPredicate(format: "label CONTAINS 'Already in Dues'")).firstMatch.exists)
        snap("45-dues-import")
        tap("dues.import.add")
        XCTAssertTrue(app.staticTexts["Music"].waitForExistence(timeout: 5))
        XCTAssertTrue(element("due.auto.Music", timeout: 3) != nil)
        snap("46-dues-imported")
    }

    func testHabitsTour() {
        tap("home.habits")
        snap("50-habits")
        // Stretch was missed 3 days ago: fix it from the week strip.
        tap("habitday.Stretch 10 min.-3")
        snap("50b-habit-fixed-day")
        breakdown("habit.streak.Drink 3 L water", "50c-habit-streak-breakdown")
        tap("habits.add")
        snap("51-habit-new")
    }

    func testCountdownsTour() {
        tap("home.countdowns")
        snap("60-countdowns")
    }

    func testEmergencyTour() {
        tap("home.emergency")
        snap("70-emergency")
    }

    func testGoalsTour() {
        tap("home.goals")
        XCTAssertNotNil(element("goals.done", timeout: 5), "finished goal should be in Done")
        snap("80-goals")
        // Lift goals follow the gym unit (lb by default).
        let liftGoal = NSPredicate(format: "label CONTAINS 'Goblet Squat 44 lb'")
        XCTAssertTrue(app.staticTexts.matching(liftGoal).firstMatch.exists || app.buttons.matching(liftGoal).firstMatch.exists, "lift goal not in lb")
        breakdown("goal.breakdown.Goblet Squat 20 kg", "80a-goal-lift-breakdown")
        breakdown("goal.breakdown.12 workouts", "80b-goal-workouts-breakdown")
        let add = app.buttons["goal.add.Save for a new phone"]
        if add.waitForExistence(timeout: 3) {
            add.tap()
            _ = app.alerts.firstMatch.waitForExistence(timeout: 3)
            snap("81-goal-add")
        }
    }

    /// Follow: what is new, where a line is from, read and quiet again, a new subject, and leaving one.
    func testFollowTour() {
        tap("home.follow")
        XCTAssertNotNil(element("follow.ferry", timeout: 5), "no followed subject")
        snap("fo1-list")
        tap("follow.ferry")
        XCTAssertNotNil(element("follow.read", timeout: 5), "what is new isn't shown as new")
        snap("fo2-subject")
        app.buttons.matching(identifier: "follow.line").firstMatch.tap()
        XCTAssertNotNil(element("follow.source", timeout: 3), "no source under the line")
        snap("fo3-source")
        tap("follow.read")
        XCTAssertTrue(app.buttons["follow.read"].waitForNonExistence(timeout: 3))
        for _ in 0..<4 { app.swipeUp() }
        snap("fo4-read-end")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tap("follow.add")
        XCTAssertNotNil(element("follow.name", timeout: 3))
        XCTAssertFalse(app.buttons["follow.save"].isEnabled)
        app.typeText("The bridge over the river")
        snap("fo5-add")
        tap("follow.save")
        XCTAssertNotNil(element("follow.new", timeout: 4), "the new subject isn't in the list")
        snap("fo6-list-after")
        tap("follow.new")
        tap("follow.more")
        app.buttons["Stop following"].firstMatch.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 3), "gone without asking")
        snap("fo7-stop")
        app.alerts.buttons["Stop following"].tap()
        XCTAssertNotNil(element("follow.clock", timeout: 4))
        XCTAssertNil(element("follow.new", timeout: 1), "it is still followed")
    }

    func testMagazineTour() {
        tap("home.magazine")
        XCTAssertNotNil(element("magazine.current", timeout: 5), "no issue on the shelf")
        snap("m1-shelf")
        tap("magazine.read")
        let text = app.webViews.firstMatch
        XCTAssertTrue(text.staticTexts["The lighthouse that moved"].firstMatch.waitForExistence(timeout: 10), "the issue doesn't open")
        snap("m2-cover")
        for _ in 0..<3 { text.swipeUp() }
        XCTAssertNil(element("magazine.close", timeout: 1), "the close button stays over the text")
        snap("m3-reading")
        let before = topParagraph(text)
        text.swipeDown()
        tap("magazine.close")
        XCTAssertTrue(app.buttons["Continue"].waitForExistence(timeout: 4), "the place isn't kept")
        snap("m4-shelf-started")
        tap("magazine.read")
        XCTAssertTrue(app.webViews.staticTexts.firstMatch.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertGreaterThan(topParagraph(app.webViews.firstMatch), 0, "it opens at the cover again")
        XCTAssertLessThanOrEqual(topParagraph(app.webViews.firstMatch), before)
        snap("m5-continued")
        for _ in 0..<14 where !app.webViews.links.firstMatch.isHittable { app.webViews.firstMatch.swipeUp(velocity: .fast) }
        for _ in 0..<2 { app.webViews.firstMatch.swipeUp(velocity: .fast) }
        snap("m6-end")
        tap("magazine.close")
        XCTAssertTrue(app.buttons["Read again"].waitForExistence(timeout: 4), "read to its end, but not counted as read")
    }

    /// The number of the first paragraph that is on screen.
    private func topParagraph(_ web: XCUIElement) -> Int {
        let screen = app.windows.firstMatch.frame
        for t in web.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Paragraph '")).allElementsBoundByIndex
        where t.frame.maxY > screen.minY + 1 && t.frame.minY < screen.maxY {
            return Int(t.label.dropFirst(10).prefix { $0.isNumber }) ?? 0
        }
        return 0
    }

    func testAirTour() {
        tap("home.air")
        _ = app.otherElements["air.hero"].waitForExistence(timeout: 5)
        snap("90-air")
    }

    /// Another type chosen halfway: a card's expiry and security code aren't kept with what is saved.
    func testVaultTypeSwitched() {
        tap("home.vault")
        tap("vault.unlock")
        tap("vault.add")
        if !app.segmentedControls.buttons["Card"].waitForExistence(timeout: 2) { press("Add to vault") }
        app.segmentedControls.buttons["Card"].tap()
        let typed = ["Expiry (MM/YY)": "12/27", "CVV (optional)": "999"]
        for (name, text) in typed {
            app.textFields[name].tap()
            app.textFields[name].typeText(text)
        }
        app.segmentedControls.buttons["Document"].tap()
        let toggle = app.switches["Has an expiry date"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        XCTAssertEqual(toggle.value as? String, "0", "a document has no expiry until one is picked")
        snap("97b-vault-switched")
        // Gone back to, what was typed is still there.
        app.segmentedControls.buttons["Card"].tap()
        XCTAssertEqual(app.textFields["Expiry (MM/YY)"].value as? String, "12/27")
        app.segmentedControls.buttons["Secure note"].tap()
        app.textFields["vault.title"].tap()
        app.textFields["vault.title"].typeText("Gate code")
        press("Save")
        XCTAssertTrue(app.staticTexts["Gate code"].firstMatch.waitForExistence(timeout: 5))
        app.staticTexts["Gate code"].firstMatch.tap()
        sleep(1)
        snap("97c-vault-note")
        XCTAssertFalse(app.staticTexts["CVV"].exists || app.staticTexts["Expiry"].exists, "a card's details were kept with a note")
    }

    func testVaultTour() {
        tap("home.vault")
        snap("95-vault-locked")
        tap("vault.unlock")
        snap("96-vault")
        let search = app.searchFields.firstMatch
        if !search.waitForExistence(timeout: 2) { app.swipeDown() }
        XCTAssertTrue(search.waitForExistence(timeout: 3), "no search in the open vault")
        search.tap()
        search.typeText("pass")
        XCTAssertTrue(app.staticTexts["Vehicle RC"].waitForNonExistence(timeout: 3), "search doesn't leave anything out")
        snap("96a-vault-search")
        app.staticTexts["Passport"].firstMatch.tap()
        tap("vault.scan.0")
        let page = app.images["page.image.0"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 5), "the scan did not open")
        snap("96b-vault-scan")
        page.doubleTap()
        snap("96c-vault-scan-zoomed")
        // Nothing leaves the vault from here: no button, and no menu on a long press.
        page.press(forDuration: 1.2)
        // The entry under the scan has its own button to copy the number: not one a finger can reach here.
        for name in ["page.share", "Share", "Copy", "Save Image"] {
            XCTAssertFalse(app.buttons.matching(identifier: name).allElementsBoundByIndex.contains { $0.isHittable }, "\(name) in the vault")
        }
        XCTAssertEqual(app.menuItems.count, 0, "a menu on the scan")
        // Swipe to page 2, leave the app, unlock and confirm it reopens on page 2.
        page.doubleTap()
        app.swipeLeft()
        let page2 = app.images["page.image.1"].firstMatch
        XCTAssertTrue(page2.waitForExistence(timeout: 3), "did not swipe to page 2")
        // Left with the scan open and come back to: only the lock.
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.staticTexts["Locked while you were away"].firstMatch.waitForExistence(timeout: 5), "the scan is still open after leaving the app")
        XCTAssertFalse(page2.exists, "the scan is still there under the lock")
        snap("96e-vault-scan-locked")
        press("Unlock")
        XCTAssertTrue(page2.waitForExistence(timeout: 5), "the scan doesn't reopen on the page it was on")
        tap("page.done")
        // Delete dialog closes when locking / going inactive so the entry title never shows over the lock.
        tap("vault.delete")
        XCTAssertTrue(app.staticTexts["Delete Passport?"].waitForExistence(timeout: 3), "delete dialog did not open")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.staticTexts["Locked while you were away"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Delete Passport?"].exists, "delete dialog showed over the lock")
        press("Unlock")
        XCTAssertFalse(app.staticTexts["Delete Passport?"].exists, "delete dialog stayed open after unlock")
        press("Done")
        // Left and come back to: locked, and nothing of the search is left.
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["vault.unlock"].waitForExistence(timeout: 5), "still open after leaving the app")
        XCTAssertFalse(app.searchFields.firstMatch.exists, "the locked vault shows a search field")
        snap("96d-vault-locked-again")
        tap("vault.unlock")
        if let header = element("vault.header", timeout: 3) {
            header.press(forDuration: 1.6)
            let field = app.secureTextFields["vault.passcode"]
            if field.waitForExistence(timeout: 3) {
                field.typeText("0000")
                tap("vault.passcode.submit")
                snap("97-vault-hidden")
            }
        }
    }

    /// The Shopping widget opens Quick capture on Shopping, not the Inbox.
    func testListWidgetOpensItsList() {
        app.open(URL(string: "ironloop://capture/shopping")!)
        let tab = app.buttons["capture.list.shopping"]
        XCTAssertTrue(tab.waitForExistence(timeout: 8), "quick capture did not open")
        XCTAssertTrue(tab.isSelected, "opened on another list, not Shopping")
        XCTAssertTrue(app.staticTexts["Buy Milk"].waitForExistence(timeout: 3), "shopping items not shown")
        snap("99c-widget-opens-shopping")
    }

    func testCaptureTour() {
        tap("home.capture")
        let field = app.textFields["capture.field"]
        if field.waitForExistence(timeout: 3) {
            field.tap()
            field.typeText("buy whey protein")
            tap("capture.send")
            field.typeText("call the bank about the card fee tomorrow at 11am")
            tap("capture.send")
        }
        snap("98-capture")
        let show = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Added to'")).firstMatch
        if show.waitForExistence(timeout: 2) {
            show.tap()
            snap("98b-capture-reminder")
        }
        tap("capture.editLists")
        _ = app.buttons["lists.add"].waitForExistence(timeout: 3)
        tap("lists.add")
        snap("99-capture-lists")
        press("Done")
        snap("99b-capture-new-list")
    }

    /// One sentence becomes a meal, a dose, a workout, a reading and a shopping entry; the medicine
    /// that could be either of two asks first.
    func testSayItOnceTour() {
        app.terminate()
        app.launchArguments += ["-sayTour"]
        app.launch()
        tap("home.capture")
        let field = app.textFields["capture.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "no capture field")
        field.tap()
        field.typeText("Had poha and chai, took my magnesium and iron, 20 minutes on the treadmill, weight 73.2, buy bananas")
        tap("capture.send")
        _ = element("say.reading", timeout: 2)
        XCTAssertTrue(app.buttons["say.undo.meals"].waitForExistence(timeout: 8), "the meal was not logged")
        closeKeyboard()
        snap("99s-say-card")
        for area in ["meds", "gym", "body"] {
            XCTAssertTrue(reveal("say.undo.\(area)"), "\(area) was not logged")
        }
        XCTAssertTrue(reveal("say.undo.lists"), "shopping was not logged")
        snap("99t-say-card-below")

        // Two medicines alike: nothing is marked until one is picked.
        XCTAssertTrue(reveal("say.choice.meds.0"), "no question about the iron")
        snap("99u-say-question")
        tap("say.choice.meds.0")
        XCTAssertTrue(app.buttons["say.choice.meds.0"].waitForNonExistence(timeout: 3), "question still there")
        snap("99v-say-answered")

        tap("say.undo.gym")
        XCTAssertTrue(app.buttons["say.redo.gym"].waitForExistence(timeout: 3), "workout not undone")
        snap("99w-say-undone")
        // A tap corrects it in its module's own form.
        XCTAssertTrue(reveal("say.row.meals"), "meal row gone")
        tap("say.row.meals")
        XCTAssertNotNil(element("meal.title", timeout: 5), "the meal's own form did not open")
        snap("99x-say-correct-meal")
        tap("say.form.done")
        XCTAssertTrue(reveal("say.row.meds"), "medicine row gone")
        tap("say.row.meds")
        XCTAssertNotNil(element("meds.summary", timeout: 5), "Meds did not open")
        snap("99y-say-meds")
        back()

        // "Cancel that" takes back what is left of it.
        field.tap()
        field.typeText("cancel that")
        tap("capture.send")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Undone'")).firstMatch.waitForExistence(timeout: 4), "cancel that did nothing")
        snap("99z-say-cancelled")
    }

    /// A receipt becomes one list: things ticked off and restocked, new ones only offered. One Undo.
    func testGroceriesByPhoto() {
        app.open(URL(string: "ironloop://capture/shopping")!)
        XCTAssertTrue(app.staticTexts["Buy Milk"].waitForExistence(timeout: 8), "shopping list not shown")
        tap("groceries.open")
        XCTAssertTrue(app.buttons["scan.read"].waitForExistence(timeout: 5), "scanner did not open")
        snap("99g-groceries-photo")
        tap("scan.read")
        XCTAssertTrue(app.buttons["groceries.putAway"].waitForExistence(timeout: 8), "nothing to confirm")
        XCTAssertTrue(app.buttons["groceries.row.Toor dal"].isSelected, "restock not ticked")
        XCTAssertFalse(app.buttons["groceries.row.Aashirvaad atta 5 kg"].isSelected, "something new must be asked for")
        snap("99h-groceries-confirm")
        XCTAssertTrue(reveal("groceries.row.Aashirvaad atta 5 kg"), "new thing not offered")
        tap("groceries.row.Aashirvaad atta 5 kg")
        app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Also bought (2)'")).firstMatch.tap()
        app.swipeUp()
        snap("99i-groceries-more")
        tap("groceries.putAway")
        XCTAssertTrue(app.buttons["groceries.undo"].waitForExistence(timeout: 5), "not put away")
        XCTAssertTrue(app.staticTexts["4 restocked · 2 off your list · 1 new"].exists, "summary is wrong")
        XCTAssertTrue(app.buttons["groceries.dinner.Dal tadka"].waitForExistence(timeout: 5), "own recipe not offered for dinner")
        tap("groceries.plan.Dal tadka")
        snap("99j-groceries-done")
        tap("groceries.undo")
        XCTAssertTrue(app.buttons["groceries.putAway"].waitForExistence(timeout: 5), "undo did not go back to the list")
        tap("groceries.putAway")
        tap("groceries.done")
        XCTAssertTrue(app.buttons["groceries.undoLast"].waitForExistence(timeout: 5), "undo gone with the sheet")
        XCTAssertFalse(app.staticTexts["Buy Milk"].exists, "milk still on the list")
        snap("99k-groceries-list-after")
        tap("groceries.undoLast")
        XCTAssertTrue(app.staticTexts["Buy Milk"].waitForExistence(timeout: 3), "milk did not come back")
    }

    /// Scrolls the card until a row's button is on screen, up first and then down.
    private func reveal(_ id: String) -> Bool {
        let e = app.buttons.matching(identifier: id).firstMatch
        for i in 0..<8 {
            if e.exists, e.isHittable { return true }
            if i < 4 { app.swipeUp() } else { app.swipeDown() }
        }
        return e.exists && e.isHittable
    }

    private func closeKeyboard() {
        guard app.keyboards.count > 0 else { return }
        app.navigationBars.firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.5)
    }

    func testHealthRecordsTour() {
        tap("home.health")
        snap("60-health")
        tap("health.test.Vitamin D")
        snap("61-health-test")
        back()
        // Clear of the search field, which floats over the foot of the list.
        app.swipeUp()
        tap("health.report.0")
        snap("62-health-report")
        app.swipeUp()
        XCTAssertTrue(element("health.remarks", timeout: 3) != nil)
        snap("62a-health-report-written")
        tap("health.page.0")
        let page = app.images["page.image.0"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 5), "the page did not open")
        page.pinch(withScale: 2.5, velocity: 2)
        snap("62c-health-page-zoomed")
        XCTAssertTrue(app.buttons["page.share"].exists, "no way to share a lab page")
        tap("page.done")
        back()
        app.swipeDown()
        tap("health.doctor")
        snap("62b-doctor-summary")
        back()
        app.swipeDown()
        let search = app.searchFields.firstMatch
        if !search.waitForExistence(timeout: 2) { app.swipeDown() }
        XCTAssertTrue(search.waitForExistence(timeout: 3), "no search in Health records")
        search.tap()
        search.typeText("vitamin")
        XCTAssertNotNil(element("health.test.Vitamin D"), "Vitamin D not found")
        XCTAssertNil(element("health.test.TSH", timeout: 1), "search doesn't leave anything out")
        snap("62d-health-search")
    }

    func testBodyTour() {
        tap("home.body")
        snap("63-body")
        tap("body.kind.bloodPressure")
        snap("64-body-bp")
        back()
        tap("body.weighIn")
        snap("65-body-add")
    }

    func testRecipesTour() {
        tap("home.recipes")
        snap("66-recipes")
        tap("recipes.item.Dal tadka")
        snap("67-recipe")
        tap("recipe.shop")
        snap("68-recipe-shopped")
        // Above the ingredients: out of the list once those are scrolled to.
        app.swipeDown()
        tap("recipe.alter")
        tap("alter.option.More protein")
        snap("68a-recipe-change")
        tap("alter.go")
        XCTAssertNotNil(element("alter.saveNew", timeout: 5), "no changed recipe shown")
        snap("68b-recipe-changed")
        press("Cancel")
        app.swipeDown()
        tap("recipe.cook")
        snap("69-cook")
        tap("cook.next")
        snap("69b-cook-step2")
        press("Close", "Done", "Cancel")
        back()
        tap("recipes.add")
        snap("70-recipe-add")
    }

    /// The cross on a waiting row asks first.
    func testInboxRemoveAsks() {
        app.terminate()
        app.launchArguments += ["-uiInbox"]
        app.launch()
        tap("home.dues")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'inbox.row.'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "waiting bill row missing")
        removeWaiting(row, picture: "47c-inbox-remove")
    }

    /// Waiting items shared to the server inbox appear at the top of Recipes and Dues, open straight
    /// into reading, and clear once added or saved.
    func testInboxTour() {
        app.terminate()
        app.launchArguments += ["-uiInbox"]
        app.launch()

        tap("home.recipes")
        let waitingRecipe = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'inbox.row.'")).firstMatch
        XCTAssertTrue(waitingRecipe.waitForExistence(timeout: 5), "waiting recipe row missing")
        snap("71-recipes-inbox")
        waitingRecipe.tap()
        // AddRecipeSheet reads the URL and opens the saved recipe.
        XCTAssertNotNil(element("recipe.cook", timeout: 6), "shared recipe was not read")
        snap("71b-recipe-from-inbox")
        back()
        XCTAssertTrue(waitingRecipe.waitForNonExistence(timeout: 3), "waiting recipe stayed after adding")
        back()

        tap("home.dues")
        let waitingBill = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'inbox.row.'")).firstMatch
        XCTAssertTrue(waitingBill.waitForExistence(timeout: 5), "waiting bill row missing")
        snap("47-dues-inbox")
        waitingBill.tap()
        XCTAssertTrue(app.staticTexts["Filled in from your photo. Check it before saving."].waitForExistence(timeout: 6), "bill form was not filled")
        snap("47b-due-from-inbox")
        tap("due.save")
        XCTAssertTrue(app.staticTexts["HDFC Millennia"].waitForExistence(timeout: 5), "saved bill missing")
        XCTAssertTrue(waitingBill.waitForNonExistence(timeout: 3), "waiting bill stayed after saving")
    }

    func testMealsTour() {
        tap("home.meals")
        snap("90-meals")
        breakdown("meals.breakdown.protein", "90a-meals-protein-breakdown")
        tap("meals.add")
        snap("91-meal-add")
        press("Cancel")
        tap("meal.item.Masala dosa and coffee")
        snap("92-meal")
        // Tapping away from Notes closes the keyboard.
        tap("meal.notes")
        let notes = app.descendants(matching: .any).matching(identifier: "meal.notes").firstMatch
        let focus = NSPredicate(format: "hasKeyboardFocus == true"), noFocus = NSPredicate(format: "hasKeyboardFocus == false")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: focus, evaluatedWith: notes)], timeout: 5), .completed, "notes did not take the keyboard")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: noFocus, evaluatedWith: notes)], timeout: 5), .completed, "keyboard stayed after tapping away")
        // The question opens from the Delete button, not from the middle of the form.
        tap("meal.delete")
        XCTAssertTrue(app.staticTexts["Delete this meal?"].waitForExistence(timeout: 4), "no delete question")
        snap("92a-meal-delete")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        _ = app.staticTexts["Delete this meal?"].waitForNonExistence(timeout: 3)
        back()
        // What there is to cook with is kept.
        tap("meals.kitchen")
        XCTAssertTrue(app.buttons["profile.kitchen.Instant Pot"].waitForExistence(timeout: 4), "no kitchen")
        XCTAssertTrue(app.buttons["profile.kitchen.Instant Pot"].isSelected)
        let hob = app.buttons["profile.kitchen.Induction hob"].frame
        XCTAssertGreaterThan(hob.width, hob.height * 2, "the name of an appliance doesn't fit its button")
        tap("profile.kitchen.Induction hob")
        snap("92b-kitchen")
        press("Save")
        tap("meals.kitchen")
        XCTAssertTrue(app.buttons["profile.kitchen.Induction hob"].waitForExistence(timeout: 4) && app.buttons["profile.kitchen.Induction hob"].isSelected, "the kitchen wasn't kept")
        press("Cancel")
        tap("meals.choose")
        let field = element("choose.text")
        field?.tap()
        field?.typeText("Paneer wrap or dosa?")
        tap("choose.go")
        XCTAssertNotNil(element("choose.summary", timeout: 5), "no choice shown")
        XCTAssertNotNil(element("choose.time.0", timeout: 2), "how long it takes isn't said")
        snap("93-meal-choose")
        tap("choose.alter.0")
        tap("alter.option.More protein")
        snap("93a-meal-choose-change")
        tap("alter.go")
        XCTAssertTrue(app.staticTexts["Paneer wrap, extra paneer"].waitForExistence(timeout: 5), "suggestion not changed")
        snap("93b-meal-choose-changed")
        press("Close")
        tap("meals.plan")
        snap("94-meal-plan-setup")
        tap("plan.draft")
        XCTAssertTrue(app.buttons["plan.add"].waitForExistence(timeout: 5), "no draft shown")
        snap("95-meal-plan-draft")
        app.buttons["plan.add"].tap()
        XCTAssertNotNil(element("shopping.planned", timeout: 5), "the plan doesn't lead to its shopping")
        XCTAssertTrue(app.buttons["shopping.add"].exists, "nothing to buy for the plan")
        snap("95a-meal-plan-shopping")
        press("Done")
        tap("meals.shopping")
        snap("96-meal-shopping")
        press("Cancel", "Done")
        // The days are under the title bar while the page is scrolled down.
        app.swipeDown()
        // Tomorrow is on the next week's strip when today is its last day.
        if element("meals.day.1") == nil { tap("meals.nextWeek") }
        tap("meals.day.1")
        tap("meal.item.Vegetable pasta")
        snap("96b-meal-planned")
        tap("meal.writeRecipe")
        XCTAssertNotNil(element("recipe.cook", timeout: 5), "recipe not written")
        XCTAssertNotNil(element("recipe.time", timeout: 2), "how long the recipe takes isn't said")
        snap("96c-meal-recipe")
        back()
        // A meal that has a recipe can get a new one.
        tap("recipe.rewrite")
        XCTAssertTrue(app.buttons["Keep both"].waitForExistence(timeout: 4), "no rewrite question")
        snap("96d-meal-rewrite")
        app.buttons["Keep both"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier CONTAINS 'another way'")).firstMatch.waitForExistence(timeout: 6)
                      || element("recipe.cook", timeout: 2) != nil, "new recipe not shown")
        snap("96e-meal-rewritten")
        back()
        back()
        tap("meals.history")
        XCTAssertNotNil(element("history.show", timeout: 5), "history did not open")
        snap("97-meal-history")
    }

    /// The Sunday check-in: the week in numbers, what to do next, earlier weeks and the reminder.
    func testCheckInTour() {
        tap("home.week")
        XCTAssertNotNil(element("week.line.gym", timeout: 8), "no numbers for the week")
        XCTAssertNotNil(element("week.sentences", timeout: 5), "no sentences")
        snap("99l-check-in")
        app.swipeUp()
        snap("99m-check-in-below")
        tap("week.reminder")
        XCTAssertTrue(app.switches["week.remind"].waitForExistence(timeout: 4), "the reminder can't be switched off")
        snap("99n-check-in-reminder")
        tap("week.reminder.done")
        app.swipeDown()
        tap("week.earlier")
        XCTAssertNotNil(element("week.line.meals", timeout: 5), "the week before is empty")
        XCTAssertNil(element("week.reminder", timeout: 1), "an earlier week has no next steps or reminder")
        snap("99o-check-in-earlier")
        tap("week.later")
        // What is worth doing leads to its place.
        let step = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'week.step.'")).firstMatch
        XCTAssertTrue(step.waitForExistence(timeout: 5), "nothing to do next")
        for _ in 0..<4 where !step.isHittable { app.swipeUp() }
        let area = step.identifier.replacingOccurrences(of: "week.step.", with: "")
        step.tap()
        XCTAssertTrue(app.navigationBars.buttons["BackButton"].waitForExistence(timeout: 5), "\(area) did not open")
        snap("99p-check-in-next-step")
    }

    func testAskTour() {
        tap("home.ask")
        snap("98-ask")
        let field = element("ask.field")
        field?.tap()
        field?.typeText("dosa")
        snap("98b-ask-search")
        for _ in 0..<4 { field?.typeText(XCUIKeyboardKey.delete.rawValue) }
        field?.typeText("What is due next?")
        tap("ask.go")
        XCTAssertNotNil(element("ask.answer", timeout: 5), "no answer shown")
        snap("99-ask-answer")
    }

    func testHomeTilesSetting() {
        tap("home.settings")
        XCTAssertTrue(app.switches["settings.remindersHere"].waitForExistence(timeout: 3), "device reminders switch missing")
        snap("94-settings")
        // Xcode 27 is slow to search a long form element by element: ask for the button itself.
        let tiles = app.buttons["settings.tiles"]
        XCTAssertTrue(tiles.waitForExistence(timeout: 5), "home screen row missing")
        tiles.tap()
        snap("95-home-tiles")
        let air = app.switches["tiles.air"]
        if !air.waitForExistence(timeout: 2) { app.swipeUp() }
        // Tap the switch itself (right edge), not the label.
        air.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        back()
        back()
        XCTAssertNil(element("home.air", timeout: 2), "hidden section still on Home")
        snap("95b-home-without-air")
    }

    /// Item 1: set rows use real 44 pt stepper buttons and a larger done tick.
    func testSetRowControlsTour() {
        tap("home.gym")
        XCTAssertTrue(app.buttons["gym.start"].waitForExistence(timeout: 5))
        tap("gym.start")
        XCTAssertTrue(app.buttons["workout.finish"].waitForExistence(timeout: 5))
        let moreReps = app.buttons.matching(NSPredicate(format: "label == 'More reps'")).firstMatch
        XCTAssertTrue(moreReps.waitForExistence(timeout: 3), "reps + button missing")
        XCTAssertGreaterThanOrEqual(moreReps.frame.width, 43)
        XCTAssertGreaterThanOrEqual(moreReps.frame.height, 43)
        let done = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'done.'")).firstMatch
        XCTAssertTrue(done.exists)
        XCTAssertGreaterThan(done.frame.width, moreReps.frame.width)
        moreReps.tap()
        snap("99r1-set-row-controls")
    }

    /// Item 3: Lock Screen rest card exposes +15s and Skip App Intent buttons.
    func testRestLockScreenIntentsTour() {
        app.terminate()
        app.launchArguments = ["-uiTesting", "-widgetGallery"]
        app.launch()
        let more = app.buttons["rest.live.more"]
        for _ in 0..<8 where !(more.exists && more.isHittable) { app.swipeUp() }
        XCTAssertTrue(more.waitForExistence(timeout: 3), "Lock Screen +15s button missing")
        XCTAssertTrue(app.buttons["rest.live.skip"].exists, "Lock Screen Skip button missing")
        snap("99r3-rest-lock-screen")
    }

    /// Item 5: Pause leaves workout running, Finish never discards, Discard asks first.
    func testWorkoutLeavePauseDiscardTour() {
        tap("home.gym")
        tap("gym.start")
        XCTAssertTrue(app.buttons["workout.finish"].waitForExistence(timeout: 5))
        tap("workout.finish")
        XCTAssertFalse(app.buttons["Discard workout"].waitForExistence(timeout: 1), "Finish dialog must not offer Discard")
        tapOutside()
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'done.'")).firstMatch.tap()
        press("Pause")
        XCTAssertTrue(app.buttons["gym.resume"].waitForExistence(timeout: 5), "Paused workout did not stay running")
        tap("gym.resume")
        tap("workout.more")
        tap("workout.discard")
        XCTAssertTrue(app.buttons["Discard workout"].waitForExistence(timeout: 3), "Discard did not ask first")
        snap("99r5-workout-discard-confirm")
        tapOutside()
    }

    /// Item 6: put-off exercise stays as a short line at the top with Back and Swap.
    func testPutOffAndSwapTour() {
        tap("home.gym")
        tap("gym.start")
        let later = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'later.'")).firstMatch
        XCTAssertTrue(later.waitForExistence(timeout: 5), "Later button missing")
        let id = later.identifier.replacingOccurrences(of: "later.", with: "")
        later.tap()
        XCTAssertTrue(app.buttons["putOff.back.\(id)"].waitForExistence(timeout: 3), "Back button missing on put-off line")
        XCTAssertTrue(app.buttons["putOff.swap.\(id)"].exists, "Swap button missing next to Back")
        snap("99r6-put-off-top-line")
        tap("putOff.swap.\(id)")
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 3), "Search missing in SwapExerciseSheet")
        press("Cancel")
        tap("putOff.back.\(id)")
        XCTAssertTrue(app.buttons["putOff.back.\(id)"].waitForNonExistence(timeout: 3), "Put-off line stayed after bringing back")
    }

    /// Item 9: checked-off items stay in a folded Done section with Clear.
    func testCaptureDoneSectionTour() {
        app.open(URL(string: "ironloop://capture/shopping")!)
        let row = app.buttons.matching(NSPredicate(format: "label == 'Mark Buy Milk done'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8), "Buy Milk check button missing")
        row.tap()
        let doneSection = app.descendants(matching: .any).matching(identifier: "capture.doneSection").firstMatch
        XCTAssertTrue(doneSection.waitForExistence(timeout: 3), "Folded Done section missing")
        XCTAssertFalse(app.buttons["capture.clearDone"].exists, "Done section should start folded")
        doneSection.tap()
        XCTAssertTrue(app.buttons["capture.clearDone"].waitForExistence(timeout: 3), "Clear button missing in Done section")
        snap("99r9-capture-done-section")
        tap("capture.clearDone")
        XCTAssertTrue(doneSection.waitForNonExistence(timeout: 3), "Done section stayed after Clear")
    }

    /// Items 14 & 15: cook mode shows step's scaled ingredients and supports multiple named step timers.
    func testCookModeTimersAndIngredientsTour() {
        tap("home.recipes")
        tap("recipes.item.Dal tadka")
        tap("recipe.cook")
        XCTAssertTrue(app.otherElements["cook.stepIngredients"].waitForExistence(timeout: 5), "Step ingredients missing")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'Toor dal'")).firstMatch.exists)
        snap("99r15-cook-step-ingredients")
        tap("cook.timer")
        XCTAssertTrue(app.otherElements["cook.timer.row.0"].waitForExistence(timeout: 3), "Step 1 timer missing")
        tap("cook.next")
        tap("cook.next")
        tap("cook.timer")
        XCTAssertTrue(app.otherElements["cook.timer.row.2"].waitForExistence(timeout: 3), "Step 3 timer missing")
        XCTAssertTrue(app.otherElements["cook.timer.row.0"].exists, "Step 1 timer disappeared")
        snap("99r14-cook-multi-timers")
        tap("cook.timer.cancel.0")
        XCTAssertTrue(app.otherElements["cook.timer.row.0"].waitForNonExistence(timeout: 3), "Cancelled timer stayed")
        press("Close")
        tap("recipe.cook")
        XCTAssertTrue(app.otherElements["cook.timer.row.2"].waitForExistence(timeout: 3), "Running timer did not survive Close")
    }

    /// Taps an element, scrolling the screen until it is on screen and tappable.
    /// Taps a button by identifier or label, ignoring case, trying each name in turn (iOS
    /// versions rename things: "Cancel" vs "close"). With duplicates (a sheet over a screen,
    /// a dialog listed twice) it taps the top-most visible one.
    /// iOS shows no Cancel in a question that hangs from a button: a tap beside it is the way back.
    private func tapOutside() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.93)).tap()
        sleep(1)
    }

    private func press(_ names: String..., file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(4)
        repeat {
            for name in names {
                let q = app.buttons.matching(NSPredicate(format: "identifier ==[c] %@ OR label ==[c] %@", name, name))
                // iOS 27 keeps zero-size copies of some buttons; asking those if they're
                // hittable is an error, so only consider ones with a frame on screen.
                let screen = app.windows.firstMatch.frame
                let visible = q.allElementsBoundByIndex.filter { $0.exists && !$0.frame.isEmpty && screen.intersects($0.frame) }
                if let hit = visible.last(where: { $0.isHittable }) {
                    hit.tap()
                    return
                }
            }
            Thread.sleep(forTimeInterval: 0.3)
        } while Date() < deadline
        XCTFail("no button named \(names.joined(separator: " / "))", file: file, line: line)
    }

    /// Taps a stat, checks its breakdown sheet opened, takes a picture and closes it.
    private func breakdown(_ id: String, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(id, file: file, line: line)
        let done = app.buttons["breakdown.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 4), "breakdown for \(id) did not open", file: file, line: line)
        snap(name)
        if done.exists { done.tap() }
        _ = done.waitForNonExistence(timeout: 3)
    }

    /// Finds an element by identifier, waiting up to `timeout`.
    private func element(_ id: String, timeout: TimeInterval = 2) -> XCUIElement? {
        let e = app.descendants(matching: .any).matching(identifier: id).firstMatch
        return e.waitForExistence(timeout: timeout) ? e : nil
    }

    private func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        var found = element(id)
        var looks = 0
        while found == nil && looks < 5 {
            app.swipeUp()
            looks += 1
            found = element(id)
        }
        XCTAssertNotNil(found, "missing \(id)", file: file, line: line)
        guard let el = found else { return }
        var tries = 0
        while !el.isHittable && tries < 6 {
            // Scroll toward the element: up if it is below the window, down if above.
            if el.frame.minY > app.windows.firstMatch.frame.midY { app.swipeUp() } else { app.swipeDown() }
            tries += 1
        }
        XCTAssertTrue(el.isHittable, "not tappable: \(id)", file: file, line: line)
        if el.isHittable { el.tap() }
    }

    /// Taps the navigation back button only (never another toolbar button such as Settings).
    private func back() {
        // A sheet over a pushed screen leaves two back buttons; tap the one on top.
        let all = app.navigationBars.buttons.matching(identifier: "BackButton")
        if all.firstMatch.waitForExistence(timeout: 3) {
            let hittable = all.allElementsBoundByIndex.filter(\.isHittable)
            (hittable.last ?? all.firstMatch).tap()
        } else {
            app.swipeRight()  // edge-swipe fallback
        }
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
        // Let navigation and sheet animations finish before capturing.
        Thread.sleep(forTimeInterval: 1.2)
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
