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

    func testALateAnswerNeverMovesAMealYouMoved() {
        let at = at(24, 13)
        XCTAssertTrue(MealLogic.mayMove(slot: .lunch, date: at, loggedSlot: .lunch, loggedDate: at))
        XCTAssertFalse(MealLogic.mayMove(slot: .snack, date: at, loggedSlot: .lunch, loggedDate: at))
        XCTAssertFalse(MealLogic.mayMove(slot: .lunch, date: at.addingTimeInterval(-3600), loggedSlot: .lunch, loggedDate: at))
        XCTAssertFalse(MealLogic.mayMove(slot: .lunch, date: at, loggedSlot: nil, loggedDate: nil), "waiting since an older version")
    }

    func testAMealNamedLaterIsNeverInTheFuture() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        func at(_ h: Int, _ m: Int = 0, day: Int = 24) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))! }
        func adopted(_ s: MealSlot, _ date: Date, created: Date) -> Date { MealLogic.adoptedTime(slot: s, date: date, created: created, calendar: cal) }
        XCTAssertEqual(adopted(.dinner, at(9), created: at(9)), at(9))
        XCTAssertEqual(adopted(.breakfast, at(14), created: at(14)), at(MealSlot.breakfast.hour))
        XCTAssertEqual(adopted(.dinner, at(21, 15), created: at(21, 15)), at(21, 15))
        XCTAssertEqual(adopted(.lunch, at(9), created: at(14)), at(14), "added from Breakfast at two, but it was lunch")
        XCTAssertEqual(adopted(.dinner, at(9, day: 23), created: at(14)), at(20, day: 23), "yesterday's dinner stays yesterday evening")
        XCTAssertEqual(adopted(.dinner, at(8, day: 24), created: at(23, day: 23)), at(8, day: 24))
    }

    func testAMealAheadOfItsUsualHour() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        func at(_ h: Int, _ m: Int = 0, day: Int = 24) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))! }
        func intent(_ s: MealSlot, _ day: Date, _ now: Date) -> [Bool] {
            let i = MealLogic.intent(slot: s, day: day, now: now, calendar: cal)
            return [i.planned, i.unsure]
        }
        XCTAssertEqual(intent(.dinner, at(0), at(18, 30)), [false, true], "dinner early: had it, but you can say otherwise")
        XCTAssertEqual(intent(.lunch, at(0), at(10, 45)), [false, true])
        XCTAssertEqual(intent(.dinner, at(0), at(12)), [true, true])
        XCTAssertEqual(intent(.lunch, at(0), at(13, 20)), [false, false])
        XCTAssertEqual(intent(.breakfast, at(0), at(18)), [false, false])
        XCTAssertEqual(intent(.breakfast, at(0, day: 25), at(23)), [true, false], "tomorrow is always a plan")
    }

    func testSlotFollowsTheClock() {
        XCTAssertEqual(MealSlot.at(at(22, 8), calendar: cal), .breakfast)
        XCTAssertEqual(MealSlot.at(at(22, 13), calendar: cal), .lunch)
        XCTAssertEqual(MealSlot.at(at(22, 17), calendar: cal), .snack)
        XCTAssertEqual(MealSlot.at(at(22, 1), calendar: cal), .dinner)
    }

    func testElevenToTwelveIsBreakfastWhenTodayHasNone() {
        XCTAssertEqual(MealSlot.at(at(22, 11, 0), hasBreakfast: false, calendar: cal), .breakfast)
        XCTAssertEqual(MealSlot.at(at(22, 11, 45), hasBreakfast: false, calendar: cal), .breakfast)
        XCTAssertEqual(MealSlot.at(at(22, 11, 45), hasBreakfast: true, calendar: cal), .lunch)
        XCTAssertEqual(MealSlot.at(at(22, 12, 0), hasBreakfast: false, calendar: cal), .lunch)

        let today = at(22, 0)
        XCTAssertEqual(MealLogic.defaultSlot(day: today, meals: [], now: at(22, 11, 30), calendar: cal), .breakfast)
        XCTAssertEqual(
            MealLogic.defaultSlot(day: today, meals: [meal("Poha", 22, .breakfast)], now: at(22, 11, 30), calendar: cal),
            .lunch
        )
        XCTAssertEqual(MealLogic.defaultSlot(day: at(23, 0), meals: [], now: at(22, 11, 30), calendar: cal), .dinner)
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

    func testAWeekPlannedOnASundayReachesTheNext() {
        // 27 December 2026 is a Sunday.
        XCTAssertEqual(MealLogic.days(7, from: at(20, 19), calendar: cal).last, at(27, 0))
        XCTAssertEqual(MealLogic.days(7, from: at(20, 19), calendar: cal).count, 8)
        XCTAssertEqual(MealLogic.days(14, from: at(13, 0), calendar: cal).last, at(27, 0))
        XCTAssertEqual(MealLogic.days(7, from: at(21, 9), calendar: cal).last, at(27, 0), "from Monday it did already")
        XCTAssertEqual(MealLogic.days(3, from: at(20, 9), calendar: cal).count, 3)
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

    func testRecipeAndShoppingPluralizeCountableUnits() {
        let twoCups = RecipeIngredient(name: "oats", quantity: 2, unit: "cup", note: "")
        let oneCup = RecipeIngredient(name: "oats", quantity: 1, unit: "cup", note: "")
        let halfCup = RecipeIngredient(name: "milk", quantity: 0.5, unit: "cup", note: "")
        XCTAssertEqual(RecipeLogic.amount(twoCups, base: 2, servings: 2), "2 cups")
        XCTAssertEqual(RecipeLogic.amount(oneCup, base: 2, servings: 2), "1 cup")
        XCTAssertEqual(RecipeLogic.amount(halfCup, base: 2, servings: 2), "½ cup")

        let id = UUID()
        let recipe = MealLogic.RecipeInfo(id: id, servings: 2, ingredients: [
            .init(name: "coriander", quantity: 1, unit: "bunch", note: ""),
        ])
        var planned = meal("Sabzi", 23, .dinner, eaten: false)
        planned.recipeID = id
        planned.servings = 6
        let lines = MealLogic.shopping([planned], recipes: [recipe], stock: [], listed: [])
        XCTAssertEqual(lines.first?.amount, "3 bunches")
    }

    func testTimesReadAsPeopleSayThem() {
        XCTAssertEqual(RecipeLogic.duration(35), "35 min")
        XCTAssertEqual(RecipeLogic.duration(60), "1 h")
        XCTAssertEqual(RecipeLogic.duration(95), "1 h 35 min")
        XCTAssertEqual(RecipeLogic.duration(nil), "")
        XCTAssertEqual(RecipeLogic.duration(0), "")
        XCTAssertEqual(RecipeLogic.active(40, of: 95), "40 min of it hands-on")
        XCTAssertEqual(RecipeLogic.active(95, of: 95), "", "all of it says nothing")
        XCTAssertEqual(MealLogic.line(minutes: 30, MealNutrition(kcal: 480)), "30 min · about 480 kcal")
        XCTAssertEqual(MealLogic.line(minutes: nil, MealNutrition()), "")
    }

    func testTheKitchenKeepsItsOrderAndWhatALaterVersionAdds() {
        XCTAssertEqual(Kitchen.sorted(["Instant Pot", "Gas stove", "Solar cooker"]), ["Gas stove", "Instant Pot", "Solar cooker"])
        XCTAssertEqual(Set(Kitchen.choices.map(\.name)).count, Kitchen.choices.count)
        XCTAssertEqual(Kitchen.line(["Gas stove", "Instant Pot"], notes: "small oven"), "Gas stove, Instant Pot")
        XCTAssertEqual(Kitchen.line([], notes: "small oven"), "small oven")
    }

    func testAnAnswerWithoutTimesIsStillRead() throws {
        let old = #"{"summary":"s","picks":[{"title":"Dosa","why":"w","kcal":null,"protein_g":null,"recipe_id":"","caution":""}],"unreadable":false}"#
        XCTAssertNil(try JSONDecoder().decode(ServerAPI.MealChoice.self, from: Data(old.utf8)).picks[0].minutes)
        let new = #"{"title":"Dal","servings":2,"minutes":95,"active_minutes":40,"ahead":"Soak it.","ingredients":[],"steps":[],"tips":["Salt last."],"unreadable":false}"#
        let r = try JSONDecoder().decode(ServerAPI.RecipeScan.self, from: Data(new.utf8))
        XCTAssertEqual(r.active_minutes, 40)
        for (said, read) in [("22.5", 23), ("\"25\"", 25), ("null", nil), ("0", nil), ("9000", nil), ("\"soon\"", nil)] as [(String, Int?)] {
            let odd = new.replacingOccurrences(of: "\"minutes\":95", with: "\"minutes\":\(said)")
            XCTAssertEqual(try JSONDecoder().decode(ServerAPI.RecipeScan.self, from: Data(odd.utf8)).minutes, read, said)
        }
        XCTAssertEqual(RecipeLogic.notes("By Claude.", tips: r.tips), "By Claude.\n• Salt last.")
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
        XCTAssertEqual(AskLogic.shown("Paid ₹118450, usually ₹950", locale: en), "Paid ₹1,18,450, usually ₹950")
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

    func testProteinBreakdownShowsMealsFoodsAndAdjustments() {
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let breakfast = MealParts(
            facts: MealFacts(date: day, slot: .breakfast, title: "Poha and chai", nutrition: MealNutrition(kcal: 400, protein: 12)),
            items: [MealItem(name: "Poha", amount: "1 plate", kcal: 310, protein: 7), MealItem(name: "Chai", kcal: 90, protein: 2.5)])
        let lunch = MealParts(facts: MealFacts(date: day, slot: .lunch, title: "Dal rice", nutrition: MealNutrition(kcal: 600, protein: 20)), items: [])
        let snack = MealParts(facts: MealFacts(date: day, slot: .snack, title: "Biscuits", nutrition: MealNutrition()), items: [])
        let dinner = MealParts(facts: MealFacts(date: day, slot: .dinner, title: "Paneer wrap", eaten: false, nutrition: MealNutrition(protein: 23)), items: [])
        let b = MealLogic.breakdown(.protein, meals: [dinner, lunch, snack, breakfast], title: "Protein today")
        // Eaten meals only, in meal order; the planned dinner is left out of the total.
        XCTAssertEqual(b.total, "32 g")
        XCTAssertEqual(b.sections.map(\.title), ["Breakfast · Poha and chai", "Lunch · Dal rice", "Snack · Biscuits"])
        // Foods biggest first, then the gap between the foods (9.5) and the meal's 12 g.
        let rows = b.sections[0].rows
        XCTAssertEqual(rows.map(\.title), ["Poha", "Chai", "Adjusted by you"])
        XCTAssertTrue(rows[2].isAdjustment)
        XCTAssertEqual(rows[2].value ?? 0, 2.5, accuracy: 0.001)
        // A meal without foods is one row; one without an estimate says so.
        XCTAssertEqual(b.sections[1].rows.map(\.title), ["Dal rice"])
        XCTAssertTrue(b.sections[2].detail.hasPrefix("No estimate"))
        XCTAssertTrue(b.notes.contains("1 planned meal isn't counted until marked eaten."))
        XCTAssertTrue(b.notes.contains("1 meal has no estimate, so the real total is higher."))
        // Shares compare against the biggest real part, never an adjustment.
        XCTAssertEqual(b.largest, 20)
    }

    func testAverageBreakdownListsCountedDays() {
        let d0 = Date(timeIntervalSince1970: 1_800_000_000)
        let days = [MealLogic.DayTotal(day: d0, nutrition: MealNutrition(kcal: 1800), meals: 3),
                    MealLogic.DayTotal(day: d0.addingTimeInterval(86400), nutrition: MealNutrition(kcal: 2200), meals: 2),
                    MealLogic.DayTotal(day: d0.addingTimeInterval(2 * 86400), nutrition: MealNutrition(kcal: 300), meals: 1)]
        let b = MealLogic.averageBreakdown(.kcal, days: days, period: 30)
        XCTAssertEqual(b.total, "2000 kcal")
        XCTAssertEqual(b.sections[0].rows.count, 2)
        XCTAssertTrue(b.notes.contains("1 day with only one meal logged is left out."))
    }

    func testHealthPlanSavesChangesAndRemovesGoneMeals() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let dosa = MealFacts(date: now.addingTimeInterval(-3600), slot: .breakfast, title: "Dosa", nutrition: MealNutrition(kcal: 400, protein: 9))
        let planned = MealFacts(date: now.addingTimeInterval(-60), slot: .lunch, title: "Dal", eaten: false, nutrition: MealNutrition(kcal: 500))
        let unknown = MealFacts(date: now.addingTimeInterval(-120), slot: .snack, title: "Biscuits")
        let later = MealFacts(date: now.addingTimeInterval(7200), slot: .dinner, title: "Wrap", nutrition: MealNutrition(kcal: 480))
        // First pass: only the eaten meal with numbers, up to now.
        var plan = MealLogic.healthPlan([dosa, planned, unknown, later], sent: [:], now: now)
        XCTAssertEqual(plan.save.map(\.title), ["Dosa"])
        XCTAssertTrue(plan.remove.isEmpty)
        // Nothing changed: nothing to do.
        var sent = [dosa.id.uuidString: MealLogic.healthFingerprint(dosa)]
        plan = MealLogic.healthPlan([dosa], sent: sent, now: now)
        XCTAssertTrue(plan.save.isEmpty)
        // Edited protein: saved again.
        var edited = dosa
        edited.nutrition.protein = 12
        XCTAssertEqual(MealLogic.healthPlan([edited], sent: sent, now: now).save.count, 1)
        // Deleted, or un-ticked: removed from Health.
        XCTAssertEqual(MealLogic.healthPlan([], sent: sent, now: now).remove, [dosa.id.uuidString])
        var unticked = dosa
        unticked.eaten = false
        sent[dosa.id.uuidString] = MealLogic.healthFingerprint(dosa)
        XCTAssertEqual(MealLogic.healthPlan([unticked], sent: sent, now: now).remove, [dosa.id.uuidString])
    }
}
