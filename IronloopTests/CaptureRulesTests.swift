import XCTest
@testable import Ironloop

final class CaptureRulesTests: XCTestCase {
    func testGuesses() {
        XCTAssertEqual(CaptureRules.guess("buy whey"), .shopping)
        XCTAssertEqual(CaptureRules.guess("Call the bank about the fee"), .todo)
        XCTAssertEqual(CaptureRules.guess("idea: rest timer on watch"), .idea)
        XCTAssertEqual(CaptureRules.guess("remind me to renew insurance"), .reminder)
        XCTAssertEqual(CaptureRules.guess("random thought"), .inbox)
    }

    func testThingsToBuyGoToShopping() {
        for note in ["milk", "Milk and eggs", "2 packs of bread", "tomatoes", "AA batteries", "toothpaste", "1 kg toor dal", "brown bread, eggs", "olive oil 500ml"] {
            XCTAssertEqual(CaptureRules.guess(note), .shopping, note)
        }
        XCTAssertEqual(CaptureRules.guess("call the milk guy"), .todo)
        XCTAssertEqual(CaptureRules.guess("I read somewhere that coffee before a workout helps"), .inbox)
        XCTAssertEqual(CaptureRules.guess("look into standing desks"), .inbox)
        for note in ["Coffee with Sam on Friday", "tea with Priya at 5", "apple watch strap broken"] {
            XCTAssertEqual(CaptureRules.guess(note), .inbox, note)
        }
    }

    func testReminderTimesFromTheServer() {
        XCTAssertNotNil(CaptureRules.parseRemindAt("2026-12-25T11:00:00"))
        XCTAssertNotNil(CaptureRules.parseRemindAt("2026-12-25T11:00:00+05:30"))
        XCTAssertNil(CaptureRules.parseRemindAt("tomorrow"))
    }

    func testCardNumbersAreRefused() {
        XCTAssertTrue(CaptureRules.looksLikeCardNumber("4111 1111 1111 1111"))
        XCTAssertTrue(CaptureRules.looksLikeCardNumber("card 4111-1111-1111-1111 exp 12/29"))
        XCTAssertFalse(CaptureRules.looksLikeCardNumber("buy 2 packs of milk"))
        XCTAssertFalse(CaptureRules.looksLikeCardNumber("call 98765 43210"))
    }

    func testGuessFallsBackToInboxWhenListIsGone() {
        XCTAssertEqual(CaptureRules.guessKey("buy whey", available: ["inbox", "shopping"]), "shopping")
        XCTAssertEqual(CaptureRules.guessKey("buy whey", available: ["inbox", "todo"]), "inbox")
        XCTAssertEqual(CaptureRules.guessKey("random thought", available: ["inbox"]), "inbox")
    }

    func testRemindDateFromText() {
        let cal = Calendar.current
        let now = Date()
        let tomorrow = cal.date(byAdding: .day, value: 1, to: now)!
        let six = CaptureRules.remindDate("Call mom tomorrow at 6pm", now: now)
        XCTAssertNotNil(six)
        if let six {
            XCTAssertTrue(cal.isDate(six, inSameDayAs: tomorrow))
            XCTAssertEqual(cal.component(.hour, from: six), 18)
        }
        // A day without a time lands at 9 in the morning.
        if let day = CaptureRules.remindDate("Book tickets tomorrow", now: now) {
            XCTAssertEqual(cal.component(.hour, from: day), 9)
        }
        XCTAssertNil(CaptureRules.remindDate("buy whey", now: now))
        XCTAssertNil(CaptureRules.remindDate("call 98765 43210", now: now))
        XCTAssertNil(CaptureRules.remindDate("pay the rent from 1 January 2020", now: now))
        XCTAssertNil(CaptureRules.remindDate("renew passport on 1 January 2099", now: now))
    }

    func testTimePhraseLeavesTheNote() {
        XCTAssertEqual(CaptureRules.withoutDate("call the bank about the card fee tomorrow at 11am"), "call the bank about the card fee")
        XCTAssertEqual(CaptureRules.withoutDate("renew passport on Friday"), "renew passport")
        XCTAssertEqual(CaptureRules.withoutDate("tomorrow 6pm: gym bag"), "gym bag")
        XCTAssertEqual(CaptureRules.withoutDate("buy milk"), "buy milk")
        // Only a time: keep what was typed.
        XCTAssertEqual(CaptureRules.withoutDate("tomorrow at 9"), "tomorrow at 9")
    }

    func testRemindChoices() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        // Wednesday 9 Dec 2026, 10:00.
        let wed = cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 10))!
        let titles = RemindChoice.options(now: wed, calendar: cal).map(\.title)
        XCTAssertEqual(titles, ["In an hour", "This evening, 6 pm", "Tomorrow, 9 am", "Saturday, 10 am"])
        // Friday 19:00: no evening slot, and Saturday is too close to offer separately.
        let fri = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 19))!
        XCTAssertEqual(RemindChoice.options(now: fri, calendar: cal).map(\.title), ["In an hour", "Tomorrow, 9 am"])
    }

    func testSpokenReminder() {
        let later = Date().addingTimeInterval(10 * 86_400)
        XCTAssertTrue(RemindChoice.spoken(later).hasPrefix("on "))
        XCTAssertTrue(RemindChoice.spoken(Date().addingTimeInterval(2 * 86_400 - 1)).contains(" at "))
    }

    func testCaptureDialogRespectsRemindersHere() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let at = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 18))!
        XCTAssertEqual(
            RemindChoice.captureDialog(listName: "Reminders", remindAt: nil, remindersHere: false, syncAvailable: false, calendar: cal),
            "Saved to Reminders."
        )
        XCTAssertTrue(
            RemindChoice.captureDialog(listName: "Reminders", remindAt: at, remindersHere: true, syncAvailable: false, calendar: cal)
                .contains("I'll remind you")
        )
        XCTAssertTrue(
            RemindChoice.captureDialog(listName: "Reminders", remindAt: at, remindersHere: false, syncAvailable: true, calendar: cal)
                .contains("Reminders come from your other device.")
        )
        XCTAssertTrue(
            RemindChoice.captureDialog(listName: "Reminders", remindAt: at, remindersHere: false, syncAvailable: false, calendar: cal)
                .contains("Reminders are off on this device.")
        )
    }

    func testReturnSubmitRule() {
        XCTAssertTrue(CaptureRules.shouldSubmitOnReturn(isReturn: true, hasShift: false, hasOtherModifiers: false))
        XCTAssertFalse(CaptureRules.shouldSubmitOnReturn(isReturn: true, hasShift: true, hasOtherModifiers: false))
        XCTAssertFalse(CaptureRules.shouldSubmitOnReturn(isReturn: true, hasShift: false, hasOtherModifiers: true))
        XCTAssertFalse(CaptureRules.shouldSubmitOnReturn(isReturn: false, hasShift: false, hasOtherModifiers: false))
    }
}
