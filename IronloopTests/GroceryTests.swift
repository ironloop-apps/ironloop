import XCTest
@testable import Ironloop

final class GroceryTests: XCTestCase {
    private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Kolkata")!; return c }()
    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    private var now: Date { day(2026, 12, 26, 19) }

    private func find(_ name: String, _ what: String, count: Int = 1, size: String? = nil, pieces: Int? = nil, unit: String? = nil, kind: String = "staple",
                      expiry: String? = nil, stock: String = "", listed: String = "") -> GroceryFind {
        GroceryFind(name: name, what: what, count: count, size: size, pieces: pieces, unit: unit, kind: kind, expiry: expiry, stock: stock, listed: listed)
    }
    private func have(_ name: String, _ quantity: Int = 1, _ unit: String = "", expiry: Date? = nil) -> GroceryStock {
        GroceryStock(id: UUID(), name: name, quantity: quantity, unit: unit, expiry: expiry)
    }
    private func plan(_ f: [GroceryFind], _ s: [GroceryStock] = [], _ e: [String] = []) -> [GroceryRow] {
        GroceryLogic.plan(f, stock: s, entries: e.map { GroceryEntry(id: UUID(), text: $0) }, categories: ["Toiletries", "Kitchen", "Other"], now: now, calendar: cal)
    }

    // MARK: Which of your things it is

    func testTheSameThingByAnotherName() {
        XCTAssertEqual(GroceryLogic.fit("Toor dal", find("Tata Sampann arhar dal", "arhar dal")), .whole)
        XCTAssertEqual(GroceryLogic.fit("Turmeric powder", find("Everest haldi powder", "haldi powder")), .whole)
        XCTAssertEqual(GroceryLogic.fit("Buy tomatoes", find("Hybrid tomato", "tomato")), .whole)
        XCTAssertEqual(GroceryLogic.fit("Basmati rice 5 kg", find("India Gate basmati rice", "basmati rice")), .whole, "a size in the name is no word")
        XCTAssertEqual(GroceryLogic.fit("Amul butter", find("Amul butter", "butter")), .whole)
    }

    func testAWordInCommonIsNotEnoughByItself() {
        for (mine, name, what) in [("Butter", "Pintola peanut butter", "peanut butter"), ("Milk", "Dairy Milk Silk", "chocolate"), ("Rice", "Rice flour", "rice flour"),
                                   ("Tomatoes", "Kissan tomato ketchup", "tomato ketchup"), ("Onions", "Onion chips", "potato chips")] {
            let f = find(name, what)
            XCTAssertNotEqual(GroceryLogic.fit(mine, f), .whole, mine)
            XCTAssertNil(GroceryLogic.stock(for: f, in: [have(mine)]), "\(name) must not restock \(mine)")
        }
    }

    func testKindsAreNeverMixedUp() {
        for (mine, what) in [("Toor dal", "chana dal"), ("AA batteries", "AAA batteries"), ("Mustard oil", "sunflower oil")] {
            XCTAssertEqual(GroceryLogic.fit(mine, find("X", what)), .none, "\(what) for \(mine)")
            // Not even when the server says so.
            XCTAssertNil(GroceryLogic.stock(for: find("X", what, stock: mine), in: [have(mine)]))
        }
        XCTAssertEqual(GroceryLogic.fit("AA batteries", find("Duracell AA batteries", "aa batteries")), .whole)
    }

    func testTheServersPickNeedsAWordToAgree() {
        let detergent = have("Detergent")
        let agreed = GroceryLogic.stock(for: find("Surf Excel Matic", "liquid detergent", stock: "Detergent"), in: [detergent])
        XCTAssertEqual(agreed?.item, detergent)
        XCTAssertEqual(agreed?.sure, true)
        let doubted = GroceryLogic.stock(for: find("Vim bar", "vim bar", stock: "Dish soap"), in: [have("Dish soap")])
        XCTAssertEqual(doubted?.sure, false, "shown, but not ticked")
        XCTAssertNil(GroceryLogic.stock(for: find("Vim bar", "vim bar", stock: "Something else"), in: [have("Dish soap")]))
    }

    func testThePickOfAnotherThingIsNotTicked() {
        for (mine, name, what) in [("Butter", "Pintola peanut butter", "peanut butter"), ("Milk", "Cadbury milk chocolate", "milk chocolate"), ("Peanut butter", "Amul butter", "butter"),
                                   ("Milk", "Milk powder", "milk powder"), ("Butter", "Pintola peanut butter", ""), ("Red wine", "Sula wine", "white wine")] {
            XCTAssertNotEqual(GroceryLogic.stock(for: find(name, what, stock: mine), in: [have(mine)])?.sure, true, "\(name) for \(mine)")
            let entry = GroceryEntry(id: UUID(), text: "Buy \(mine)")
            var f = find(name, what)
            f.listed = entry.text
            XCTAssertFalse(GroceryLogic.ticks(entry, f, all: [f]), "\(name) for \(mine)")
        }
        for (mine, name, what) in [("Milk", "Amul Taaza", "toned milk"), ("Amul butter", "Amul salted butter", "salted butter")] {
            XCTAssertEqual(GroceryLogic.stock(for: find(name, what, stock: mine), in: [have(mine)])?.sure, true, "\(name) for \(mine)")
        }
    }

    func testTheSameReceiptAgain() {
        let milk = have("Milk"), finds = [find("Amul milk", "milk"), find("Tata salt", "salt"), find("Toor dal", "toor dal"), find("Lux soap", "soap")]
        func rows(_ finds: [GroceryFind]) -> [GroceryRow] { GroceryLogic.plan(finds, stock: [milk, have("Salt"), have("Toor dal"), have("Soap")], entries: [], categories: []) }
        let now = Date(), first = rows(finds)
        XCTAssertTrue(first.allSatisfy(\.on))
        let shop = GroceryShop(at: now.addingTimeInterval(-7200), things: GroceryLogic.things(first), put: GroceryLogic.things(first.filter { $0.title != "Soap" }))
        // Read a little differently, and one thing was left out the first time.
        var again = rows([find("AMUL TAAZA", "milk"), find("Salt", "salt"), find("Toor dal 1 kg", "toor dal"), find("Lux soap", "soap")])
        XCTAssertTrue(GroceryLogic.untick(&again, after: shop, now: now))
        XCTAssertEqual(again.filter(\.on).map(\.title), ["Soap"])
        var other = rows([find("Amul milk", "milk"), find("Bread", "bread"), find("Eggs", "eggs")])
        XCTAssertFalse(GroceryLogic.untick(&other, after: shop, now: now), "another shop that also had milk")
        var later = first
        XCTAssertFalse(GroceryLogic.untick(&later, after: shop, now: now.addingTimeInterval(2 * 86400)))
        XCTAssertFalse(GroceryLogic.untick(&later, after: nil, now: now))
        XCTAssertEqual(later, first)
    }

    func testAMedicineFindsItsPlaceButIsNotTicked() {
        var f = find("Dolo 650", "dolo 650")
        f.kind = "medicine"
        let dolo = have("Dolo 650")
        let row = GroceryLogic.plan([f], stock: [], medical: [have("Dolo 500"), dolo], entries: [], categories: []).first
        XCTAssertEqual(row?.stock, dolo)
        XCTAssertEqual(row?.on, false)
        XCTAssertNil(GroceryLogic.plan([f], stock: [], medical: [have("Dolo 500")], entries: [], categories: []).first?.stock, "another strength")
    }

    func testTheClosestNameWinsOverTheServersPick() {
        let rice = have("Rice"), basmati = have("Basmati rice 5 kg")
        XCTAssertEqual(GroceryLogic.stock(for: find("Basmati rice", "basmati rice", stock: "Rice"), in: [rice, basmati])?.item, basmati)
    }

    func testOfTwoAlikeTheEmptierOneIsRestocked() {
        let full = have("Shampoo", 3), empty = have("Shampoo", 0)
        XCTAssertEqual(GroceryLogic.stock(for: find("Dove shampoo", "shampoo", kind: "household"), in: [full, empty])?.item, empty)
    }

    // MARK: The shopping list

    func testTicksOffWhatWasBought() {
        let rows = plan([find("Amul toned milk", "toned milk", count: 4, kind: "fresh", listed: "Buy Milk"), find("Eggs", "eggs", pieces: 30, kind: "fresh")],
                        [], ["Buy Milk", "Buy eggs", "Buy coffee beans"])
        XCTAssertEqual(rows.map(\.title), ["Amul toned milk", "Eggs"])
        XCTAssertTrue(rows.allSatisfy { $0.on && $0.isTickOnly })
        XCTAssertEqual(rows.flatMap(\.entries).map(\.text), ["Buy Milk", "Buy eggs"])
        XCTAssertEqual(GroceryLogic.summary(rows), "2 off your list")
    }

    func testAnEntryWithSeveralThingsWaitsForAllOfThem() {
        let milk = find("Milk", "milk", kind: "fresh", listed: "milk, eggs and bread"), eggs = find("Eggs", "eggs", kind: "fresh"), bread = find("Bread", "bread", kind: "fresh")
        XCTAssertTrue(plan([milk, eggs], [], ["milk, eggs and bread"]).allSatisfy(\.entries.isEmpty))
        let all = plan([milk, eggs, bread], [], ["milk, eggs and bread"])
        XCTAssertEqual(all.flatMap(\.entries).count, 1, "ticked once, by the first of them")
    }

    func testAMadeUpPickTicksNothing() {
        XCTAssertTrue(plan([find("Gold bars", "gold bars", kind: "other", listed: "Buy Milk")], [], ["Buy Milk"]).allSatisfy { $0.entries.isEmpty && !$0.on })
    }

    func testAnEntryIsTickedByOneThingOnly() {
        let rows = plan([find("Amul milk", "milk", kind: "fresh"), find("Nandini milk", "milk", kind: "fresh")], [], ["Milk"])
        XCTAssertEqual(rows.flatMap(\.entries).count, 1)
    }

    // MARK: Stock

    func testCountsTheWayTheCabinetDoes() {
        let cells = find("Duracell AA", "aa batteries", count: 2, pieces: 4, kind: "household")
        XCTAssertEqual(GroceryLogic.more(cells, for: have("AA batteries", 4, "cells")), 8)
        XCTAssertEqual(GroceryLogic.more(cells, for: have("AA batteries", 1, "packs")), 2)
        let atta = find("Atta", "atta", size: "5 kg")
        XCTAssertEqual(GroceryLogic.more(atta, for: have("Atta", 1, "bag")), 1)
        XCTAssertEqual(GroceryLogic.more(atta, for: have("Atta", 2, "kg")), 5)
        XCTAssertEqual(GroceryLogic.more(atta, for: have("Atta", 200, "g")), 5000)
        XCTAssertEqual(GroceryLogic.more(find("Salt", "salt", size: "400 g"), for: have("Salt", 1, "kg")), 1, "never nothing")
        XCTAssertEqual(GroceryLogic.more(find("Oil", "oil", count: 2, size: "1 kg"), for: have("Oil", 1, "l")), 2, "a weight is no volume")
        XCTAssertEqual(GroceryLogic.more(find("Oil", "oil", count: 2, size: "500 ml"), for: have("Oil", 1, "litres")), 1)
        XCTAssertEqual(GroceryLogic.more(find("Oil", "oil", count: 0), for: have("Oil")), 1)
    }

    func testMeasures() {
        XCTAssertEqual(GroceryLogic.measure("0.74 kg")?.value ?? 0, 740, accuracy: 0.001)
        XCTAssertEqual(GroceryLogic.measure("1,5 L")?.value, 1500)
        XCTAssertEqual(GroceryLogic.measure("1 l")?.liquid, true)
        for odd in ["", "large", "4 x 125 g", "12 pcs", "0 g"] { XCTAssertNil(GroceryLogic.measure(odd), odd) }
    }

    func testTwoBrandsOfOneThingAreOneLine() {
        let rows = plan([find("Colgate toothpaste", "toothpaste", size: "150 g", kind: "household"), find("Pepsodent toothpaste", "toothpaste", count: 2, kind: "household")],
                        [have("Toothpaste", 1, "tubes")])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].amount, 3)
        XCTAssertEqual(GroceryLogic.detail(rows[0]), "Colgate toothpaste 150 g · Pepsodent toothpaste")
    }

    func testRestockedAndOffTheListIsOneLine() {
        let rows = plan([find("Toor dal", "toor dal", count: 2, size: "1 kg")], [have("Toor dal")], ["Buy Toor dal"])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(GroceryLogic.detail(rows[0]), "Toor dal 1 kg · off your list")
        XCTAssertEqual(GroceryLogic.summary(rows), "1 restocked · 1 off your list")
    }

    func testDoubtIsShownLastAndNotTicked() {
        let rows = plan([find("Vim bar", "vim bar", kind: "household", stock: "Dish soap"), find("Toor dal", "toor dal")], [have("Dish soap"), have("Toor dal")])
        XCTAssertEqual(rows.map(\.title), ["Toor dal", "Dish soap"])
        XCTAssertEqual(rows.map(\.on), [true, false])
    }

    // MARK: New things

    func testNewThingsAreOfferedNeverTicked() {
        let rows = plan([find("Aashirvaad atta", "atta", size: "5 kg", unit: "bag"), find("Duracell AAA", "aaa batteries", count: 2, pieces: 4, kind: "household"),
                         find("Lays", "potato chips", kind: "snack"), find("Banana", "banana", size: "0.9 kg", kind: "fresh")])
        XCTAssertEqual(rows.map(\.place), [.offer, .offer, .rest, .rest])
        XCTAssertFalse(rows.contains(where: \.on))
        XCTAssertEqual(rows[0].title, "Aashirvaad atta 5 kg")
        XCTAssertEqual([rows[0].category, rows[0].unit], ["Kitchen", "bag"])
        XCTAssertEqual(rows[1].amount, 8)
        XCTAssertEqual([rows[1].category, rows[1].unit], ["Other", "pieces"])
        XCTAssertEqual(rows[3].title, "Banana", "a weight is no part of a banana's name")
    }

    func testABigShopDoesNotOfferEverything() {
        let rows = plan((0..<60).map { find("Thing \(["a", "b", "c"][$0 % 3])\($0)", "thing \($0)") })
        XCTAssertEqual(rows.filter { $0.place == .offer }.count, GroceryLogic.mostOffers)
        XCTAssertEqual(rows.count, 60)
        XCTAssertEqual(Set(rows.map(\.id)).count, 60)
    }

    func testFromTheListAndWorthKeeping() {
        let rows = plan([find("Tata tea", "tea", listed: "Buy tea"), find("Tomato", "tomato", kind: "fresh", listed: "tomatoes")], [], ["Buy tea", "tomatoes"])
        XCTAssertEqual(rows.map(\.place), [.known, .known, .offer], "the tea can be kept track of too, the tomatoes are done with")
        XCTAssertEqual(rows[2].entries, [], "one entry, one line")
    }

    func testTheSameNewThingTwiceIsOneLine() {
        let rows = plan([find("Tata salt", "salt", size: "1 kg"), find("tata salt", "salt", count: 2, size: "1 kg")])
        XCTAssertEqual(rows.map(\.amount), [3])
    }

    func testMedicineGoesToItsOwnCabinet() {
        let rows = plan([find("Dolo 650", "paracetamol", count: 1, kind: "medicine")])
        XCTAssertEqual(rows.map(\.medical), [true])
        XCTAssertEqual(rows[0].place, .rest)
        XCTAssertEqual(GroceryLogic.detail(rows[0]), "Medicine cabinet")
    }

    func testPlurals() {
        XCTAssertEqual(plan([find("Oil", "olive oil", count: 2, unit: "bottle")])[0].unit, "bottles")
        XCTAssertEqual(plan([find("Tea", "tea", count: 2, unit: "box")])[0].unit, "boxes")
        XCTAssertEqual(plan([find("Tea", "tea", unit: "box")])[0].unit, "box")
    }

    // MARK: Expiry

    func testOnlyAPrintedDateThatCanBeOne() {
        XCTAssertEqual(GroceryLogic.expiry("2027-01-09", now: now, calendar: cal), day(2027, 1, 9))
        XCTAssertEqual(GroceryLogic.expiry("2027-11", now: now, calendar: cal), day(2027, 11, 30), "good until the month ends")
        XCTAssertEqual(GroceryLogic.expiry("2026-12-26", now: now, calendar: cal), day(2026, 12, 26), "today still counts")
        for odd in [nil, "", "2026-12-24", "2026-11", "2027-02-30", "2099-01-01", "soon", "2027-1"] {
            XCTAssertNil(GroceryLogic.expiry(odd, now: now, calendar: cal), odd ?? "nil")
        }
    }

    func testWarnsAboutWhicheverGoesFirst() {
        let old = day(2027, 1, 5), new = day(2027, 6, 1), gone = day(2026, 12, 1)
        func after(_ new: Date?, _ old: Date?, _ left: Int) -> Date? { GroceryLogic.expiry(after: new, old: old, left: left, now: now, calendar: cal) }
        XCTAssertEqual(after(new, old, 1), old)
        XCTAssertEqual(after(old, new, 1), old)
        XCTAssertEqual(after(new, old, 0), new, "the old one is used up")
        XCTAssertNil(after(nil, old, 0), "a used-up pack's date says nothing about the new one")
        XCTAssertEqual(after(nil, old, 2), old)
        XCTAssertEqual(after(new, gone, 1), new)
        XCTAssertEqual(after(new, nil, 1), new)
    }

    // MARK: Dinner

    private func recipe(_ title: String, _ names: [String], favourite: Bool = false, cooked: Date? = nil) -> GroceryLogic.Cookable {
        .init(id: UUID(), title: title, ingredients: names.map { RecipeIngredient(name: $0, quantity: 1, unit: "", note: "") }, favourite: favourite, lastCooked: cooked)
    }

    func testDinnersFromWhatIsThere() {
        let have = ["Toor dal", "Basmati rice 5 kg", "Turmeric powder"], bought = ["Eggs", "Tomato", "Onion"]
        let all = [recipe("Dal tadka", ["toor dal", "turmeric powder", "water", "salt", "ghee", "cumin seeds"]),
                   recipe("Egg curry", ["eggs", "tomatoes", "onions", "salt"]),
                   recipe("Rajma", ["rajma", "tomato", "garam masala", "cream"]),
                   recipe("Jeera rice", ["basmati rice", "water", "salt"], cooked: day(2026, 12, 25, 20)),
                   recipe("Cold coffee", ["eggs"]), recipe("Nothing in it", ["water"])]
        let got = GroceryLogic.dinners(all, have: have, bought: bought, now: now)
        XCTAssertEqual(got.map(\.title), ["Egg curry", "Dal tadka", "Jeera rice"], "all there first, what you had last night last")
        XCTAssertEqual(got.map(\.missing), [[], ["ghee", "cumin seeds"], []])
    }

    func testAtMostThreeAndWhatMustGoFirst() {
        let all = ["A", "B", "C", "D"].map { recipe($0, ["rice"]) } + [recipe("E", ["spinach"])]
        let got = GroceryLogic.dinners(all, have: ["Rice", "Spinach"], bought: [], first: ["Spinach"], now: now)
        XCTAssertEqual(got.map(\.title), ["E", "A", "B"])
    }

    // MARK: The sample used by the UI tour

    func testTheSampleShowsEveryPart() throws {
        let read = try JSONDecoder().decode(GroceryRead.self, from: JSONEncoder().encode(GrocerySamples.read))
        let rows = plan(read.items, [have("Toor dal", 1, "pack"), have("Toothpaste", 3, "tubes"), have("Detergent", 1, "pack"), have("AA batteries", 4, "cells")],
                        ["Buy Milk", "Buy Eggs", "Buy Coffee beans"])
        XCTAssertEqual(GroceryLogic.summary(rows), "4 restocked · 2 off your list")
        XCTAssertEqual(rows.filter { $0.place == .offer }.map(\.title), ["Aashirvaad atta 5 kg", "Gowardhan ghee 500 ml"])
        XCTAssertEqual(rows.filter { $0.place == .rest }.count, 2)
    }

    /// The reply as the server writes it.
    func testDecodesTheServersReply() throws {
        let json = #"{"items":[{"name":"Curd","what":"curd","count":1,"kind":"fresh","expiry":"2027-01-09","stock":"","listed":""}],"unreadable":false}"#
        let read: GroceryRead = try ServerAPI.decodeResponse(data: Data(json.utf8), statusCode: 200)
        XCTAssertEqual(read.items.first?.count, 1)
        XCTAssertNil(read.items.first?.size)
    }
}
