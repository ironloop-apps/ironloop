import XCTest
@testable import Ironloop

final class SyncLogicTests: XCTestCase {
    private struct Rec: Equatable { let key: String?; let score: Int; let tag: String }

    private func extras(_ recs: [Rec]) -> [String] {
        SyncLogic.extras(recs, key: { $0.key }, score: { $0.score }).map(\.tag)
    }

    func testScoreIsWorkedOutOnlyForKeysThatOccurTwice() {
        var scored: [String] = []
        let recs = [Rec(key: "A", score: 1, tag: "a1"), Rec(key: "B", score: 5, tag: "b"), Rec(key: "A", score: 3, tag: "a2"), Rec(key: "C", score: 0, tag: "c")]
        let out = SyncLogic.extras(recs, key: { $0.key }, score: { scored.append($0.tag); return $0.score }).map(\.tag)
        XCTAssertEqual(out, ["a1"])
        XCTAssertEqual(scored.sorted(), ["a1", "a2"])
    }

    func testNoDuplicatesRemovesNothing() {
        XCTAssertEqual(extras([Rec(key: "A", score: 0, tag: "a"), Rec(key: "B", score: 0, tag: "b")]), [])
    }

    func testHigherScoreWins() {
        let recs = [Rec(key: "A", score: 0, tag: "seed"), Rec(key: "A", score: 3, tag: "edited"), Rec(key: "B", score: 0, tag: "b")]
        XCTAssertEqual(extras(recs), ["seed"])
    }

    func testTieKeepsFirst() {
        let recs = [Rec(key: "A", score: 1, tag: "first"), Rec(key: "A", score: 1, tag: "second"), Rec(key: "A", score: 1, tag: "third")]
        XCTAssertEqual(extras(recs), ["second", "third"])
    }

    func testNilKeyNeverDuplicate() {
        XCTAssertEqual(extras([Rec(key: nil, score: 0, tag: "x"), Rec(key: nil, score: 5, tag: "y")]), [])
    }

    /// Both ticked the same dose offline; each device lists its own first. If both tidied, each would
    /// delete the other's and none would be left.
    func testOneDeviceTidiesSoOneCopyIsLeft() {
        let phone = Rec(key: "dose", score: 2, tag: "phone"), pad = Rec(key: "dose", score: 2, tag: "pad")
        XCTAssertEqual(Set(extras([phone, pad]) + extras([pad, phone])), ["phone", "pad"])
        let deleted = (SyncLogic.tidiesHere(isPad: false) ? extras([phone, pad]) : [])
            + (SyncLogic.tidiesHere(isPad: true) ? extras([pad, phone]) : [])
        XCTAssertEqual(deleted, ["pad"])
    }

    /// The last ones were taken on both devices, and each put it on the shopping list.
    func testRunningOutOnBothIsOneLine() {
        typealias Line = (text: String, list: String, remindAt: Date?)
        func left(_ lines: [Line]) -> [String] {
            let gone = SyncLogic.extras(Array(lines.indices), key: { ShoppingLogic.lineKey(lines[$0].text, list: lines[$0].list, remindAt: lines[$0].remindAt) }) { _ in 0 }
            return lines.indices.filter { !gone.contains($0) }.map { lines[$0].text }
        }
        let buy = ShoppingLogic.line(for: "Aspirin")
        XCTAssertEqual(left([(buy, "shopping", nil), (buy, "shopping", nil)]), [buy])
        XCTAssertEqual(left([(buy, "shopping", nil), (buy, "inbox", nil)]).count, 2, "you moved one yourself")
        XCTAssertEqual(left([(buy, "shopping", .now), (buy, "shopping", nil)]).count, 2, "one with a reminder is yours")
        XCTAssertEqual(left([("milk", "shopping", nil), ("milk", "shopping", nil)]).count, 2, "what you wrote yourself stays")
    }

    func testChangedListWinsOverFreshDefault() {
        let fresh = SyncLogic.listScore(renamed: false, newSymbol: false, moved: false)
        let moved = SyncLogic.listScore(renamed: false, newSymbol: false, moved: true)
        XCTAssertGreaterThan(moved, fresh)
        XCTAssertGreaterThan(SyncLogic.listScore(renamed: true, newSymbol: false, moved: false),
                             SyncLogic.listScore(renamed: false, newSymbol: true, moved: true))
    }

    func testDeletedListDoesNotComeBackWithANewDevice() {
        let all = ["inbox", "todo", "idea"]
        XCTAssertEqual(SyncLogic.listsToSeed(all, existing: [], inbox: "inbox"), [0, 1, 2])
        XCTAssertEqual(SyncLogic.listsToSeed(all, existing: ["inbox", "todo"], inbox: "inbox"), [])
        XCTAssertEqual(SyncLogic.listsToSeed(all, existing: ["list.own"], inbox: "inbox"), [0, 1, 2])
    }

    func testTwoCardsBecomeOneWithoutLosingAnything() {
        XCTAssertEqual(SyncLogic.joined("Penicillin", "Dust"), "Penicillin\nDust")
        XCTAssertEqual(SyncLogic.joined("Penicillin, dust", "penicillin"), "Penicillin, dust")
        XCTAssertEqual(SyncLogic.joined("dust", "nuts, Dust"), "nuts, Dust")
        // Only whole entries count as said already.
        XCTAssertEqual(SyncLogic.joined("egg", "eggplant"), "egg\neggplant")
        XCTAssertEqual(SyncLogic.joined(" ", "Dust"), "Dust")
        XCTAssertEqual(SyncLogic.joined("Dust", ""), "Dust")
        XCTAssertEqual(SyncLogic.filled("", "O+"), "O+")
        XCTAssertEqual(SyncLogic.filled("A+", "O+"), "A+")
    }

    func testFormSavesOnlyWhatWasChanged() {
        struct Form { var name: String; var amount: Int? }
        let edits = FormEdits(was: Form(name: "Soap", amount: 3), now: Form(name: "Soap bar", amount: 3))
        XCTAssertTrue(edits.changed(\.name))
        XCTAssertFalse(edits.changed(\.amount))
        XCTAssertTrue(FormEdits(was: nil, now: Form(name: "", amount: nil)).changed(\.amount))
    }

    func testBillDeletedElsewhereIsNoticed() {
        XCTAssertEqual(SyncLogic.gone(known: ["a", "b"], now: ["b", "c"]), ["a"])
        XCTAssertEqual(SyncLogic.gone(known: [], now: ["b"]), [])
    }

    /// Taken on one device, skipped on the other, in whichever order they are stored.
    func testTakenCountsOverSkippedInAnyOrder() {
        struct Log { let taken: Bool, skipped: Bool, tag: String }
        let taken = Log(taken: true, skipped: false, tag: "taken"), skipped = Log(taken: false, skipped: true, tag: "skipped")
        let empty = Log(taken: false, skipped: false, tag: "empty")
        func counting(_ logs: [Log]) -> String? { SyncLogic.dose(logs, taken: \.taken, skipped: \.skipped)?.tag }
        XCTAssertEqual(counting([skipped, taken]), "taken")
        XCTAssertEqual(counting([taken, skipped]), "taken")
        XCTAssertEqual(counting([empty, skipped]), "skipped")
        XCTAssertNil(counting([]))
    }

    func testSingleKeepsOnePerKeyInOrder() {
        let recs = [Rec(key: "A", score: 1, tag: "a1"), Rec(key: "B", score: 0, tag: "b"), Rec(key: "A", score: 2, tag: "a2")]
        XCTAssertEqual(SyncLogic.single(recs, key: { $0.key ?? "" }, score: { $0.score }).map(\.tag), ["b", "a2"])
    }

    func testUntouchedSeedDayLosesToEditedOne() {
        let template = (name: "Full body A", exerciseIDs: ["squat", "bench"])
        let seed = SyncLogic.dayScore(name: "Full body A", exerciseIDs: ["squat", "bench"], template: template)
        let renamed = SyncLogic.dayScore(name: "Legs", exerciseIDs: ["squat", "bench"], template: template)
        let changed = SyncLogic.dayScore(name: "Full body A", exerciseIDs: ["squat"], template: template)
        XCTAssertEqual(seed, 0)
        XCTAssertGreaterThan(renamed, seed)
        XCTAssertGreaterThan(changed, seed)
        XCTAssertGreaterThan(SyncLogic.dayScore(name: "Push", exerciseIDs: [], template: nil), 0)
    }

    func testTakenDoseBeatsSkippedBeatsEmpty() {
        XCTAssertGreaterThan(SyncLogic.doseScore(taken: true, skipped: false), SyncLogic.doseScore(taken: false, skipped: true))
        XCTAssertGreaterThan(SyncLogic.doseScore(taken: false, skipped: true), SyncLogic.doseScore(taken: false, skipped: false))
    }

    func testFilledCardWins() {
        XCTAssertEqual(SyncLogic.filledCount(["", "  ", "O+"], extra: 2), 3)
        XCTAssertEqual(SyncLogic.filledCount(["", ""]), 0)
    }

    /// Both have the same data through iCloud: one of them reminds, not both and not neither.
    func testIPadStaysQuietAndIPhoneReminds() {
        XCTAssertTrue(SyncLogic.defaultRemindersHere(isPad: false))
        XCTAssertFalse(SyncLogic.defaultRemindersHere(isPad: true))
    }

    func testRemindersOffIsSaidPlainly() {
        // With sync: the other device reminds, and turning them on here means both do.
        let synced = SyncLogic.remindersOffNote(syncAvailable: true)
        XCTAssertTrue(synced.contains("come from your other device") && synced.contains("both"))
        XCTAssertEqual(SyncLogic.remindersOnButton(syncAvailable: true), "Turn on here too")
        XCTAssertFalse(SyncLogic.remindersOffNote(syncAvailable: false).contains("other device"))
        XCTAssertEqual(SyncLogic.remindersOnButton(syncAvailable: false), "Turn on here")
    }

    func testSettingsFooterMatchesTheSwitch() {
        XCTAssertTrue(SyncLogic.settingsDeviceFooter(syncAvailable: true, remindersHere: true).contains("for one device"))
        XCTAssertTrue(SyncLogic.settingsDeviceFooter(syncAvailable: true, remindersHere: false).contains("come on both"))
        XCTAssertEqual(SyncLogic.settingsDeviceFooter(syncAvailable: false, remindersHere: true),
                       "Medicine, habit, stock and capture reminders, plus bill dates in your calendar.")
        XCTAssertTrue(SyncLogic.settingsDeviceFooter(syncAvailable: false, remindersHere: false).hasPrefix("Off on this device"))
        XCTAssertEqual(SyncLogic.restoreNote(syncAvailable: false), "")
    }

    func testRestoreWordingMatchesSyncState() {
        let syncedNote = SyncLogic.restoreNote(syncAvailable: true)
        XCTAssertTrue(syncedNote.contains("only what iCloud no longer has"))
        XCTAssertTrue(syncedNote.contains("later edits and deletions made elsewhere come back"))
        XCTAssertFalse(syncedNote.contains("reach your other devices"))

        let confirmWithDate = SyncLogic.restoreConfirmMessage(syncAvailable: true, deviceWord: "iPad", backupDateText: "Yesterday")
        XCTAssertTrue(confirmWithDate.contains("Yesterday"))
        XCTAssertTrue(confirmWithDate.contains("only what iCloud no longer has"))
        XCTAssertFalse(confirmWithDate.contains("is lost"))

        let confirmNoDate = SyncLogic.restoreConfirmMessage(syncAvailable: true, deviceWord: "iPad", backupDateText: nil)
        XCTAssertTrue(confirmNoDate.contains("only what iCloud no longer has"))
        XCTAssertFalse(confirmNoDate.contains("Everything on this iPad is replaced"))

        let localConfirm = SyncLogic.restoreConfirmMessage(syncAvailable: false, deviceWord: "iPad", backupDateText: "Yesterday")
        XCTAssertTrue(localConfirm.contains("is lost"))

        XCTAssertTrue(SyncLogic.restoreFooter(syncAvailable: true, deviceWord: "iPad").contains("only what iCloud no longer has"))
        XCTAssertTrue(SyncLogic.restoreReadyMessage(syncAvailable: true, dateText: "Yesterday").contains("later edits and deletions made elsewhere come back"))
        XCTAssertFalse(SyncLogic.restoreReadyMessage(syncAvailable: false, dateText: nil).contains("iCloud"))
    }

    func testDeviceWords() {
        XCTAssertEqual(SyncLogic.deviceWord(isPad: false), "phone")
        XCTAssertEqual(SyncLogic.deviceWord(isPad: true), "iPad")
        XCTAssertEqual(SyncLogic.appleDeviceWord(isPad: false), "iPhone")
        XCTAssertEqual(SyncLogic.appleDeviceWord(isPad: true), "iPad")
    }
}
