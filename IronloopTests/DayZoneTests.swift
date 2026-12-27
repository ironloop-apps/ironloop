import XCTest
@testable import Ironloop

final class DayZoneTests: XCTestCase {
    private let india = TimeZone(identifier: "Asia/Kolkata")!, london = TimeZone(identifier: "Europe/London")!, newYork = TimeZone(identifier: "America/New_York")!

    private func at(_ zone: TimeZone, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour, minute: minute))!
    }
    private func forget() { for key in [DayZone.zoneKey, DayZone.sinceKey] { UserDefaults.standard.removeObject(forKey: key) } }
    override func setUp() { forget() }
    override func tearDown() { forget() }

    /// The shortest order that failed: 9:00 taken in India, then you are in London, where it is 4:30 the same day.
    func testTheDoseOfThisMorningIsStillThisMorningsInLondon() {
        let taken = at(india, 1, 11, 9)
        XCTAssertEqual(DayZone.slot(taken, zone: india.identifier, made: taken, to: london), at(london, 1, 11, 9))
        XCTAssertEqual(DayZone.slot(taken, zone: india.identifier, made: taken, to: india), taken)
    }

    /// There and back again, over every hour of a day, midnight and the days the clocks change.
    func testADayAndTimeSurviveEveryTrip() {
        let zones = ["Asia/Kolkata", "Europe/London", "America/New_York", "Australia/Lord_Howe", "Pacific/Kiritimati", "Pacific/Pago_Pago", "America/Santiago"].compactMap(TimeZone.init(identifier:))
        XCTAssertEqual(zones.count, 7)
        for from in zones { for to in zones { for (m, d) in [(1, 1), (1, 11), (3, 28), (6, 30), (12, 31)] { for h in [0, 4, 9, 23] {
            let date = at(from, m, d, h, 30), there = DayZone.here(date, from: from.identifier, to: to)
            if from.isDaylightSavingTime(for: date) == from.isDaylightSavingTime(for: at(from, m, d)) { XCTAssertEqual(there, at(to, m, d, h, 30), "\(from) \(to) \(m)-\(d) \(h)") }
            XCTAssertEqual(DayZone.there(there, in: from.identifier, from: to), date, "\(from) \(to) \(m)-\(d) \(h)")
            // Enough of them are read to find it.
            XCTAssertLessThan(abs(there.timeIntervalSince(date)), 2 * 86_400)
        } } } }
        let odd = at(india, 1, 11, 9).addingTimeInterval(12.25)
        XCTAssertEqual(DayZone.here(odd, from: india.identifier, to: london), at(london, 1, 11, 9).addingTimeInterval(12.25))
        XCTAssertEqual(DayZone.here(odd, from: "Mars/Base", to: london), odd)
    }

    /// A time the clock skips is still on its own day, also on the hour and where the clock moves half an hour.
    func testASkippedTimeStaysOnItsDay() {
        for (id, m, d, times) in [("Australia/Lord_Howe", 10, 3, [120, 135]), ("America/New_York", 3, 14, [120, 150]), ("Europe/London", 3, 28, [60, 90]), ("America/Santiago", 9, 5, [0, 30])] {
            let zone = TimeZone(identifier: id)!, elsewhere = at(india, m, d)
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = zone
            for t in times {
                let day = cal.startOfDay(for: at(zone, m, d, 12))
                XCTAssertTrue(cal.isDate(cal.clock(t, on: day)!, inSameDayAs: day), "\(id) \(t)")
                let there = DayZone.there(elsewhere.addingTimeInterval(Double(t) * 60), in: id, from: india), back = DayZone.here(there, from: id, to: india)
                XCTAssertTrue(cal.isDate(there, inSameDayAs: day), "\(id) \(t)")
                XCTAssertLessThanOrEqual(abs(back.timeIntervalSince(elsewhere) - Double(t) * 60), 3600)
            }
        }
    }

    // MARK: Old records

    /// As they were on 27 Dec 2026: no zone, a week of doses at 9:00 and 21:00 in India, habit ticks at midnight.
    private var oldDoses: [(at: Date, times: [Int])] { (4...10).flatMap { d in [9, 21].map { (at(india, 1, d, $0), [540, 1260]) } } }

    /// Nothing changes with the update: at home, away, and where it isn't known where home is.
    func testAnUpdateMovesNoOldRecord() {
        for home in [india, london, newYork] {
            for dose in oldDoses { XCTAssertEqual(DayZone.slot(dose.at, zone: nil, made: dose.at, to: home), dose.at, "not known: as before") }
        }
        DayZone.remember(india.identifier, now: at(india, 1, 11, 8))
        for dose in oldDoses { XCTAssertEqual(DayZone.slot(dose.at, zone: nil, made: dose.at, to: india), dose.at) }
        // And then they stay where they were when you leave.
        XCTAssertEqual(DayZone.slot(at(india, 1, 10, 21), zone: nil, made: at(india, 1, 10, 21), to: newYork), at(newYork, 1, 10, 21))
        XCTAssertEqual(DayZone.slot(at(india, 1, 10, 21), zone: nil, made: nil, to: newYork), at(newYork, 1, 10, 21))
        // An iPad with the older version is along on the trip: its clock is London's.
        let there = at(london, 1, 12, 9)
        XCTAssertEqual(DayZone.slot(there, zone: nil, made: there, to: london), there)
    }

    func testHomeIsOnlyLearntAtHome() {
        let ticks = (4...10).map { at(india, 1, $0) }
        XCTAssertTrue(DayZone.fits(doses: oldDoses, days: ticks, in: india))
        XCTAssertFalse(DayZone.fits(doses: oldDoses, days: ticks, in: london), "away when the update came")
        XCTAssertFalse(DayZone.fits(doses: [], days: [], in: india), "nothing to go by")
        XCTAssertTrue(DayZone.fits(doses: oldDoses + [(at(london, 1, 3, 9), [540, 1260])], days: ticks, in: india), "a day away once")
        XCTAssertFalse(DayZone.fits(doses: oldDoses, days: (1...14).map { at(london, 2, $0) }, in: india), "half of it was elsewhere")
    }

    /// Two doses an hour apart on the day the clocks change, taken in the version before: the moment in the later one's
    /// record is the time of the earlier one now. Read and written any number of times, each keeps its own.
    func testStockNotesOfAClockChangeDayStayTheirOwn() {
        let berlin = TimeZone(identifier: "Europe/Berlin")!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = berlin
        for day in [DateComponents(year: 2026, month: 10, day: 25), DateComponents(year: 2026, month: 3, day: 29)] {
            let midnight = cal.date(from: day)!
            let raw = [480, 540].map { midnight.addingTimeInterval(Double($0) * 60) }
            let slots = raw.map { DayZone.slot($0, zone: nil, made: nil, to: berlin) }
            XCTAssertEqual(slots, [480, 540].map { cal.clock($0, on: midnight)! })
            XCTAssertNotEqual(raw, slots)
            let old = Dictionary(uniqueKeysWithValues: zip(raw.map(DoseStock.slot), slots))
            let back = Dictionary(uniqueKeysWithValues: zip(slots.map(DoseStock.slot), raw.map(DoseStock.slot)))
            var text: String? = "\(DoseStock.slot(raw[0])):1,\(DoseStock.slot(raw[1])):2"
            for _ in 0..<4 {
                let s = DoseStock.read(9, text, old: old, all: old, zone: nil, made: nil)
                XCTAssertEqual(s.counted, [DoseStock.slot(slots[0]): 1, DoseStock.slot(slots[1]): 2])
                text = s.written(in: DayZone.current, old: back)
            }
        }
    }

    func testADayWrittenWithoutAZoneIsThatDayElsewhere() {
        let day = DayZone.day(Calendar.current.startOfDay(for: at(london, 1, 11, 12)), in: nil)
        for zone in ["America/Los_Angeles", "Asia/Tokyo", "Asia/Kolkata", "Europe/London", "America/New_York"] {
            XCTAssertFalse(DayZone.isMidnight(day, in: zone))
        }
        for zone in ["Pacific/Honolulu", "America/New_York", "Europe/London", "Asia/Kolkata", "Australia/Lord_Howe", "Pacific/Auckland"] {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: zone)!
            XCTAssertEqual(cal.component(.day, from: day), 11, zone)
        }
        // A dose in the medicine's zone, but not at a time the clock skips there.
        let slot = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 9))!
        XCTAssertEqual(DayZone.here(DayZone.written(slot, in: "Europe/Berlin").date, from: "Europe/Berlin"), slot)
        XCTAssertEqual(DayZone.written(slot, in: nil).zone, DayZone.current)
    }

    func testHomeIsLearntFromMidnightsBeforeDoses() {
        // The medicine moved from 9:00 to 10:00 since.
        let doses = (0..<300).map { (at: at(india, 1, 1, 9).addingTimeInterval(Double($0) * -86_400), times: [600]) }
        let ticks = (0..<300).map { at(india, 1, 1).addingTimeInterval(Double($0) * -86_400) }
        XCTAssertTrue(DayZone.fits(doses: doses, days: ticks, in: india))
        XCTAssertFalse(DayZone.fits(doses: doses, days: [], in: india), "without them there is no telling")
        // Every eight hours is that in Tokyo and in London; so is every twelve, and with one more between it is nearly.
        for times in [[0, 480, 960], [540, 1260], [360, 600, 840, 1080, 1320, 120]] {
            let even = (1...20).flatMap { d in times.map { (at: at(london, 1, d, $0 / 60), times: times) } }
            XCTAssertFalse(DayZone.fits(doses: even, days: [], in: london), "\(times)")
        }
        let day = (1...20).flatMap { d in [480, 720, 960, 1200].map { (at: at(india, 1, d, $0 / 60), times: [480, 720, 960, 1200]) } }
        XCTAssertTrue(DayZone.fits(doses: day, days: [], in: india))
        XCTAssertFalse(DayZone.fits(doses: day, days: [], in: TimeZone(secondsFromGMT: 5 * 3600 + 1800 - 4 * 3600)!), "three of four fit four hours away")
        // One bill was paid on the trip that is still going on.
        let morning = (1...20).map { (at: at(india, 1, $0, 9), times: [540]) }
        XCTAssertFalse(DayZone.fits(doses: morning, days: [at(london, 1, 21)], in: london))
        XCTAssertTrue(DayZone.fits(doses: morning, days: [at(india, 1, 5)], in: india))
    }

    /// The version before counted the minutes from midnight: on the day the clocks go forward 9:00 was at 10:00.
    func testAnOldDoseOnTheDayTheClocksChange() {
        let old = at(london, 3, 28).addingTimeInterval(9 * 3600)
        XCTAssertEqual(DayZone.slot(old, zone: nil, made: old, to: london), at(london, 3, 28, 9))
        XCTAssertEqual(DayZone.slot(old, zone: london.identifier, made: old, to: london), at(london, 3, 28, 10))
        let autumn = at(london, 10, 31).addingTimeInterval(9 * 3600)
        XCTAssertEqual(DayZone.slot(autumn, zone: nil, made: autumn, to: london), at(london, 10, 31, 9))
    }

    // MARK: Bills

    /// The shortest order that failed: due today in India, then you are in London on the same day, and it was overdue.
    func testABillsDateIsThatDayEverywhere() {
        func cal(_ z: TimeZone) -> Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = z; return c }
        func rule(_ date: Date, _ zone: TimeZone) -> DueRule {
            DueRule(kind: .renewal, dueDay: 5, date: DayZone.here(date, from: india.identifier, to: zone), repeatRule: .monthly)
        }
        let first = at(india, 1, 11), now = at(india, 1, 11, 10)
        XCTAssertEqual(rule(first, india).current(now: now, paidFor: nil, calendar: cal(india)).status, .dueToday)
        for zone in [london, newYork] {
            let there = at(zone, 1, 11, 4)
            XCTAssertEqual(rule(first, zone).current(now: there, paidFor: nil, calendar: cal(zone)).status, .dueToday)
            let paid = DayZone.here(first, from: india.identifier, to: zone), after = rule(first, zone).current(now: there, paidFor: paid, calendar: cal(zone))
            XCTAssertEqual(after.status, .paid)
            XCTAssertEqual(after.due, at(zone, 1, 11))
        }
    }

    /// Bills from before a zone was kept, paid for days that began at midnight in India.
    func testAnOldBillKeepsItsDay() {
        let paid = [at(india, 1, 5), at(india, 1, 31), at(india, 2, 28)]
        for day in paid { XCTAssertEqual(DayZone.here(day, from: DayZone.remembered(before: day), to: india), day) }
        XCTAssertTrue(DayZone.fits(doses: [], days: paid, in: india))
        XCTAssertFalse(DayZone.fits(doses: [], days: paid, in: newYork))
        DayZone.remember(india.identifier, now: at(india, 3, 1))
        for day in paid { XCTAssertEqual(DayZone.here(day, from: DayZone.remembered(before: day), to: india), day, "nothing changes at home") }
        XCTAssertEqual(DayZone.here(paid[1], from: DayZone.remembered(before: paid[1]), to: newYork), at(newYork, 1, 31))
    }

    // MARK: Beside the records

    func testTheStockKnowsItsDosesElsewhere() {
        let stock = DoseStock(left: 9, counted: [DoseStock.slot(at(india, 1, 11, 9)): 1])
        let here = stock.renamed { DayZone.here($0, from: india.identifier, to: london) }
        let taken = at(london, 1, 11, 9)
        XCTAssertEqual(here.settled([taken: DoseRecords(marks: [DoseMark(takenAt: taken, loggedAt: taken)])], units: 1, since: at(london, 1, 1)).left, 9, "not taken off again")
        XCTAssertEqual(here.settled([taken: DoseRecords(undos: [taken])], units: 1, since: at(london, 1, 1)).left, 10)
        XCTAssertEqual(here.renamed { DayZone.there($0, in: india.identifier, from: london) }, stock)
        XCTAssertNil(DoseStock(left: 3).renamed { $0 }.saved)
    }

    /// The medicine is London's, and 1:30 wasn't there that night: noted as 2:30, the dose came off the stock once more
    /// every time the app looked.
    func testANoteOfATimeTheClockSkipped() {
        for (id, m, d, minutes) in [("Europe/London", 3, 28, 90), ("Europe/London", 3, 28, 60), ("Australia/Lord_Howe", 10, 3, 120), ("America/New_York", 3, 14, 150), ("America/Santiago", 9, 5, 0), ("Europe/London", 3, 28, 150), ("Europe/London", 10, 31, 90), ("Europe/London", 1, 11, 90)] {
            let slot = at(india, m, d, minutes / 60, minutes % 60), zone = TimeZone(identifier: id)!
            let note = DayZone.noted(slot, in: id, from: india)
            XCTAssertEqual(DayZone.readNote(note, zone: id, made: nil, to: india), slot, "\(id) \(m)-\(d) \(minutes)")
            // There it is the time the dose has there.
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = zone
            XCTAssertEqual(DayZone.readNote(note, zone: id, made: nil, to: zone), DayZone.here(slot, from: india.identifier, to: zone), "\(id) \(m)-\(d) \(minutes)")
        }
        // Another dose at the time it became is still another one.
        let half = DayZone.noted(at(india, 3, 28, 1, 30), in: london.identifier, from: india), later = DayZone.noted(at(india, 3, 28, 2, 30), in: london.identifier, from: india)
        XCTAssertNotEqual(half, later)
    }

    func testAWidgetFromBeforeTheTrip() throws {
        var s = WidgetSnapshot(made: at(india, 1, 11, 10))
        s.doses = [.init(medID: UUID(), name: "A", amount: "", time: at(india, 1, 11, 9), taken: true), .init(medID: UUID(), name: "B", amount: "", time: at(india, 1, 11, 21))]
        XCTAssertEqual(s.here(london), s, "from an older version: as it is")
        s.dues = [.init(id: UUID(), name: "Card", symbol: "", due: at(india, 1, 11), paid: true, nextDue: at(india, 2, 11))]
        s.zone = india.identifier
        let here = s.here(london)
        XCTAssertEqual(here.doses.map(\.time), [at(london, 1, 11, 9), at(london, 1, 11, 21)])
        XCTAssertEqual(here.dues[0].due, at(london, 1, 11))
        XCTAssertEqual(here.dues[0].nextDue, at(london, 2, 11))
        XCTAssertEqual(here.zone, london.identifier)
        XCTAssertEqual(s.here(india), s)
    }

    func testACardFromBeforeTheTrip() {
        let nine = at(india, 1, 11, 9), said = at(india, 1, 11, 10), med = UUID()
        var row = SayRow.ask("meds", "Aspirin", "Took the \(SayText.mark(nine, .dose))? Said \(SayText.mark(said, .moment))",
                             [.init(title: "Yes", action: .dose(med: med, time: nine, at: said, .take), detail: SayText.mark(nine, .dose))])
        row.ref = .dose(med: med, time: nine, .take, wasTaken: nil, wasSkipped: false)
        var card = Saying(text: "took aspirin", at: said, rows: [row])
        XCTAssertEqual(card.here(london), card)
        card.zone = india.identifier
        let new = at(london, 1, 11, 9), r = card.here(london).rows[0]
        XCTAssertEqual(r.choices[0].action, .dose(med: med, time: new, at: said, .take), "the moment you took it is that moment")
        XCTAssertEqual(r.ref, .dose(med: med, time: new, .take, wasTaken: nil, wasSkipped: false))
        XCTAssertEqual(r.question, "Took the \(SayText.mark(new, .dose))? Said \(SayText.mark(said, .moment))")
        XCTAssertEqual(r.choices[0].detail, SayText.mark(new, .dose))
        let due = at(india, 1, 11), id = UUID()
        card.rows = [.sure("dues", "Card", "Paid · due \(SayText.mark(due, .day))", .bill(id: id, due: due, paidAt: said))]
        let bill = card.here(london).rows[0]
        XCTAssertEqual(bill.action, .bill(id: id, due: at(london, 1, 11), paidAt: said))
        XCTAssertEqual(bill.detail, "Paid · due \(SayText.mark(at(london, 1, 11), .day))")
        XCTAssertEqual(SayText.moved("no marks ⟨", bill: true) { $0 }, "no marks ⟨")
    }
}
