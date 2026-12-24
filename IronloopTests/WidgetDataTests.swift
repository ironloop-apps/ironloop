import XCTest
@testable import Ironloop

final class WidgetDataTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return c
    }()

    private func at(_ day: Int, _ h: Int, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))!
    }

    private func snapshot() -> WidgetSnapshot {
        let a = UUID(), b = UUID()
        var s = WidgetSnapshot(made: at(17, 8))
        s.hasMeds = true
        s.doses = [
            .init(medID: a, name: "A", amount: "", time: at(17, 9), taken: true),
            .init(medID: b, name: "B", amount: "", time: at(17, 13)),
            .init(medID: a, name: "A", amount: "", time: at(17, 21)),
            .init(medID: a, name: "A", amount: "", time: at(18, 9)),
        ]
        return s
    }

    func testMealsNextAndTick() {
        var s = WidgetSnapshot(made: at(17, 8))
        XCTAssertNil(s.mealsToday(at: at(17, 12), calendar: cal).next)
        let dinner = UUID()
        s.meals = .init(items: [
            .init(id: UUID(), slot: "Breakfast", title: "Poha", date: at(17, 9), eaten: true, kcal: 300),
            .init(id: UUID(), slot: "Lunch", title: "Rajma", date: at(17, 13), eaten: false, kcal: 500),
            .init(id: dinner, slot: "Dinner", title: "Dal", date: at(17, 20), eaten: false, kcal: 400),
            .init(id: UUID(), slot: "Lunch", title: "Wrap", date: at(18, 13), eaten: false),
        ])
        XCTAssertEqual(s.mealsToday(at: at(17, 14), calendar: cal).next?.title, "Rajma")
        XCTAssertEqual(s.mealsToday(at: at(17, 16), calendar: cal).next?.title, "Dal")
        XCTAssertEqual(s.mealsToday(at: at(17, 16), calendar: cal).kcal, 300)
        s.apply(.mealEaten(id: dinner), calendar: cal)
        let after = s.mealsToday(at: at(17, 21), calendar: cal)
        XCTAssertEqual(after.next?.title, "Wrap")
        XCTAssertTrue(after.nextIsTomorrow)
        XCTAssertEqual(after.kcal, 700)
    }

    func testMedsSummaryLateAndNext() {
        let s = snapshot()
        let noon = s.meds(at: at(17, 12, 50), calendar: cal)
        XCTAssertEqual(noon.total, 3)
        XCTAssertEqual(noon.taken, 1)
        XCTAssertEqual(noon.missed, 0)
        XCTAssertFalse(noon.overdue)
        XCTAssertEqual(noon.next?.name, "B")
        XCTAssertEqual(noon.pendingNow.map(\.name), ["B"], "due within half an hour counts as now")

        let later = s.meds(at: at(17, 14), calendar: cal)
        XCTAssertTrue(later.overdue, "over half an hour past and not taken")
        XCTAssertEqual(later.next?.name, "B", "a late dose comes before later ones")

        let evening = s.meds(at: at(17, 15), calendar: cal)
        XCTAssertEqual(evening.missed, 1, "two hours on, only you can say")
        XCTAssertTrue(evening.pendingNow.isEmpty)
        XCTAssertEqual(evening.next?.time, at(17, 21))
        XCTAssertEqual(s.meds(at: at(18, 0, 30), calendar: cal).pendingNow, [], "21:00 is long past")
    }

    func testAllTakenShowsTomorrowsFirst() {
        var s = snapshot()
        for i in s.doses.indices where cal.isDate(s.doses[i].time, inSameDayAs: at(17, 0)) { s.doses[i].taken = true }
        let m = s.meds(at: at(17, 22), calendar: cal)
        XCTAssertTrue(m.nextIsTomorrow)
        XCTAssertEqual(m.next?.time, at(18, 9))
        XCTAssertTrue(m.pendingNow.isEmpty)
    }

    func testTakeDueMarksOnlyDosesDueNow() {
        var s = snapshot()
        s.apply(.takeDue(at: at(17, 12, 45)), calendar: cal)
        XCTAssertTrue(s.doses[1].taken, "13:00 is within half an hour")
        XCTAssertFalse(s.doses[2].taken, "21:00 is not due yet")
        XCTAssertFalse(s.doses[3].taken, "tomorrow's dose stays")
    }

    func testTakeDueLeavesAMissedDoseAlone() {
        var s = snapshot()
        s.apply(.takeDue(at: at(17, 21)), calendar: cal)
        XCTAssertFalse(s.doses[1].taken, "13:00 was missed and stays missed")
        XCTAssertTrue(s.doses[2].taken)
        // A late-evening dose is still the one meant just after midnight.
        s.doses.append(.init(medID: UUID(), name: "C", amount: "", time: at(17, 23, 30)))
        XCTAssertEqual(s.meds(at: at(18, 0, 45), calendar: cal).pendingNow.map(\.name), ["C"])
        s.apply(.takeDue(at: at(18, 0, 45)), calendar: cal)
        XCTAssertTrue(s.doses[4].taken)
        XCTAssertFalse(s.doses[1].taken)
        XCTAssertFalse(s.doses[3].taken)
    }

    func testTakeOneDose() {
        var s = snapshot()
        let d = s.doses[2]
        s.apply(.takeDose(medID: d.medID, time: d.time, at: at(17, 20)), calendar: cal)
        XCTAssertTrue(s.doses[2].taken)
        XCTAssertFalse(s.doses[3].taken, "same medicine, other day")
    }

    func testHabitToggleAndSchedule() {
        var s = WidgetSnapshot()
        let id = UUID()
        // 17 Dec 2026 is a Thursday (weekday 5).
        s.habits = [.init(id: id, name: "Read", symbol: "book", weekdays: [], doneDays: []),
                    .init(id: UUID(), name: "Gym", symbol: "x", weekdays: [2, 4, 6], doneDays: [])]
        XCTAssertEqual(s.habitsToday(at: at(17, 10), calendar: cal).map(\.habit.name), ["Read"])
        s.apply(.habit(id: id, day: at(17, 10), done: true), calendar: cal)
        XCTAssertEqual(s.habitsToday(at: at(17, 23), calendar: cal).first?.done, true)
        XCTAssertEqual(s.habitsToday(at: at(18, 1), calendar: cal).first?.done, false, "a new day starts unticked")
        s.apply(.habit(id: id, day: at(17, 11), done: false), calendar: cal)
        XCTAssertEqual(s.habitsToday(at: at(17, 23), calendar: cal).first?.done, false)
    }

    func testItemDoneLeavesTheList() {
        var s = WidgetSnapshot()
        let keep = UUID(), drop = UUID()
        s.lists = [.init(key: "shopping", name: "Shopping", symbol: "cart", items: [.init(id: keep, text: "Milk"), .init(id: drop, text: "Eggs")])]
        s.apply(.itemDone(id: drop))
        XCTAssertEqual(s.lists[0].items.map(\.id), [keep])
        XCTAssertEqual(s.list("shopping")?.name, "Shopping")
        XCTAssertEqual(s.list(nil)?.key, "shopping", "no To-do list: the first list")
    }

    func testDuesAndCountdowns() {
        var s = WidgetSnapshot()
        s.dues = [.init(id: UUID(), name: "Later", symbol: "", due: at(25, 0), paid: false),
                  .init(id: UUID(), name: "Paid", symbol: "", due: at(18, 0), paid: true),
                  .init(id: UUID(), name: "Late", symbol: "", due: at(15, 0), paid: false)]
        XCTAssertEqual(s.openDues(at: at(17, 10), calendar: cal).map(\.due.name), ["Late", "Later"])
        XCTAssertEqual(s.openDues(at: at(17, 10), calendar: cal).first?.days, -2)

        s.countdowns = [.init(id: UUID(), title: "Birthday", symbol: "", date: cal.date(from: DateComponents(year: 1990, month: 12, day: 20))!, since: false, yearly: true),
                        .init(id: UUID(), title: "Past", symbol: "", date: at(1, 0), since: false, yearly: false),
                        .init(id: UUID(), title: "Quit", symbol: "", date: at(1, 0), since: true, yearly: false)]
        let up = s.upcomingCountdowns(at: at(17, 10), calendar: cal)
        XCTAssertEqual(up.map(\.item.title), ["Birthday"])
        XCTAssertEqual(up.first?.days, 3)
    }

    func testAutomaticDueMovesOnWithoutTheApp() {
        var s = WidgetSnapshot()
        s.dues = [.init(id: UUID(), name: "Music", symbol: "", due: at(20, 0), paid: false, nextDue: at(20, 0).addingTimeInterval(30 * 86400), autoPays: true),
                  .init(id: UUID(), name: "Once", symbol: "", due: at(20, 0), paid: false, autoPays: true)]
        XCTAssertEqual(s.openDues(at: at(20, 10), calendar: cal).count, 2)
        let later = s.openDues(at: at(21, 10), calendar: cal)
        XCTAssertEqual(later.map(\.due.name), ["Music"])
        XCTAssertEqual(later.first?.days, 29)
    }

    func testPaidDueOpensAgainWhenTheNextCycleStarts() {
        var s = WidgetSnapshot()
        s.dues = [.init(id: UUID(), name: "Card", symbol: "", due: at(20, 0), paid: true, nextDue: at(20, 0).addingTimeInterval(30 * 86400)),
                  .init(id: UUID(), name: "Once", symbol: "", due: at(20, 0), paid: true)]
        XCTAssertTrue(s.openDues(at: at(20, 10), calendar: cal).isEmpty, "still paid on its own day")
        let later = s.openDues(at: at(21, 1), calendar: cal)
        XCTAssertEqual(later.map(\.due.name), ["Card"], "a paid one-off stays paid")
        XCTAssertFalse(later[0].due.paid)
        XCTAssertEqual(later[0].due.due, at(20, 0).addingTimeInterval(30 * 86400))
    }

    func testOldSnapshotWithoutNewFieldsStillDecodes() throws {
        // A snapshot written before nextDue existed has no such key (nil is not encoded).
        var old = WidgetSnapshot(made: at(17, 8))
        old.dues = [.init(id: UUID(), name: "A", symbol: "x", due: at(20, 0), paid: true)]
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        let data = try e.encode(old)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("nextDue"))
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        let s = try d.decode(WidgetSnapshot.self, from: data)
        XCTAssertEqual(s.dues.count, 1)
        XCTAssertNil(s.dues[0].nextDue)
    }

    func testRefreshDates() {
        let s = snapshot()
        let now = at(17, 12)
        let dates = s.refreshDates(from: now, calendar: cal)
        XCTAssertEqual(dates.first, now)
        XCTAssertTrue(dates.contains(at(17, 13)))
        XCTAssertTrue(dates.contains(at(17, 13, 30).addingTimeInterval(1)), "redraw when it becomes late")
        XCTAssertTrue(dates.contains(at(18, 0)), "midnight")
        XCTAssertFalse(dates.contains(at(17, 9)), "taken doses don't need a redraw")
        XCTAssertTrue(dates.allSatisfy { $0 <= now.addingTimeInterval(24 * 3600) })
    }

    func testStoreRoundTripAndQueue() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("widget-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var s = snapshot()
        XCTAssertTrue(WidgetStore.write(s, in: dir))
        s.made = s.made.addingTimeInterval(60)
        XCTAssertFalse(WidgetStore.write(s, in: dir), "same content, new time: nothing to reload")
        XCTAssertEqual(WidgetStore.read(in: dir)?.doses.count, 4)

        let d = s.doses[1]
        WidgetStore.record(.takeDose(medID: d.medID, time: d.time, at: at(17, 13)), in: dir)
        XCTAssertEqual(WidgetStore.read(in: dir)?.doses[1].taken, true, "the widget shows the tap at once")
        XCTAssertEqual(WidgetStore.drain(in: dir).count, 1)
        XCTAssertTrue(WidgetStore.drain(in: dir).isEmpty)

        WidgetStore.requestOpen(URL(string: "ironloop://capture")!, in: dir)
        XCTAssertEqual(WidgetStore.takeOpenRequest(in: dir)?.absoluteString, "ironloop://capture")
        XCTAssertNil(WidgetStore.takeOpenRequest(in: dir))
    }

    func testGroupID() {
        XCTAssertEqual(WidgetStore.groupID(bundleID: "com.example.app"), "group.com.example.app")
        XCTAssertEqual(WidgetStore.groupID(bundleID: "com.example.app.widgets"), "group.com.example.app")
        XCTAssertNil(WidgetStore.groupID(bundleID: nil))
    }
}
