import XCTest
@testable import Ironloop

final class LabLogicTests: XCTestCase {
    func testFlagTrustsRangeThenPrintedFlag() {
        XCTAssertEqual(LabLogic.flag(value: 5.9, low: nil, high: 5.7, printed: ""), .high)
        XCTAssertEqual(LabLogic.flag(value: 18, low: 30, high: 100, printed: "normal"), .low)
        XCTAssertEqual(LabLogic.flag(value: 50, low: 30, high: 100, printed: "high"), .normal)
        XCTAssertEqual(LabLogic.flag(value: nil, low: nil, high: nil, printed: "high"), .high)
        XCTAssertEqual(LabLogic.flag(value: 3, low: nil, high: nil, printed: ""), LabFlag.none)
    }

    func testChangeAndRange() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let a = cal.date(from: DateComponents(year: 2026, month: 3, day: 5))!
        let b = cal.date(from: DateComponents(year: 2026, month: 11, day: 5))!
        let pts = [LabLogic.Point(date: b, value: 5.9), LabLogic.Point(date: a, value: 5.6)]
        XCTAssertTrue(LabLogic.change(pts, unit: "%")!.hasPrefix("Up 0.3 % since"))
        XCTAssertNil(LabLogic.change([pts[0]], unit: ""))
        XCTAssertEqual(LabLogic.range(low: 30, high: 100), "30–100")
        XCTAssertEqual(LabLogic.range(low: nil, high: 5.7), "under 5.7")
        XCTAssertEqual(LabLogic.band(low: nil, high: 100, values: [120, 90]), 0...100)
        XCTAssertNotNil(LabLogic.date("2026-11-05"))
        XCTAssertNil(LabLogic.date("Nov 2026"))
        XCTAssertTrue(LabLogic.sameKey("HbA1c", "hba1c"))
    }

    func testLongReportIsReadWholeAndJoined() {
        XCTAssertEqual(LabLogic.parts(Array(1...10)), [[1, 2, 3, 4], [5, 6, 7, 8], [9, 10]])
        func test(_ key: String, _ v: Double?, text: String = "", high: Double? = nil) -> ServerAPI.LabScan.Test {
            .init(name: key, key: key, value: v, text: text, unit: "", low: nil, high: high, flag: "", section: "")
        }
        func part(_ tests: [ServerAPI.LabScan.Test], lab: String = "", date: String? = nil, remarks: String? = nil, unreadable: Bool = false) -> ServerAPI.LabScan {
            .init(lab: lab, date: date, tests: tests, remarks: remarks, unreadable: unreadable)
        }
        let r = LabLogic.joined([
            part([], unreadable: true),
            part([test("LDL", 130), test("Blank", nil)], lab: "Lab", date: "2026-05-01"),
            part([test("ldl", 130, high: 100), test("LDL", 90), test("Protein", nil, text: "Nil")], remarks: " Mild rise. "),
        ])
        XCTAssertEqual(r?.tests.map(\.key), ["ldl", "LDL", "Protein"], "the repeat is dropped, a different value is kept")
        XCTAssertEqual(r?.tests.first?.high, 100)
        XCTAssertEqual(r?.lab, "Lab")
        XCTAssertEqual(r?.date, "2026-05-01")
        XCTAssertEqual(r?.remarks, "Mild rise.")
        XCTAssertNotNil(LabLogic.joined([part([], remarks: "No fracture seen.")]), "an X-ray has words only")
        XCTAssertNil(LabLogic.joined([part([]), part([], unreadable: true)]))
    }

    func testBodyReadingsFromAScan() {
        let r = BodyLogic.readings(weight: nil, systolic: 132, diastolic: 86, pulse: 71, glucose: nil, spo2: nil, temperature: nil)
        XCTAssertEqual(r.map(\.0), [.bloodPressure, .pulse])
        XCTAssertEqual(BodyLogic.display(.bloodPressure, value: 132, value2: 86), "132/86")
        XCTAssertEqual(BodyLogic.display(.weight, value: 73.14, value2: nil), "73.1")
        XCTAssertEqual(BodyLogic.status(.bloodPressure, value: 142, value2: 85), .high)
        XCTAssertEqual(BodyLogic.status(.spo2, value: 97), .normal)
    }

    func testBodyNudgesMatchKindPrecisionAndAvoidDrift() {
        XCTAssertEqual(BodyLogic.nudges(for: .weight), [-0.5, -0.1, 0.1, 0.5])
        XCTAssertEqual(BodyLogic.nudges(for: .temperature), [-0.5, -0.1, 0.1, 0.5])
        XCTAssertEqual(BodyLogic.nudges(for: .pulse), [-5, -1, 1, 5])
        XCTAssertEqual(BodyLogic.nudged(73.1, by: 0.1, kind: .weight), 73.2)
        XCTAssertEqual(BodyLogic.nudged(73.1, by: -0.5, kind: .weight), 72.6)
        XCTAssertEqual(BodyLogic.nudged(0.2, by: -0.5, kind: .weight), 0)
        XCTAssertEqual(BodyLogic.nudged(72, by: 5, kind: .pulse), 77)
    }
}

final class RecipeLogicTests: XCTestCase {
    func testScalingReadsLikeACook() {
        let rice = RecipeIngredient(name: "basmati rice", quantity: 1, unit: "cup", note: "")
        XCTAssertEqual(RecipeLogic.amount(rice, base: 2, servings: 3), "1½ cups")
        XCTAssertEqual(RecipeLogic.amount(rice, base: 4, servings: 1), "¼ cup")
        XCTAssertEqual(RecipeLogic.fraction(2.0), "2")
        XCTAssertEqual(RecipeLogic.fraction(0.34), "⅓")
        XCTAssertEqual(RecipeLogic.fraction(133.3), "133")
        XCTAssertEqual(RecipeLogic.amount(RecipeIngredient(name: "salt", quantity: nil, unit: "", note: "to taste"), base: 2, servings: 4), "")
    }

    func testCabinetMatching() {
        let stock = ["India Gate Basmati Rice 5 kg", "Toor dal", "Onions"]
        XCTAssertTrue(RecipeLogic.matches(ingredient: "basmati rice", item: stock[0]))
        XCTAssertTrue(RecipeLogic.matches(ingredient: "onion", item: "Onions"))
        XCTAssertTrue(RecipeLogic.matches(ingredient: "tomatoes", item: "Tomato"))
        XCTAssertTrue(RecipeLogic.matches(ingredient: "green chillies", item: "Green chilli"))
        XCTAssertTrue(RecipeLogic.matches(ingredient: "potato", item: "Potatoes 1 kg"))
        XCTAssertFalse(RecipeLogic.matches(ingredient: "tomato", item: "Potatoes"))
        XCTAssertFalse(RecipeLogic.matches(ingredient: "glass", item: "Gla"), "no stripping of -ss words")
        XCTAssertFalse(RecipeLogic.matches(ingredient: "brown rice", item: stock[0]))
        let ing = [RecipeIngredient(name: "basmati rice", quantity: 1, unit: "cup", note: ""),
                   RecipeIngredient(name: "water", quantity: 2, unit: "cup", note: ""),
                   RecipeIngredient(name: "ghee", quantity: 1, unit: "tbsp", note: "")]
        XCTAssertEqual(RecipeLogic.missing(ing, have: stock).map(\.name), ["ghee"])
        XCTAssertEqual(RecipeLogic.coverage(ing, have: stock), 2.0 / 3, accuracy: 0.001)
    }

    func testMoreUnitsSignsAndDecimalComma() {
        XCTAssertEqual(RecipeLogic.parse("2 slices bread"), RecipeIngredient(name: "bread", quantity: 2, unit: "slices", note: ""))
        XCTAssertEqual(RecipeLogic.parse("1 packet noodles").unit, "packet")
        // The vegetable, not a bottle of gourd; "1 bottle oil" is a bottle.
        XCTAssertEqual(RecipeLogic.parse("1 bottle gourd"), RecipeIngredient(name: "bottle gourd", quantity: 1, unit: "", note: ""))
        XCTAssertEqual(RecipeLogic.parse("2 bottles gourd").name, "bottles gourd")
        XCTAssertEqual(RecipeLogic.parse("1 bottle oil").unit, "bottle")
        XCTAssertEqual(RecipeLogic.parse("4 leaves basil").unit, "leaves")
        XCTAssertEqual(RecipeLogic.parse("½ cup milk"), RecipeIngredient(name: "milk", quantity: 0.5, unit: "cup", note: ""))
        XCTAssertEqual(RecipeLogic.parse("1½ cups flour").quantity, 1.5)
        XCTAssertEqual(RecipeLogic.parse("1 ¼ tsp salt").quantity, 1.25)
        XCTAssertEqual(RecipeLogic.parse("¾ tsp salt").quantity, 0.75)
        XCTAssertEqual(RecipeLogic.parse("⅓ cup sugar").quantity!, 1.0 / 3, accuracy: 0.0001)
        XCTAssertEqual(RecipeLogic.parse("⅔ cup sugar").quantity!, 2.0 / 3, accuracy: 0.0001)
        XCTAssertEqual(RecipeLogic.parse("1,5 cups sugar, sifted"), RecipeIngredient(name: "sugar", quantity: 1.5, unit: "cups", note: "sifted"))
        XCTAssertEqual(RecipeLogic.parse("2 cups rice, washed").note, "washed")
    }

    func testTypedLines() {
        let a = RecipeLogic.parse("1 1/2 cups basmati rice, washed")
        XCTAssertEqual(a, RecipeIngredient(name: "basmati rice", quantity: 1.5, unit: "cups", note: "washed"))
        XCTAssertEqual(RecipeLogic.parse("2 onions").name, "onions")
        XCTAssertEqual(RecipeLogic.parse("2 onions").unit, "")
        XCTAssertEqual(RecipeLogic.parse("Salt to taste").quantity, nil)
        XCTAssertEqual(RecipeLogic.line(a), "1.5 cups basmati rice, washed")
        XCTAssertEqual(RecipeLogic.minutes(in: "Simmer for 10-12 minutes"), 10)
        XCTAssertEqual(RecipeLogic.minutes(in: "Stir well"), nil)
        XCTAssertTrue(RecipeLogic.isLink(" https://example.com/dal "))
        XCTAssertFalse(RecipeLogic.isLink("dal tadka"))
    }

    func testStepIngredientsMatchStepText() {
        let dal = [
            RecipeIngredient(name: "toor dal", quantity: 1, unit: "cup", note: "washed"),
            RecipeIngredient(name: "water", quantity: 3, unit: "cup", note: ""),
            RecipeIngredient(name: "turmeric powder", quantity: 0.5, unit: "tsp", note: ""),
            RecipeIngredient(name: "salt", quantity: nil, unit: "", note: "to taste"),
            RecipeIngredient(name: "ghee", quantity: 1, unit: "tbsp", note: ""),
            RecipeIngredient(name: "cumin seeds", quantity: 1, unit: "tsp", note: ""),
        ]
        XCTAssertEqual(
            RecipeLogic.ingredients(for: "Pressure cook the dal with water, turmeric and salt for 12 minutes.", in: dal).map(\.name),
            ["toor dal", "water", "turmeric powder", "salt"]
        )
        XCTAssertEqual(
            RecipeLogic.ingredients(for: "Heat ghee in a small pan and add the cumin seeds until they splutter.", in: dal).map(\.name),
            ["ghee", "cumin seeds"]
        )
        XCTAssertEqual(RecipeLogic.ingredients(for: "Stir and serve hot.", in: dal), [])
        let steps = ["Pressure cook the dal with water and salt.", "Heat ghee and add the cumin seeds.", "Pour the tadka over the dal."]
        XCTAssertEqual(RecipeLogic.ingredients(forStep: 0, of: steps, in: dal).map(\.name), ["toor dal", "water", "salt"])
        XCTAssertEqual(RecipeLogic.ingredients(forStep: 2, of: steps, in: dal), [], "the dal is in the pot already")
        XCTAssertEqual(RecipeLogic.ingredients(forStep: 3, of: steps, in: dal), [])

        let rice = [
            RecipeIngredient(name: "basmati rice", quantity: 1, unit: "cup", note: ""),
            RecipeIngredient(name: "water", quantity: 2, unit: "cup", note: ""),
            RecipeIngredient(name: "salt", quantity: nil, unit: "", note: ""),
        ]
        XCTAssertEqual(
            RecipeLogic.ingredients(for: "Boil the rice in salted water until done.", in: rice).map(\.name),
            ["basmati rice", "water", "salt"]
        )

        let twoDals = [
            RecipeIngredient(name: "toor dal", quantity: 1, unit: "cup", note: ""),
            RecipeIngredient(name: "chana dal", quantity: 0.5, unit: "cup", note: ""),
        ]
        XCTAssertEqual(
            RecipeLogic.ingredients(for: "Soak the toor dal for 20 minutes.", in: twoDals).map(\.name),
            ["toor dal"]
        )
    }
}

final class CookTimerLogicTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testMultipleStepTimersUpsertCancelAndNotify() {
        let recipeID = UUID()
        let t1 = CookStepTimer(recipeID: recipeID, recipeTitle: "Dal tadka", stepIndex: 0, minutes: 12, ends: now.addingTimeInterval(720))
        let t2 = CookStepTimer(recipeID: recipeID, recipeTitle: "Dal tadka", stepIndex: 2, minutes: 5, ends: now.addingTimeInterval(300))
        let expired = CookStepTimer(recipeID: recipeID, recipeTitle: "Dal tadka", stepIndex: 3, minutes: 1, ends: now.addingTimeInterval(-10))

        var list = CookTimerLogic.upsert(t1, in: [])
        list = CookTimerLogic.upsert(t2, in: list)
        list = CookTimerLogic.upsert(expired, in: list)
        XCTAssertEqual(list.map(\.stepIndex), [3, 2, 0])
        XCTAssertEqual(t1.label, "Step 1")
        XCTAssertEqual(CookTimerLogic.notificationID(for: t1), "cook-timer-\(recipeID.uuidString)#0")
        XCTAssertEqual(CookTimerLogic.pendingNotifications(in: list, now: now).map(\.stepIndex), [2, 0])

        let afterCancel = CookTimerLogic.remove(id: t2.id, from: list)
        XCTAssertEqual(afterCancel.map(\.stepIndex), [3, 0])
        XCTAssertEqual(CookTimerLogic.remainingSeconds(until: t1.ends, now: now), 720)
        XCTAssertEqual(CookTimerLogic.remainingSeconds(until: expired.ends, now: now), 0)
        // One that just rang is still shown when you open the app from its notification, not for ever.
        XCTAssertEqual(CookTimerLogic.current(list, now: now).map(\.stepIndex), [3, 2, 0])
        XCTAssertEqual(CookTimerLogic.current(list, now: now + 6 * 60).map(\.stepIndex), [3, 2, 0])
        XCTAssertEqual(CookTimerLogic.current(list, now: now + 15 * 60).map(\.stepIndex), [2, 0])
    }
}

final class WeightSyncTests: XCTestCase {
    private let t = Date(timeIntervalSince1970: 1_790_000_000)

    func testAddsOnlyNewWeights() {
        let found = [WeightFact(id: "a", date: t, kg: 71.2), WeightFact(id: "b", date: t + 86400, kg: 71),
                     WeightFact(id: "c", date: t + 172_800, kg: 70.8), WeightFact(id: "d", date: t + 172_810, kg: 70.8)]
        // "a" was typed in here too, "b" was brought in before and deleted, "d" is "c" from a second app.
        let out = BodyLogic.weightsToAdd(found, existing: [WeightFact(id: "x", date: t + 20, kg: 71.2)], seen: ["b"])
        XCTAssertEqual(out.map(\.id), ["c"])
    }

    func testSendsOwnWeightsOnceAndRemovesDeleted() {
        let mine = [WeightFact(id: "1", date: t, kg: 70), WeightFact(id: "2", date: t, kg: 71),
                    WeightFact(id: "3", date: t, kg: 72, fromHealth: true)]
        let plan = BodyLogic.weightsToSend(mine, sent: ["1", "gone"])
        XCTAssertEqual(plan.save.map(\.id), ["2"])
        XCTAssertEqual(plan.remove, ["gone"])
    }
}

final class AlterationTests: XCTestCase {
    func testRequestJoinsOptionsAndWords() {
        XCTAssertEqual(Alteration.request(picked: ["Lighter", "More protein"], typed: " no mushrooms "), "More protein. Lighter. no mushrooms")
        XCTAssertEqual(Alteration.request(picked: [], typed: "  "), "")
    }

    func testIngredientChanges() {
        let old = [RecipeIngredient(name: "Onion", quantity: 1, unit: "", note: ""), RecipeIngredient(name: "dal", quantity: 100, unit: "g", note: ""),
                   RecipeIngredient(name: "oil", quantity: 1, unit: "tbsp", note: ""), RecipeIngredient(name: "oil", quantity: 2, unit: "tsp", note: "")]
        let new = [RecipeIngredient(name: "Dal", quantity: 150, unit: "g", note: ""), RecipeIngredient(name: "paneer", quantity: 80, unit: "g", note: ""),
                   RecipeIngredient(name: "oil", quantity: 2, unit: "tsp", note: ""), RecipeIngredient(name: "oil", quantity: 1, unit: "tbsp", note: "")]
        let c = Alteration.changes(from: old, servings: 2, to: new, servings: 2)
        XCTAssertEqual(c.map(\.kind), [.added, .amount, .removed])
        XCTAssertEqual(c.map(\.name), ["paneer", "Dal", "Onion"])
        XCTAssertTrue(c[1].detail.contains("→"))
    }

    func testPromptFitsTheServerLimit() {
        let long = String(repeating: "x", count: 5000)
        XCTAssertLessThanOrEqual(Alteration.recipePrompt(title: long, servings: 2, request: long).count, 1500)
        XCTAssertLessThanOrEqual(Alteration.pickPrompt(title: long, why: long, question: long, request: long).count, 1500)
    }
}

final class KitchenMeasureTests: XCTestCase {
    private func other(_ name: String, _ q: Double?, _ unit: String, note: String = "", base: Int = 2, servings: Int = 2) -> String {
        KitchenMeasure.other(RecipeIngredient(name: name, quantity: q, unit: unit, note: note), base: base, servings: servings)
    }

    func testWeightsGetEverydayUnits() {
        XCTAssertEqual(other("basmati rice", 190, "g"), "about 1 cup")
        XCTAssertEqual(other("basmati rice", 190, "g", servings: 4), "about 2 cups")
        XCTAssertEqual(other("Tomatoes", 240, "g"), "about 2 medium")
        XCTAssertEqual(other("onion", 0.055, "kg"), "about ½ medium")
        XCTAssertEqual(other("garlic", 12, "g"), "about 3 cloves")
        XCTAssertEqual(other("besan", 12, "g"), "about 2 tbsp")
        XCTAssertEqual(other("salt", 6, "g"), "about 1 tsp")
        XCTAssertEqual(other("milk", 480, "ml"), "about 2 cups")
        XCTAssertEqual(other("toor dal", 1, "cup"), "about 200 g")
        XCTAssertEqual(other("coconut milk", 1, "cup"), "about 240 g")
        XCTAssertEqual(other("ginger garlic paste", 15, "g"), "about 1 tbsp")
    }

    func testSaysNothingWhenUnsure() {
        XCTAssertEqual(other("onion powder", 10, "g"), "")
        XCTAssertEqual(other("egg noodles", 200, "g"), "")
        XCTAssertEqual(other("chicken thighs", 500, "g"), "")
        XCTAssertEqual(other("rice", 200, "g", note: "cooked"), "")
        XCTAssertEqual(other("salt", nil, ""), "")
        XCTAssertEqual(other("onion", 2, ""), "")
    }
}
