import XCTest
@testable import Ironloop

final class HabitTests: XCTestCase {
    private let cal = Calendar(identifier: .gregorian)
    private func d(_ m: Int, _ day: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: day))! }

    func testStreakCountsBackAndIgnoresUntickedToday() {
        let done: Set<Date> = [d(3, 7), d(3, 8), d(3, 9)]
        XCTAssertEqual(HabitLogic.streak(done: done, weekdays: [], created: d(1, 1), today: d(3, 10), calendar: cal), 3)
        XCTAssertEqual(HabitLogic.streak(done: done.union([d(3, 10)]), weekdays: [], created: d(1, 1), today: d(3, 10), calendar: cal), 4)
    }

    func testMissedDayBreaksStreak() {
        let done: Set<Date> = [d(3, 6), d(3, 8), d(3, 9)]
        XCTAssertEqual(HabitLogic.streak(done: done, weekdays: [], created: d(1, 1), today: d(3, 10), calendar: cal), 2)
    }

    func testUnscheduledDaysDoNotBreakStreak() {
        // Mondays and Wednesdays only: 2026-03-02 Mon, 03-04 Wed, 03-09 Mon.
        let done: Set<Date> = [d(3, 2), d(3, 4), d(3, 9)]
        XCTAssertEqual(HabitLogic.streak(done: done, weekdays: [2, 4], created: d(1, 1), today: d(3, 10), calendar: cal), 3)
    }

    func testStreakStopsAtCreation() {
        XCTAssertEqual(HabitLogic.streak(done: [d(3, 9)], weekdays: [], created: d(3, 9), today: d(3, 10), calendar: cal), 1)
    }

    func testRate() {
        let done: Set<Date> = [d(3, 9), d(3, 10)]
        XCTAssertEqual(HabitLogic.rate(done: done, weekdays: [], created: d(3, 7), days: 30, today: d(3, 10), calendar: cal)!, 0.5, accuracy: 0.001)
    }

    func testStreakBreakdownMatchesStreak() {
        let done: Set<Date> = [d(3, 5), d(3, 7), d(3, 8), d(3, 9)]
        let b = HabitLogic.breakdown(name: "Stretch", done: done, weekdays: [], created: d(3, 1), today: d(3, 10), calendar: cal)
        XCTAssertEqual(b.total, "3 days")
        XCTAssertEqual(b.sections[0].rows.count, HabitLogic.streak(done: done, weekdays: [], created: d(3, 1), today: d(3, 10), calendar: cal))
        XCTAssertTrue(b.notes[0].hasPrefix("Today isn't ticked"))
        XCTAssertTrue(b.notes[1].hasPrefix("Last missed") && b.notes[1].contains("6"))
    }

    func testOrderedPutsLeftTodayFirstThenRestDayThenDone() {
        struct Item: Equatable { let name: String; let weekdays: [Int]; let done: Bool }
        // 2026-03-10 is a Tuesday (weekday 3).
        let items = [
            Item(name: "Done", weekdays: [], done: true),
            Item(name: "Rest", weekdays: [2], done: false),
            Item(name: "Due1", weekdays: [], done: false),
            Item(name: "Due2", weekdays: [3], done: false),
        ]
        let sorted = HabitLogic.ordered(items, weekdays: \.weekdays, isDoneToday: \.done, today: d(3, 10), calendar: cal)
        XCTAssertEqual(sorted.map(\.name), ["Due1", "Due2", "Rest", "Done"])
    }
}

/// One habit on one day, ticked and unticked on two devices. Times are minutes on one clock.
final class HabitTicksTests: XCTestCase {
    private static func at(_ minute: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + minute * 60) }

    /// What iCloud does: a record added anywhere is everywhere, one deleted anywhere is gone.
    private struct Device {
        var day = HabitTicks()
        var goneTicks: Set<Date?> = [], goneUndos: Set<Date> = []

        mutating func write(_ new: HabitTicks) {
            goneTicks.formUnion(Set(day.ticks).subtracting(new.ticks))
            goneUndos.formUnion(Set(day.undos).subtracting(new.undos))
            day = new
        }
        mutating func tap(_ done: Bool, _ minute: Double) {
            let t = HabitTicksTests.at(minute)
            if let new = day.after(done: done, when: t, now: t) { write(new) }
        }
        mutating func settle() { write(day.tidied()) }
    }

    private func sync(_ a: inout Device, _ b: inout Device) {
        let goneTicks = a.goneTicks.union(b.goneTicks), goneUndos = a.goneUndos.union(b.goneUndos)
        let day = HabitTicks(ticks: Array(Set(a.day.ticks).union(b.day.ticks).subtracting(goneTicks)),
                             undos: Array(Set(a.day.undos).union(b.day.undos).subtracting(goneUndos)))
        a = Device(day: day, goneTicks: goneTicks, goneUndos: goneUndos)
        b = a
    }

    func testUntickCoversACopyTickedOfflineElsewhere() {
        var phone = Device(), pad = Device()
        phone.tap(true, 0)
        pad.tap(true, 1)
        pad.tap(false, 2)
        sync(&phone, &pad)
        XCTAssertFalse(phone.day.isDone, "as it arrives")
        phone.settle()
        pad.settle()
        sync(&phone, &pad)
        XCTAssertFalse(phone.day.isDone)
        XCTAssertEqual(phone.day.ticks, [])
        phone.tap(true, 5)
        sync(&phone, &pad)
        XCTAssertTrue(pad.day.isDone)
        XCTAssertEqual(pad.day.undos, [])
    }

    /// Every run of four taps by either device, syncing or not after each: the last one that changed
    /// something decides.
    func testTheLastTapDecides() {
        for code in 0..<(8 * 8 * 8 * 8) {
            var phone = Device(), pad = Device()
            var c = code, last = false, note = ""
            for n in 1...4 {
                let done = c % 2 == 0, onPhone = (c / 2) % 2 == 0, syncs = (c / 4) % 2 == 0
                c /= 8
                note += "\(onPhone ? "phone" : "pad") \(done ? "ticks" : "unticks")\(syncs ? ", sync; " : "; ")"
                let before = onPhone ? phone.day : pad.day
                if onPhone { phone.tap(done, Double(n)) } else { pad.tap(done, Double(n)) }
                if (onPhone ? phone.day : pad.day) != before { last = done }
                if syncs {
                    sync(&phone, &pad)
                    phone.settle()
                    pad.settle()
                }
            }
            sync(&phone, &pad)
            XCTAssertEqual(phone.day.isDone, last, note)
            phone.settle()
            pad.settle()
            sync(&phone, &pad)
            XCTAssertEqual(phone.day.isDone, last, note)
        }
    }

    /// An older version keeps no time: a tick of its own stands, one it knew of goes with the untick.
    func testTicksFromAnOlderVersion() {
        XCTAssertTrue(HabitTicks(ticks: [nil], undos: [Self.at(1)]).isDone)
        let off = HabitTicks(ticks: [nil]).after(done: false, when: Self.at(1), now: Self.at(1))
        XCTAssertEqual(off, HabitTicks(undos: [Self.at(1)]))
    }

    func testAWidgetTapHandledLateDoesNotBeatALaterUntick() {
        let off = HabitTicks(undos: [Self.at(5)])
        XCTAssertNil(off.after(done: true, when: Self.at(1), now: Self.at(60)))
        XCTAssertEqual(off.after(done: true, when: Self.at(7), now: Self.at(60)), HabitTicks(ticks: [Self.at(7)]))
        XCTAssertNil(off.after(done: false, when: Self.at(7), now: Self.at(7)))
    }
}
