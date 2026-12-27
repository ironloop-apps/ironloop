import XCTest
@testable import Ironloop

/// One dose on two devices, in every order that matters. Times are minutes on one clock.
final class DoseRecordsTests: XCTestCase {
    /// A refill taken back: never below nothing, and nothing where stock isn't counted.
    func testARefillTakenBack() {
        func back(_ left: Int?, _ n: Int) -> Int? { DoseStock(left: left).refilled(by: n, [:], units: 1, since: .distantPast).left }
        XCTAssertEqual(back(12, -10), 2)
        XCTAssertEqual(back(4, -10), 0, "six of them were used meanwhile")
        XCTAssertNil(back(nil, -10))
        XCTAssertEqual(back(nil, 10), 10)
        XCTAssertEqual(back(0, 10), 10)
    }

    /// None left, taken anyway, its time changed, undone: there is still none, as nothing came off.
    func testAMovedDoseKeepsWhatItTookOff() {
        let later = Self.slot.addingTimeInterval(3600), none = DoseRecords()
        for (left, after) in [(0, 0), (1, 0), (2, 0), (3, 1)] {
            let taken = none.after(.take, when: Self.slot, now: Self.slot)!
            var stock = DoseStock(left: left, counted: [:]).moved(at: Self.slot, from: none, to: taken, others: [:], units: 2, since: Self.since)
            XCTAssertEqual(stock.left, after)
            stock = stock.retimed { $0 == Self.slot ? later : nil }
            XCTAssertEqual(stock.settled([later: taken], units: 2, since: Self.since).left, after, "not taken off again")
            XCTAssertEqual(stock.settled([Self.slot: taken], units: 2, since: Self.since).left, after, "nor where the dose hasn't moved yet")
            let undone = taken.after(.undo, when: later, now: later)!
            XCTAssertEqual(stock.moved(at: later, from: taken, to: undone, others: [:], units: 2, since: Self.since).left, left)
        }
        XCTAssertNil(DoseStock(left: 4).retimed { _ in later }.saved)
        // The first time is given to one more dose, the same day.
        let taken = none.after(.take, when: Self.slot, now: Self.slot)!
        let moved = DoseStock(left: 9, counted: [DoseStock.slot(Self.slot): 1]).retimed { $0 == Self.slot ? later : nil }
        XCTAssertEqual(moved.moved(at: Self.slot, from: none, to: taken, others: [later: taken], units: 1, since: Self.since).left, 8)
    }

    /// The last one was taken in the evening, then that was undone here, and the morning's was taken on the other device.
    func testWhatComesBackIsThereForTheNextDose() {
        let evening = Self.slot, morning = Self.slot.addingTimeInterval(-12 * 3600)
        let stock = DoseStock(left: 0, counted: [DoseStock.slot(evening): 1]).settled(
            [morning: DoseRecords(marks: [DoseMark(takenAt: morning, loggedAt: morning)]), evening: DoseRecords(undos: [Self.at(5)])], units: 1, since: Self.since)
        XCTAssertEqual(stock, DoseStock(left: 0, counted: [DoseStock.slot(morning): 1]))
    }

    private static let slot = Date(timeIntervalSince1970: 1_800_000_000)
    private static let since = slot.addingTimeInterval(-14 * 86_400)
    private static func at(_ minute: Double) -> Date { slot.addingTimeInterval(minute * 60) }

    /// What iCloud does with records: one added anywhere is everywhere, one deleted anywhere is gone.
    /// The medicine itself is one record: the last device to send it wins, stock and noted doses together.
    private struct Device: Equatable {
        var logs: Set<DoseMark> = [], undos: Set<Date> = []
        var goneLogs: Set<DoseMark> = [], goneUndos: Set<Date> = []
        var stock = DoseStock(left: 10, counted: [:])

        var records: DoseRecords { DoseRecords(marks: Array(logs), undos: Array(undos)) }
        var state: String {
            guard let c = records.current else { return "open" }
            return c.takenAt != nil ? "taken" : "skipped"
        }

        mutating func write(_ new: DoseRecords) {
            goneLogs.formUnion(logs.subtracting(new.marks))
            goneUndos.formUnion(undos.subtracting(new.undos))
            logs = Set(new.marks)
            undos = Set(new.undos)
        }

        mutating func tap(_ action: DoseRecords.Action, _ minute: Double) {
            let when = DoseRecordsTests.at(minute), before = records
            guard let after = before.after(action, when: when, now: when) else { return }
            stock = stock.moved(at: DoseRecordsTests.slot, from: before, to: after, others: [:], units: 1, since: DoseRecordsTests.since)
            write(after)
        }

        mutating func settle() {
            if let new = stock.corrected([DoseRecordsTests.slot: records], units: 1, since: DoseRecordsTests.since) { stock = new }
            write(records.tidied())
        }

        // The version before undos were kept: it knows neither `DoseUndo`, `loggedAt` nor `stockDoses`.
        var oldState: String {
            let l = SyncLogic.dose(Array(logs), taken: { $0.takenAt != nil }, skipped: \.skipped)
            return l?.takenAt != nil ? "taken" : l?.skipped == true ? "skipped" : "open"
        }
        mutating func oldTake(_ minute: Double) {
            guard oldState != "taken" else { return }
            goneLogs.formUnion(logs)
            logs = [DoseMark(takenAt: DoseRecordsTests.at(minute))]
            stock.left! -= 1
        }
        mutating func oldUndo() {
            if oldState == "taken" { stock.left! += 1 }
            goneLogs.formUnion(logs)
            logs = []
        }
        mutating func oldTidy() {
            for l in SyncLogic.extras(Array(logs), key: { _ in 0 }, score: { SyncLogic.doseScore(taken: $0.takenAt != nil, skipped: $0.skipped) }) {
                logs.remove(l)
                goneLogs.insert(l)
            }
        }
    }

    private static func merge(_ a: inout Device, _ b: inout Device, stockOf last: Device) {
        let goneLogs = a.goneLogs.union(b.goneLogs), goneUndos = a.goneUndos.union(b.goneUndos)
        let all = Device(logs: a.logs.union(b.logs).subtracting(goneLogs), undos: a.undos.union(b.undos).subtracting(goneUndos),
                         goneLogs: goneLogs, goneUndos: goneUndos, stock: last.stock)
        a = all
        b = all
    }

    /// Syncs, with either device's medicine arriving last, and checks both devices before and after tidying.
    private func check(_ start: (inout Device, inout Device) -> Void, _ state: String, stock: Int, _ note: String = "", line: UInt = #line) {
        for phoneLast in [true, false] {
            var phone = Device(), pad = Device()
            start(&phone, &pad)
            Self.merge(&phone, &pad, stockOf: phoneLast ? phone : pad)
            XCTAssertEqual(phone.state, state, "as it arrives \(note)", line: line)
            for _ in 0..<2 {
                phone.settle()
                pad.settle()
                Self.merge(&phone, &pad, stockOf: phoneLast ? phone : pad)
                XCTAssertEqual(phone.state, state, note, line: line)
                XCTAssertEqual(phone.stock.left, stock, "stock, phone last: \(phoneLast) \(note)", line: line)
            }
        }
    }

    private static func sync(_ a: inout Device, _ b: inout Device, last: Device) {
        merge(&a, &b, stockOf: last)
        a.settle()
        b.settle()
    }

    // MARK: Orders of events

    func testTakenHereThenUndoneThereAfterSyncing() {
        check({ phone, pad in
            phone.tap(.take, 0)
            Self.sync(&phone, &pad, last: phone)
            XCTAssertEqual(pad.stock.left, 9)
            pad.tap(.undo, 5)
        }, "open", stock: 10)
    }

    /// The gap this is about: the undo knew only its own copy.
    func testUndoCoversACopyThatArrivesLater() {
        check({ phone, pad in
            phone.tap(.take, 0)
            pad.tap(.take, 2)
            pad.tap(.undo, 5)
        }, "open", stock: 10)
    }

    func testTakenAndUndoneBeforeAnySync() {
        check({ phone, _ in
            phone.tap(.take, 0)
            phone.tap(.undo, 1)
        }, "open", stock: 10)
    }

    func testTakenAfterAnUndoElsewhereStands() {
        check({ phone, pad in
            pad.tap(.take, 0)
            pad.tap(.undo, 5)
            phone.tap(.take, 6)
        }, "taken", stock: 9)
    }

    func testTakenAgainAfterAnUndo() {
        check({ phone, pad in
            phone.tap(.take, 0)
            Self.sync(&phone, &pad, last: phone)
            phone.tap(.undo, 2)
            Self.sync(&phone, &pad, last: phone)
            pad.tap(.take, 3)
        }, "taken", stock: 9)
    }

    /// Both undid it, then one took it after all: the other's undo comes in late, the dose stands.
    func testUndoneOnBothThenTakenOnOne() {
        check({ phone, pad in
            phone.tap(.take, 0)
            Self.sync(&phone, &pad, last: phone)
            pad.tap(.undo, 2)
            phone.tap(.undo, 3)
            phone.tap(.take, 4)
        }, "taken", stock: 9)
    }

    func testBothTookItThenOneUndidIt() {
        check({ phone, pad in
            phone.tap(.take, 0)
            pad.tap(.take, 1)
            Self.sync(&phone, &pad, last: pad)
            XCTAssertEqual(phone.stock.left, 9)
            phone.tap(.undo, 5)
        }, "open", stock: 10)
    }

    func testBothTookIt() {
        check({ phone, pad in
            phone.tap(.take, 0)
            pad.tap(.take, 1)
        }, "taken", stock: 9)
    }

    func testBothUndidIt() {
        check({ phone, pad in
            phone.tap(.take, 0)
            Self.sync(&phone, &pad, last: phone)
            phone.tap(.undo, 2)
            pad.tap(.undo, 3)
        }, "open", stock: 10)
    }

    func testTakenHereSkippedThere() {
        check({ phone, pad in
            phone.tap(.take, 0)
            pad.tap(.skip, 5)
        }, "taken", stock: 9, "no undo between: taken wins, as before")
    }

    func testSkippedAfterAnUndoStands() {
        check({ phone, pad in
            phone.tap(.take, 0)
            pad.tap(.take, 1)
            pad.tap(.undo, 2)
            pad.tap(.skip, 3)
        }, "skipped", stock: 10, "the phone's copy is from before the undo")
        check({ phone, pad in
            phone.tap(.skip, 6)
            pad.tap(.take, 1)
            pad.tap(.undo, 2)
        }, "skipped", stock: 10)
    }

    func testSkippedThereThenUndoneHere() {
        check({ phone, pad in
            phone.tap(.skip, 0)
            pad.tap(.take, 1)
            pad.tap(.undo, 2)
        }, "open", stock: 10)
    }

    func testSkippedThenTaken() {
        check({ phone, pad in
            phone.tap(.skip, 0)
            Self.sync(&phone, &pad, last: phone)
            pad.tap(.take, 1)
        }, "taken", stock: 9)
    }

    /// A day offline, long after the other device tidied everything away.
    func testOfflineForDays() {
        check({ phone, pad in
            pad.tap(.take, 1)
            pad.tap(.undo, 5)
            for _ in 0..<5 { pad.settle() }
            phone.tap(.take, 0)
        }, "open", stock: 10)
    }

    /// Both tidy at the same moment, from what each has: the last word is never what goes.
    func testBothTidyAtOnce() {
        var phone = Device(), pad = Device()
        phone.tap(.take, 0)
        pad.tap(.take, 1)
        pad.tap(.undo, 2)
        phone.tap(.undo, 3)
        phone.tap(.take, 4)
        Self.merge(&phone, &pad, stockOf: pad)
        var again = pad
        phone.settle()
        again.settle()
        XCTAssertEqual(phone, again)
        Self.merge(&phone, &again, stockOf: phone)
        XCTAssertEqual(phone.state, "taken")
        XCTAssertEqual(phone.stock.left, 9)
        XCTAssertEqual(phone.logs.count, 1)
        XCTAssertEqual(phone.undos, [])
    }

    /// Every run of three taps by either device, syncing or not after each: the last tap that changed
    /// something decides, unless one device took it and the other skipped it, not knowing.
    func testEveryShortSequence() {
        let actions: [DoseRecords.Action] = [.take, .skip, .undo]
        for code in 0..<(12 * 12 * 12) {
            var phone = Device(), pad = Device()
            var c = code, n = 0.0, note = ""
            var last: DoseRecords.Action?, sawSkip = false
            for _ in 0..<3 {
                let action = actions[c % 3], onPhone = (c / 3) % 2 == 0, syncs = (c / 6) % 2 == 0
                c /= 12
                n += 1
                note += "\(onPhone ? "phone" : "pad") \(action)\(syncs ? ", sync; " : "; ")"
                let before = onPhone ? phone.records : pad.records
                if onPhone { phone.tap(action, n) } else { pad.tap(action, n) }
                if (onPhone ? phone.records : pad.records) != before { last = action }
                if action == .skip { sawSkip = true }
                if syncs { Self.sync(&phone, &pad, last: onPhone ? phone : pad) }
            }
            for stockOf in [phone, pad] {
                var a = phone, b = pad
                Self.sync(&a, &b, last: stockOf)
                XCTAssertEqual(a.state, b.state, note)
                XCTAssertEqual(a.stock.left, a.state == "taken" ? 9 : 10, note)
                switch last {
                case .take: XCTAssertEqual(a.state, "taken", note)
                case .undo: XCTAssertEqual(a.state, "open", note)
                case .skip: XCTAssertNotEqual(a.state, "open", note)
                case nil: XCTAssertEqual(a.state, "open", note)
                }
                if !sawSkip { XCTAssertNotEqual(a.state, "skipped", note) }
            }
        }
    }

    // MARK: One device still on an older version

    func testOldVersionCantTidyTheUndoAway() {
        var phone = Device(), pad = Device()
        phone.oldTake(0)
        pad.tap(.take, 1)
        pad.tap(.undo, 5)
        Self.merge(&phone, &pad, stockOf: phone)
        phone.oldTidy()
        pad.settle()
        Self.merge(&phone, &pad, stockOf: pad)
        XCTAssertEqual(pad.state, "open")
        XCTAssertEqual(phone.oldState, "open", "the old version shows it too, once the new one has tidied")
    }

    /// The iPad takes it, and only the medicine gets out, without the dose; the iPhone takes it too.
    func testTheStockCanArriveBeforeTheDose() {
        for phoneLast in [true, false] {
            var phone = Device(), pad = Device()
            pad.tap(.take, 0)
            phone.stock = pad.stock
            phone.settle()
            XCTAssertEqual(phone.stock.left, 9)
            phone.tap(.take, 1)
            XCTAssertEqual(phone.stock.left, 9, "it is off already")
            Self.sync(&phone, &pad, last: phoneLast ? phone : pad)
            XCTAssertEqual(phone.stock.left, 9)
            XCTAssertEqual(phone.state, "taken")
            phone.tap(.undo, 3)
            XCTAssertEqual(phone.stock.left, 10)
        }
    }

    /// What an older version does to the stock can be counted wrongly, but no dose gets lost.
    func testOldVersionsStockIsNotCountedTwice() {
        var phone = Device(), pad = Device()
        phone.oldTake(0)
        Self.merge(&phone, &pad, stockOf: phone)
        pad.settle()
        XCTAssertEqual(pad.stock.left, 9)
        pad.tap(.undo, 2)
        XCTAssertEqual(pad.stock.left, 10)
        pad.tap(.take, 3)
        Self.merge(&phone, &pad, stockOf: pad)
        XCTAssertEqual(phone.oldState, "taken")
        phone.oldUndo()
        Self.merge(&phone, &pad, stockOf: phone)
        pad.settle()
        XCTAssertEqual(pad.state, "open")
        XCTAssertEqual(pad.stock.left, 10)
        pad.tap(.take, 9)
        XCTAssertEqual(pad.state, "taken")
        XCTAssertEqual(pad.stock.left, 10, "one too many: the old version's undo leaves no trace")
        for n in [11.0, 13] {
            pad.tap(.undo, n)
            XCTAssertEqual(pad.stock.left, 11, "it stays that one, and doesn't grow")
            pad.tap(.take, n + 1)
            XCTAssertEqual(pad.stock.left, 10)
        }
    }

    func testBothTookItOneInAnOldVersion() {
        for phoneLast in [true, false] {
            var phone = Device(), pad = Device()
            phone.oldTake(0)
            pad.tap(.take, 1)
            Self.merge(&phone, &pad, stockOf: phoneLast ? phone : pad)
            pad.settle()
            XCTAssertEqual(pad.stock.left, 9)
        }
    }

    /// Only the time of a taken dose set right: nothing comes off the stock again, and the other device follows.
    func testATakenTimeSetRight() {
        var phone = Device(), pad = Device()
        phone.tap(.take, 5)
        Self.sync(&phone, &pad, last: phone)
        let before = phone.records, right = before.takenAgain(Self.at(1), now: Self.at(8))
        phone.stock = phone.stock.moved(at: Self.slot, from: before, to: right, others: [:], units: 1, since: Self.since)
        phone.write(right)
        XCTAssertEqual(phone.stock.left, 9)
        Self.sync(&phone, &pad, last: phone)
        XCTAssertEqual(pad.records.current?.takenAt, Self.at(1))
        XCTAssertEqual(pad.stock.left, 9)
    }

    func testSkipFromAnOldVersionStands() {
        XCTAssertTrue(DoseMark(skipped: true).stands(undone: Self.at(0)))
        XCTAssertFalse(DoseMark().stands(undone: Self.at(0)))
        // An old version changes the record it finds: when it was taken is what counts.
        let changed = DoseMark(takenAt: Self.at(6), loggedAt: Self.at(1))
        XCTAssertTrue(changed.stands(undone: Self.at(3)))
        XCTAssertFalse(changed.notesStock)
    }

    /// Undone, and that taken back: the old time is the last word again, whichever of the two records
    /// reaches the other device first.
    func testTakenAgainArrivesInAnyOrder() {
        for skip in [false, true] {
            var phone = Device(), pad = Device()
            phone.tap(.take, 0)
            Self.sync(&phone, &pad, last: phone)
            phone.tap(skip ? .skip : .undo, 5)
            Self.sync(&phone, &pad, last: phone)
            XCTAssertEqual(pad.stock.left, 10)
            let before = phone.records, again = before.takenAgain(Self.at(0), now: Self.at(6))
            phone.stock = phone.stock.moved(at: Self.slot, from: before, to: again, others: [:], units: 1, since: Self.since)
            phone.write(again)
            XCTAssertEqual(phone.records.current?.takenAt, Self.at(0))
            XCTAssertEqual(phone.stock.left, 9)

            // The dose first: the undo still there may not clear it away.
            var early = pad
            early.logs.formUnion(phone.logs)
            XCTAssertEqual(early.state, "taken")
            early.settle()
            XCTAssertEqual(early.state, "taken")
            XCTAssertTrue(early.goneLogs.isDisjoint(with: phone.logs), "it would be deleted everywhere")
            // The deletion first: open for that moment, and nothing of it is lost.
            var late = pad
            late.logs.subtract(phone.goneLogs)
            late.undos.subtract(phone.goneUndos)
            late.settle()
            XCTAssertTrue(late.goneLogs.isDisjoint(with: phone.logs))
            for var other in [early, late] {
                Self.sync(&phone, &other, last: phone)
                XCTAssertEqual(other.records.current?.takenAt, Self.at(0))
                XCTAssertEqual(other.stock.left, 9)
                // And it can be undone once more.
                other.tap(.undo, 8)
                XCTAssertEqual(other.state, "open")
                XCTAssertEqual(other.stock.left, 10)
            }
        }
    }

    // MARK: Taps

    func testAWidgetTapHandledLateDoesNotBeatALaterUndo() {
        let undone = DoseRecords(undos: [Self.at(5)])
        XCTAssertNil(undone.after(.take, when: Self.at(1), now: Self.at(60)))
        // The time said is kept, and it is the later word all the same.
        let said = undone.after(.take, when: Self.at(7), now: Self.at(60), takenAt: Self.at(1))
        XCTAssertEqual(said?.current?.takenAt, Self.at(1))
        XCTAssertEqual(said?.current?.saidAt, Self.at(7))
        XCTAssertEqual(said?.current?.notesStock, true)
        XCTAssertEqual(DoseRecords(marks: said?.marks ?? [], undos: undone.undos).isTaken, true, "beside an undo that arrives later")
        XCTAssertEqual(undone.after(.take, when: Self.at(7), now: Self.at(60), takenAt: Self.at(20))?.current?.takenAt, Self.at(7), "never later than it was said")
        XCTAssertEqual(undone.after(.take, when: Self.at(7), now: Self.at(60))?.current?.takenAt, Self.at(7))
    }

    /// The other device's clock is a little ahead: a tap now is still the later one.
    func testClocksThatDisagree() {
        let undone = DoseRecords(undos: [Self.at(5)])
        XCTAssertEqual(undone.after(.take, when: Self.at(4), now: Self.at(4))?.isTaken, true)
        let taken = DoseRecords(marks: [DoseMark(takenAt: Self.at(5), loggedAt: Self.at(5))])
        let after = taken.after(.undo, when: Self.at(4), now: Self.at(4))
        XCTAssertEqual(after.map { DoseRecords(marks: taken.marks, undos: $0.undos).current == nil }, true)
    }

    func testTapsThatChangeNothing() {
        let t = Self.at(0), later = Self.at(1)
        XCTAssertNil(DoseRecords().after(.undo, when: t, now: t))
        XCTAssertNil(DoseRecords(marks: [DoseMark(takenAt: t)]).after(.take, when: later, now: later))
        XCTAssertNil(DoseRecords(marks: [DoseMark(skipped: true)]).after(.skip, when: later, now: later))
    }

    // MARK: Stock

    /// Each device took another medicine time offline: only one device's number survives.
    func testDifferentDosesOnTwoDevices() {
        let evening = Self.slot.addingTimeInterval(12 * 3600)
        func taken(_ t: Date) -> DoseRecords { DoseRecords(marks: [DoseMark(takenAt: t, loggedAt: t)]) }
        let phone = DoseStock(left: 9, counted: [DoseStock.slot(Self.slot): 1])
        let both = phone.settled([Self.slot: taken(Self.slot), evening: taken(evening)], units: 1, since: Self.since)
        XCTAssertEqual(both.left, 8)
        XCTAssertEqual(both.settled([Self.slot: taken(Self.slot), evening: taken(evening)], units: 1, since: Self.since), both)
    }

    func testStockNeverNotedIsRightAsItIs() {
        let taken = DoseRecords(marks: [DoseMark(takenAt: Self.slot, loggedAt: Self.slot)])
        let s = DoseStock(left: 10, saved: nil).settled([Self.slot: taken], units: 2, since: Self.since)
        XCTAssertEqual(s, DoseStock(left: 10, counted: [DoseStock.slot(Self.slot): 2]))
        XCTAssertEqual(DoseStock(left: nil, saved: "1:1").settled([Self.slot: taken], units: 2, since: Self.since), DoseStock(left: nil))
    }

    func testStockWaitsForARecordStillOnItsWay() {
        let s = DoseStock(left: 9, counted: [DoseStock.slot(Self.slot): 1])
        XCTAssertEqual(s.settled([:], units: 1, since: Self.since), s)
    }

    func testStockForgetsOldDoses() {
        let old = Self.since.addingTimeInterval(-4 * 86_400)
        let taken = DoseRecords(marks: [DoseMark(takenAt: old, loggedAt: old)])
        XCTAssertEqual(DoseStock(left: 9, counted: [DoseStock.slot(old): 1]).settled([old: taken], units: 1, since: Self.since),
                       DoseStock(left: 9, counted: [:]))
    }

    func testStockSavesAsText() {
        XCTAssertEqual(DoseStock(left: 3, counted: [20: 1, 5: 0]).saved, "5:0,20:1")
        XCTAssertEqual(DoseStock(left: 3, saved: "5:0,20:1"), DoseStock(left: 3, counted: [5: 0, 20: 1]))
        XCTAssertEqual(DoseStock(left: 3, saved: ""), DoseStock(left: 3, counted: [:]))
        XCTAssertNil(DoseStock(left: 3).saved)
        // The version before reads the notes of this one, and skips what it doesn't know.
        XCTAssertEqual(DoseStock(left: 3, saved: "5:0,20:1,o5,zEurope/Berlin"), DoseStock(left: 3, counted: [5: 0, 20: 1]))
        XCTAssertEqual(DoseStock(left: 3, saved: "zEurope/Berlin"), DoseStock(left: 3, counted: [:]))
    }

    /// With none left a dose takes nothing off, so undoing it gives nothing back.
    func testUndoWithNoStockLeft() {
        var phone = Device()
        phone.stock = DoseStock(left: 0, counted: [:])
        phone.tap(.take, 0)
        XCTAssertEqual(phone.stock.left, 0)
        phone.tap(.undo, 1)
        XCTAssertEqual(phone.stock.left, 0)
        phone.tap(.take, 2)
        phone.stock = phone.stock.refilled(by: 30, [Self.slot: phone.records], units: 1, since: Self.since)
        phone.settle()
        XCTAssertEqual(phone.stock.left, 30, "taken before there was any")
        // One left of the two a dose needs.
        let one = DoseStock(left: 1, counted: [:]), taken = DoseRecords(marks: [DoseMark(takenAt: Self.slot, loggedAt: Self.slot)])
        let used = one.moved(at: Self.slot, from: DoseRecords(), to: taken, others: [:], units: 2, since: Self.since)
        XCTAssertEqual(used.left, 0)
        let back = used.moved(at: Self.slot, from: taken, to: DoseRecords(undos: [Self.at(1)]), others: [:], units: 2, since: Self.since)
        XCTAssertEqual(back.left, 1)
    }

    /// Refilled on the iPhone while the iPad took a dose, both offline. The medicine is one record, so
    /// only one side's survives; the dose comes off either way, and never twice.
    func testRefillHereWhileTakenThere() {
        for (refillLast, left) in [(true, 39), (false, 9)] {
            var phone = Device(), pad = Device()
            phone.stock = phone.stock.refilled(by: 30, [:], units: 1, since: Self.since)
            pad.tap(.take, 1)
            Self.merge(&phone, &pad, stockOf: refillLast ? phone : pad)
            for _ in 0..<2 {
                phone.settle()
                pad.settle()
                XCTAssertEqual(phone.stock.left, left)
                XCTAssertEqual(pad.stock.left, left)
            }
        }
        // Never noted before (just updated): the refill notes it, so the dose still comes off.
        let refilled = DoseStock(left: 10).refilled(by: 30, [:], units: 1, since: Self.since)
        XCTAssertEqual(refilled, DoseStock(left: 40, counted: [:]))
    }

    /// The morning's was undone and the evening's taken on the other device: the number is the same, but not what it is
    /// about. Two per dose from then on, and it was one short.
    func testOneBackAndOneOffIsNoted() {
        let morning = Self.slot, evening = Self.slot.addingTimeInterval(12 * 3600)
        let doses = [morning: DoseRecords(undos: [Self.at(5)]), evening: DoseRecords(marks: [DoseMark(takenAt: evening, loggedAt: evening)])]
        let stock = DoseStock(left: 9, counted: [DoseStock.slot(morning): 1]).corrected(doses, units: 1, since: Self.since)
        XCTAssertEqual(stock, DoseStock(left: 9, counted: [DoseStock.slot(evening): 1]))
        XCTAssertNil(stock?.corrected(doses, units: 2, since: Self.since))
    }

    /// Saving a medicine sends all of it. By itself the app does that only for a new number, not to
    /// note doses for the first time or to forget old ones.
    func testNothingIsSavedForTheNotesAlone() {
        let taken = [Self.slot: DoseRecords(marks: [DoseMark(takenAt: Self.slot, loggedAt: Self.slot)])]
        XCTAssertNil(DoseStock(left: 10).corrected(taken, units: 1, since: Self.since), "first launch")
        let old = DoseStock.slot(Self.since) - 4 * 86_400
        XCTAssertNil(DoseStock(left: 9, counted: [old: 1, DoseStock.slot(Self.slot): 1]).corrected(taken, units: 1, since: Self.since))
        XCTAssertNil(DoseStock(left: nil).corrected(taken, units: 1, since: Self.since))
        XCTAssertEqual(DoseStock(left: 10, counted: [old: 1]).corrected(taken, units: 1, since: Self.since),
                       DoseStock(left: 9, counted: [DoseStock.slot(Self.slot): 1]))
    }

    func testStockWarnsOnce() {
        func low(_ a: Int?, _ b: Int?) -> Bool { MedLogic.wentLow(from: a, to: b, unitsPerDose: 1, dosesPerDay: 1, warnDays: 5) }
        XCTAssertTrue(low(7, 5), "two doses at once, one from each device")
        XCTAssertFalse(low(5, 4))
        XCTAssertFalse(low(7, 6))
        XCTAssertFalse(low(5, 35))
        XCTAssertFalse(low(nil, 5))
    }

    // MARK: Two records of one dose

    /// The iPhone keeps one of two copies. An undo from between them, still on its way, must not
    /// cover the one that is left.
    func testTheLatestCopyIsKept() {
        for order in [[0.0, 7.0], [7.0, 0.0]] {
            var both = DoseRecords(marks: order.map { DoseMark(takenAt: Self.at($0), loggedAt: Self.at($0)) })
            both = both.oneCopy()
            XCTAssertEqual(both.marks.map(\.takenAt), [Self.at(7)])
            both.undos = [Self.at(5)]
            XCTAssertTrue(both.isTaken)
        }
        let skipped = DoseMark(skipped: true, loggedAt: Self.at(9)), taken = DoseMark(takenAt: Self.at(1), loggedAt: Self.at(1))
        XCTAssertEqual(DoseRecords(marks: [skipped, taken]).oneCopy().marks, [taken, skipped], "taken counts, and the later skip waits behind it")
        let sooner = DoseMark(skipped: true, loggedAt: Self.at(0))
        XCTAssertEqual(DoseRecords(marks: [sooner, taken]).oneCopy().marks, [taken])
        XCTAssertEqual(DoseRecords(marks: [DoseMark(skipped: true), taken]).oneCopy().marks, [taken])
        XCTAssertEqual(DoseRecords(marks: [sooner, skipped]).oneCopy().marks, [skipped])
    }

    /// Taken on the iPad, which sends that, and undone there. Skipped on the iPhone, which knew neither, gets the
    /// first of the two and leaves one record.
    func testASkipOutlivesATakeThatWasUndone() {
        for phoneLast in [true, false] {
            var phone = Device(), pad = Device()
            pad.tap(.take, 0)
            let sent = pad.records
            pad.tap(.undo, 1)
            phone.tap(.skip, 5)
            phone.write(DoseRecords(marks: phone.records.marks + sent.marks))
            XCTAssertEqual(phone.state, "taken")
            phone.write(phone.records.oneCopy())
            phone.write(phone.records.oneCopy())
            XCTAssertEqual(phone.state, "taken")
            Self.sync(&phone, &pad, last: phoneLast ? phone : pad)
            XCTAssertEqual(phone.state, "skipped", "your last word")
            XCTAssertEqual(phone.logs.count, 1)
        }
    }

    func testTheKeptCopyRemembersAnOldVersionCountedIt() {
        let old = DoseMark(takenAt: Self.at(0)), new = DoseMark(takenAt: Self.at(2), loggedAt: Self.at(2))
        let one = DoseRecords(marks: [new, old]).oneCopy()
        XCTAssertEqual(one.marks, [DoseMark(takenAt: Self.at(2))])
        XCTAssertNil(DoseStock(left: 9, counted: [:]).corrected([Self.slot: one], units: 1, since: Self.since))
    }

    func testDifferenceCountsCopies() {
        let d = SyncLogic.difference([1, 1, 2, 3], { $0 }, to: [1, 2, 4])
        XCTAssertEqual(d.drop, [1, 3])
        XCTAssertEqual(d.add, [4])
    }

    /// iCloud may round times: an undo and the skip that came with it stay together.
    func testTapTimesAreWholeSeconds() {
        let t = Self.at(0).addingTimeInterval(0.6789)
        XCTAssertEqual(SyncLogic.tapTime(t, now: t, last: nil), Self.at(0))
        XCTAssertEqual(SyncLogic.tapTime(t, now: t, last: Self.at(0)), Self.at(0).addingTimeInterval(1))
        XCTAssertEqual(SyncLogic.tapTime(t, now: t, last: Self.at(0).addingTimeInterval(0.5)), Self.at(0).addingTimeInterval(2))
        XCTAssertNil(SyncLogic.tapTime(t, now: Self.at(5), last: Self.at(3)))
        // Two quick taps: the second is not taken for a late one.
        XCTAssertNotNil(SyncLogic.tapTime(t, now: t.addingTimeInterval(0.4), last: t.addingTimeInterval(0.3)))
    }
}
