import XCTest
@testable import Ironloop

final class MealTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        c.firstWeekday = 2
        return c
    }()

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func meal(_ title: String, _ day: Int, _ slot: MealSlot, eaten: Bool = true, kcal: Double? = nil, protein: Double? = nil) -> MealFacts {
        MealFacts(date: at(day, slot.hour), slot: slot, title: title, eaten: eaten, nutrition: MealNutrition(kcal: kcal, protein: protein))
    }

    func testSlotFollowsTheClock() {
        XCTAssertEqual(MealSlot.at(at(22, 8), calendar: cal), .breakfast)
        XCTAssertEqual(MealSlot.at(at(22, 13), calendar: cal), .lunch)
        XCTAssertEqual(MealSlot.at(at(22, 17), calendar: cal), .snack)
        XCTAssertEqual(MealSlot.at(at(22, 1), calendar: cal), .dinner)
    }

    func testTotalsCountOnlyWhatWasEatenAndKeepUnknownsUnknown() {
        let t = MealLogic.totals([meal("Poha", 22, .breakfast, kcal: 300), meal("Dal", 22, .lunch, kcal: 500, protein: 20),
                                  meal("Pasta", 22, .dinner, eaten: false, kcal: 700)])
        XCTAssertEqual(t.kcal, 800)
        XCTAssertEqual(t.protein, 20)
        XCTAssertNil(MealLogic.totals([meal("Tea", 22, .snack)]).kcal)
    }

    func testLoggingNowKeepsTheTimeButOtherDaysUseTheUsualOne() {
        let now = at(22, 13, 40)
        XCTAssertEqual(MealLogic.time(slot: .lunch, day: now, now: now, calendar: cal), now)
        XCTAssertEqual(MealLogic.time(slot: .dinner, day: at(23, 0), now: now, calendar: cal), at(23, 20))
        // "Dosa for breakfast", said in the afternoon, was this morning.
        XCTAssertEqual(MealLogic.time(slot: .breakfast, day: now, now: now, calendar: cal), at(22, 9))
        XCTAssertEqual(MealLogic.time(slot: .breakfast, day: at(24, 18), now: now, calendar: cal), at(24, 9))
        XCTAssertFalse(MealLogic.isAfterToday(at(22, 23), now: now, calendar: cal))
        XCTAssertTrue(MealLogic.isAfterToday(at(23, 0), now: now, calendar: cal))
    }

    func testWeekHasSevenDaysFromMonday() {
        let w = MealLogic.week(of: at(22, 15), calendar: cal)
        XCTAssertEqual(w.count, 7)
        XCTAssertEqual(w.first, at(21, 0))
    }

    func testRepeatsPreferOftenAndRecentAndMergeSpellings() {
        let meals = [meal("Masala Dosa", 20, .breakfast), meal("masala dosa!", 14, .breakfast), meal("Poha", 21, .breakfast),
                     meal("Dal rice", 21, .lunch), meal("Idli", 24, .breakfast, eaten: false)]
        let r = MealLogic.repeats(meals, slot: .breakfast, now: at(22, 9))
        XCTAssertEqual(r.map(\.latest.title), ["Masala Dosa", "Poha"])
        XCTAssertEqual(r.first?.count, 2)
    }

    func testDailySkipsDaysWithNothingLogged() {
        let d = MealLogic.daily([meal("A", 20, .lunch, kcal: 400), meal("B", 20, .dinner, kcal: 600), meal("C", 22, .breakfast, kcal: 100)],
                                days: 7, now: at(22, 10), calendar: cal)
        XCTAssertEqual(d.map(\.nutrition.kcal), [1000, 100])
        // One small breakfast so far isn't a full day.
        XCTAssertEqual(MealLogic.average(d, \.kcal), 1000)
    }

    func testEmptyPlacesSkipThePastAndWhatIsPlanned() {
        let places = MealLogic.empty(days: [at(22, 0), at(23, 0)], slots: [.lunch, .dinner],
                                     meals: [meal("Pasta", 23, .dinner, eaten: false)], now: at(22, 15), calendar: cal)
        XCTAssertEqual(places, [.init(day: at(22, 0), slot: .dinner), .init(day: at(23, 0), slot: .lunch)])
    }

    func testShoppingScalesCombinesAndSkipsWhatYouHave() {
        let dal = UUID()
        let recipe = MealLogic.RecipeInfo(id: dal, servings: 2, ingredients: [
            .init(name: "toor dal", quantity: 1, unit: "cup", note: ""), .init(name: "tomatoes", quantity: 2, unit: "", note: ""),
            .init(name: "salt", quantity: nil, unit: "", note: ""), .init(name: "ghee", quantity: 1, unit: "tbsp", note: "")])
        var a = meal("Dal tadka", 23, .dinner, eaten: false)
        a.recipeID = dal
        a.servings = 4
        var b = meal("Omelette", 24, .breakfast, eaten: false)
        b.ingredients = [.init(name: "Tomato", quantity: 1, unit: "pcs"), .init(name: "Eggs", quantity: 4)]
        var eaten = meal("Dal tadka", 21, .dinner)
        eaten.recipeID = dal
        let lines = MealLogic.shopping([a, b, eaten], recipes: [recipe], stock: ["Toor dal 1 kg"], listed: ["Buy Eggs"])
        XCTAssertEqual(lines.map(\.name), ["tomatoes", "ghee"])
        XCTAssertEqual(lines.first?.amount, "5")
        XCTAssertEqual(lines.first?.meals, ["Dal tadka", "Omelette"])
        XCTAssertEqual(lines.last?.amount, "2 tbsp")
        XCTAssertEqual(lines.map(\.entry), ["tomatoes (5)", "ghee"])
        // What was added is recognised next time.
        XCTAssertTrue(MealLogic.shopping([a, b], recipes: [recipe], stock: ["Toor dal"], listed: ["Buy tomatoes (5)", "Buy ghee", "Buy eggs"]).isEmpty)
    }

    func testTile() {
        XCTAssertEqual(MealLogic.tile([], now: at(22, 10), calendar: cal), "Log what you eat")
        XCTAssertEqual(MealLogic.tile([meal("Poha", 22, .breakfast, kcal: 310.4)], now: at(22, 10), calendar: cal), "1 meal today · 310 kcal")
        XCTAssertEqual(MealLogic.tile([meal("Poha", 22, .breakfast), meal("Rajma", 22, .lunch, eaten: false)], now: at(22, 10), calendar: cal), "Lunch: Rajma")
        // A plan from hours ago isn't "next" any more.
        XCTAssertEqual(MealLogic.tile([meal("Rajma", 22, .lunch, eaten: false)], now: at(22, 18), calendar: cal), "Nothing logged today")
    }

    func testShownTextHasReadableDates() {
        let en = Locale(identifier: "en_GB")
        XCTAssertEqual(AskLogic.shown("Bill A, next due 2026-12-25, monthly", locale: en), "Bill A, next due 25 Dec 2026, monthly")
        XCTAssertEqual(AskLogic.shown("Took X (due 2026-12-20T09:00)", locale: en), "Took X (due 20 Dec 2026, 09:00)")
        XCTAssertEqual(AskLogic.shown("Room 2026-99-99", locale: en), "Room 2026-99-99")
    }

    func testSearchMatchesWordStartsAndSkipsQuestionWords() {
        let e = [AskEntry(id: "old", area: "meds", date: at(1, 9), text: "Took Vitamin D3"), AskEntry(id: "new", area: "meds", date: at(20, 9), text: "Took Vitamin D3"),
                 AskEntry(id: "set", area: "meds", date: nil, text: "Medicine Vitamin D3, every day"), AskEntry(id: "v", area: "vault", date: nil, text: "Vitamin"),
                 AskEntry(id: "x", area: "meals", date: at(20, 9), text: "Ate lunch: Dal")]
        XCTAssertEqual(AskLogic.search("when did I vit d", in: e).map(\.id), ["set", "new", "old"])
        XCTAssertEqual(AskLogic.search("dál", in: e).map(\.id), ["x"])
        XCTAssertEqual(AskLogic.search("what's dal", in: e).map(\.id), ["x"])
        XCTAssertTrue(AskLogic.search("when", in: e).isEmpty)
        XCTAssertTrue(AskLogic.search("itamin", in: e).isEmpty)
    }

    func testAskNeverSendsTheVaultAndSharesRoom() {
        let now = at(22, 12)
        var e = [AskEntry(id: "v", area: "Vault", date: nil, text: "secret"), AskEntry(id: "m", area: "meds", date: nil, text: "Vitamin D daily")]
        for i in 0..<200 { e.append(AskEntry(id: "g\(i)", area: "gym", date: now.addingTimeInterval(Double(-i) * 86400), text: String(repeating: "x", count: 100))) }
        e.append(AskEntry(id: "d", area: "dues", date: now.addingTimeInterval(86400), text: "Card A"))
        let sent = AskLogic.fit(e, maxBytes: 2_000, now: now)
        XCTAssertFalse(sent.contains { $0.id == "v" })
        XCTAssertTrue(sent.contains { $0.id == "m" } && sent.contains { $0.id == "d" })
        XCTAssertEqual(sent.filter { $0.area == "gym" }.first?.id, "g0")
        let c = AskLogic.coverage(all: e, sent: sent, areas: ["gym", "dues", "habits", "vault"]) { _ in "DATE" }
        XCTAssertEqual(c["gym"], "only since DATE; older entries exist but were not sent")
        XCTAssertEqual(c["dues"], "everything logged")
        XCTAssertEqual(c["habits"], "nothing logged")
        XCTAssertNil(c["vault"])
    }
}
