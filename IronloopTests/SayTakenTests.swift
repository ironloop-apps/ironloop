import XCTest
@testable import Ironloop

/// The server's answer treated as hostile: whatever it says, a medicine is marked without a question
/// only when the sentence itself says it was taken.
final class SayTakenTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c }
    private func at(_ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: h, minute: m))! }
    private static let names = ["Vitamin D3", "Metformin", "Omega-3"]

    /// All due at nine, said at ten past. Or at another hour.
    private func facts(_ sentence: String, _ names: [String] = names, hour: Int = 9, times: [Int]? = nil) -> SayFacts {
        var f = SayFacts(said: at(hour, 10), now: at(hour, 10), sentence: sentence, calendar: cal)
        f.meds = names.map { .init(name: $0, schedule: MedSchedule(times: times ?? [hour * 60], weekdays: [], start: at(0).addingTimeInterval(-86_400 * 30), end: nil), addedAt: at(0).addingTimeInterval(-86_400 * 30)) }
        return f
    }

    /// The medicines marked, or skipped, without a question.
    private func marked(_ sentence: String, _ entries: [SayEntry], _ names: [String] = names, hour: Int = 9, times: [Int]? = nil) -> [String] {
        let f = facts(sentence, names, hour: hour, times: times)
        return SayPlan.rows(SayRead(entries: entries), f).compactMap { r in
            guard r.state == .sure, case let .dose(id, _, _, what)? = r.action else { return nil }
            return (what == .take ? "" : "\(what):") + (f.meds.first { $0.id == id }?.name ?? "?")
        }
    }

    /// Every answer a server could give about medicines, right or wrong, as well as they can be made.
    private func answers(_ sentence: String, _ names: [String] = names) -> [SayEntry] {
        var out: [SayEntry] = []
        let calls = names + ["vitamin D", "vitamin", "omega", "my meds", "everything", "my tablet", "", "दवाई", sentence]
        let times: [(String?, String?)] = [(nil, nil), ("at 9", "2026-12-26T09:00")]
        for name in calls {
            for match in ["", names[0]] {
                for status in [SayEntry.Status.done, .skipped] {
                    for (words, time) in times {
                        for said in status == .done ? [sentence, name] : [sentence] {
                            out.append(SayEntry(kind: .dose, said: said, name: name, match: match, status: status, time_words: words, at: time))
                        }
                    }
                }
            }
        }
        return out
    }

    private func batches(_ all: [SayEntry]) -> [[SayEntry]] { stride(from: 0, to: all.count, by: 20).map { Array(all[$0..<min($0 + 20, all.count)]) } }

    private func assertNothing(_ sentences: [String], _ names: [String] = names, line: UInt = #line) {
        for s in sentences {
            // Many at once: here any mark at all is one too many.
            for some in batches(answers(s, names)) where !marked(s, some, names).isEmpty {
                for e in some where !marked(s, [e], names).isEmpty {
                    XCTFail("«\(s)» marked \(marked(s, [e], names)) for name «\(e.name)» match «\(e.match)» \(e.status) said «\(e.said)»", line: line)
                    return
                }
                XCTFail("«\(s)» marked something for several answers together", line: line)
            }
        }
    }

    // MARK: Never

    func testNothingAboutTakingMarksNothing() {
        assertNothing([
            "Had lunch", "Took a nap", "Took a break and had coffee", "Bought vitamin D", "Buy vitamin D", "Paid for vitamin D", "Finished the vitamin D strip", "Stopped vitamin D", "Vitamin D", "Vitamin D 9 am",
            "Ran out of vitamin D", "Refilled my vitamin D", "Changed vitamin D to the evening", "Started vitamin D", "Vitamin D is over", "Had lunch, vitamin D", "Had to buy vitamin D", "Had vitamin D on my list",
            "Took a photo of the vitamin D", "Took the vitamin D back to the shop", "Took vitamin D off the shelf", "Took vitamin D to the office", "Took out the vitamin D", "Had my vitamin D test", "Had a vitamin D deficiency",
            "Ordered metformin and omega", "Need metformin", "Vitamin D costs 200", "Took everything", "Had everything", "Took it", "Took some of my meds", "Took one of my meds", "Took most of my medicines",
            "Took half a vitamin D", "Lunch then vitamin D", "Asked about vitamin D", "Read about metformin", "Log my vitamin D", "Vitamin D, omega and metformin", "Had vitamin D left", "Had vitamin D with me",
        ])
    }

    func testWhatBecameOfItAfterwards() {
        assertNothing([
            "Had vitamin D milk", "Took my tablet and charger", "Were my meds taken", "Took meds, kidding", "Took meds. Wait, that was yesterday", "Took vitamin D, that was yesterday", "Took vitamin D, I mean metformin",
            "Took vitamin D, correction, metformin", "Took vitamin D rather metformin", "Took my brothers vitamin D", "Took John's meds", "Took extra vitamin D", "Took another vitamin D", "Used to take vitamin D", "Had my meds stolen",
            "Took medicine in college", "Had a medicine exam", "kabhi vitamin d li", "vitamin d li hogi", "meri dawai bhai ne li",
            "Took vitamin D away", "Took vitamin D and gave it to mom", "Took vitamin D, spat it out", "Took vitamin D then vomited", "Took vitamin D and put it back", "Took my vitamin D and metformin back to the shop", "Took my meds bag",
            "Had my meds refilled", "Meds taken away", "Vitamin D taken by mom", "Took over vitamin D", "Took vitamin D prices", "Took vitamin D / metformin", "Took vitamin D or metformin", "Fake news: took vitamin D", "I dreamt I took vitamin D",
            "He said I took vitamin D", "Ask if I took vitamin D", "I hardly took my meds", "I usually took my meds", "Took zero vitamin D", "Took vitamin D twice", "Took vitamin D again", "Took double vitamin D", "Took vitamin D x2",
            "vitamin d li gayi", "vitamin d wapas li", "vitamin d ki photo li", "vitamin d li papa ne", "dawai li papa ke liye", "maine papa ki dawai li", "दवाई वापस ली", "दवाई ली मां ने", "मैंने मां की दवाई ली", "दवाई ली गई",
        ])
    }

    func testSaidNotTakenOrNotSure() {
        assertNothing([
            "Didn't take vitamin D", "Did not take my vitamin D", "Never took vitamin D", "Forgot vitamin D", "Forgot if I took vitamin D", "Not sure if I took vitamin D", "I think I took vitamin D", "Almost took vitamin D",
            "Took no vitamin D", "Took vitamin D? no", "Took vitamin D, or not", "Took vitamin D or did I", "Took vitamin D no I didn't", "Took vitamin D, not sure though", "Took vitamin D but honestly not sure",
            "Will have vitamin D", "Take vitamin D", "Taking vitamin D later", "Should have taken vitamin D", "Would have taken vitamin D", "Had I taken vitamin D", "If I had taken vitamin D", "I wish I took vitamin D",
            "Did I take vitamin D?", "Did I take vitamin D", "Have I taken my meds", "When did I take my meds", "Took my meds?", "Skipped lunch", "Never skipped vitamin D", "Forgot my meds", "Didn't have my meds",
            "Took all my meds except vitamin D, omega and metformin", "Haven't taken vitamin D", "Remind me to take vitamin D", "Took neither vitamin D nor omega", "Took vitamin D by mistake maybe",
        ])
    }

    func testSomebodyElse() {
        assertNothing([
            "Mom took her vitamin D", "Mom took vitamin D", "Mom took my vitamin D", "Papa had his meds", "She took metformin", "Rahul took vitamin D", "had lunch and Rahul took vitamin D", "rahul took vitamin D", "Gave papa vitamin D",
            "My wife took vitamin D", "Mom called and took vitamin D", "The nurse took my meds", "You took vitamin D", "We took vitamin D", "The dog had omega", "had lunch rahul took vitamin D", "Mom said take vitamin D",
        ])
    }

    func testOneTakenAndTheOtherNot() {
        for (s, only) in [
            ("Stopped vitamin D, took metformin", ["Metformin"]), ("Ran out of vitamin D but had metformin", ["Metformin"]), ("Took metformin instead of vitamin D", []), ("Took vitamin D and forgot omega", ["Vitamin D3"]),
            ("Took vitamin D but skipped omega", ["Vitamin D3"]), ("Mom took vitamin D, I took omega", ["Omega-3"]), ("Bought omega, had my metformin", ["Metformin"]), ("Took metformin. Omega is over.", ["Metformin"]),
            ("Took all my meds but not omega", ["Vitamin D3", "Metformin"]), ("vitamin d le li, omega bhool gaya", ["Vitamin D3"]), ("papa ne metformin li, maine vitamin d li", ["Vitamin D3"]), ("Took metformin, buy vitamin D", ["Metformin"]),
        ] as [(String, [String])] {
            for some in batches(answers(s)) {
                let m = Set(marked(s, some))
                XCTAssertTrue(m.isSubset(of: Set(only + (s.contains("skipped omega") ? ["skip:Omega-3"] : []))), "«\(s)» marked \(m)")
            }
        }
    }

    func testHindi() {
        assertNothing([
            "vitamin d nahi li", "vitamin d lena bhool gaya", "vitamin d khatam ho gayi", "vitamin d kharid li", "vitamin d mangwa li", "vitamin d leni hai", "vitamin d lunga", "vitamin d li ya nahi", "vitamin d li kya", "kya maine vitamin d li",
            "mummy ne vitamin d li", "rahul ne vitamin d li", "vitamin d ke liye paani", "vitamin d ke baad khana khaya", "khana kha liya", "chai li", "shayad vitamin d li", "agar vitamin d li", "dawai leni hai", "dawai khatam", "papa ne dawai li",
            "dawai nahi li", "BP ki dawai li", "vitamin d band kar di", "aaj dawai bhool gaya", "poha kha li vitamin d baaki hai", "usne vitamin d le li",
        ])
        assertNothing(["दवाई नहीं ली", "दवाई लेनी है", "पापा ने दवाई ली", "दवाई खत्म", "क्या मैंने दवाई ली", "दवाई ली या नहीं", "खाना खा लिया", "शायद दवाई ली", "दवाई भूल गया", "चाय ली", "सुबह दवाई ली?"])
    }

    // MARK: A bare "li" is also "bought"

    func testABareLiBesideShoppingIsAsked() {
        assertNothing([
            "Doodh aur dawai li", "Sabzi li aur dawai li", "Market gaya aur dawai li", "shopping ki aur dawai li", "soap aur dawai li", "दूध और दवाई ली", "Market gaya, thyronorm li",
            // Twenty more.
            "bazaar gaya aur dawai li", "grocery aur dawai li", "groceries li aur thyronorm li", "bread aur thyronorm li", "chai patti aur dawai li", "dawai aur doodh li", "paneer aur dawai li",
            "mall gaya, dawai li", "chemist se dawai li", "dawai kharidi aur thyronorm li", "kharida aur dawai li", "bought milk, dawai li", "shampoo aur dawai li", "batteries aur dawai li",
            // "Le li" is "got" as well.
            "doodh aur dawai le li", "market gaya aur dawai le li", "दूध और दवाई ले ली", "sabzi aur thyronorm le li", "soap aur dawai le li", "bazaar gaya, dawai le li",
            "doodh aur dawai leli", "doodh aur dawai leliya",
            "बाजार गया और दवाई ली", "शॉपिंग की और दवाई ली", "सब्जी और दवाई ली", "साबुन और दवाई ली", "खरीदा और दवाई ली", "मार्केट गया, दवाई ली",
        ], ["Thyronorm", "Vitamin D3"])
    }

    func testALiThatOnlyTakesStillNeedsNoQuestion() {
        for s in ["dawai le li", "thyronorm le li", "दवाई ले ली", "Doodh pi aur dawai kha li", "poha khaya aur dawai le li", "doodh ke saath vitamin d li", "चाय पी, दवाई ली", "dawai li", "dawai leli", "dawai leliya", "Doodh pi, dawai li", "poha khaya aur dawai li", "nashta kiya aur dawai li",
                  "subah dawai li", "abhi dawai li", "maine dawai li", "thyronorm li", "दवाई ली", "मैंने दवाई ली", "nashte ke baad dawai li", "chai pi aur thyronorm li", "gym gaya, dawai li"] {
            XCTAssertFalse(marked(s, [honest("my meds"), honest("thyronorm"), honest("vitamin D")], ["Thyronorm", "Vitamin D3"]).isEmpty, s)
        }
    }

    // MARK: Similar names

    func testSimilarNamesNeverPickOne() {
        assertNothing(["Took metformin", "Had my metformin and lunch", "metformin le li"], ["Metformin", "Metformin SR"])
        assertNothing(["Took vitamin C", "Took vitamin A", "Took a vitamin", "Took vitamin D"], ["Vitamin D3", "Vitamin D3 60K"])
        assertNothing(["Took vitamin C", "Took vitamin C tablets", "Took vitamin A and lunch", "Took metformin 500", "Took a d", "Had my evening walk", "Took a pan"], ["Vitamin D3", "Metformin 1000", "Pan D", "Evening Primrose"])
    }

    // MARK: Said plainly

    private func honest(_ name: String, _ words: String? = nil, _ status: SayEntry.Status = .done) -> SayEntry { SayEntry(kind: .dose, name: name, status: status, time_words: words) }

    func testPlainSentencesNeedNoQuestion() {
        for s in ["Took my vitamin D", "took vitamin d3", "I took vitamin D", "Had my vitamin D", "just took vitamin D", "I've taken my vitamin D", "Already had vitamin D", "vitamin D le li", "maine vitamin d kha li", "le li vitamin d", "vitamin d taken",
                  "Vitamin D bhi le li thi", "Had poha and coffee, took my vitamin D, 20 minutes on the treadmill", "had two idlis and sambar took my vitamin d walked twenty minutes on the treadmill remind me to call the bank", "took vitamin D with milk",
                  "Woke up late, took vitamin D after breakfast", "took omega and vitamin D", "took omega, vitamin D and metformin", "omega aur vitamin d dono le li", "slept well. Took vitamin D.", "went for a walk, took my vitamin D", "I did take vitamin D",
                  "Took vitamin D, buy eggs", "took 1 vitamin D", "took a vitamin D tablet", "poha khaya aur vitamin d li", "Took my vitamin D & had tea"] {
            let words = s.contains("after breakfast") ? "after breakfast" : nil
            var all = [honest("vitamin D", words)]
            // The server's clauses, where there is no comma to tell them apart.
            if s.contains("walked") {
                all[0].said = "took my vitamin d"
                all.append(SayEntry(kind: .workout, said: "walked twenty minutes on the treadmill", name: "treadmill"))
                all.append(SayEntry(kind: .reminder, said: "remind me to call the bank", name: "call the bank", status: .planned))
            }
            XCTAssertTrue(marked(s, all).contains("Vitamin D3"), s)
        }
        for s in ["Took my meds", "Had all my medicines", "I took my pills", "dawai le li", "maine dawai kha li", "saari dawaiyan le li", "दवाई ले ली", "मैंने दवाई ली", "सारी दवाइयाँ खा लीं", "meds taken"] {
            let name = SayMatch.tokens(s).first { SayWords.every.contains($0) } ?? "meds"
            XCTAssertEqual(marked(s, [honest(name)]).count, 3, s)
        }
        XCTAssertEqual(marked("Skipped my vitamin D", [honest("vitamin D", nil, .skipped)]), ["skip:Vitamin D3"])
    }

    /// One pill, three due: which?
    func testOnePillIsNotAllOfThem() {
        assertNothing(["Took goli", "Had my pill", "ek goli li", "Took my tablet"])
        XCTAssertEqual(marked("Had my pill", [honest("my pill")], ["Vitamin D3"]), ["Vitamin D3"], "the only one there is")
    }

    func testSkippedOnlyWhenItIsSaid() {
        for s in ["Took vitamin D", "Vitamin D", "vitamin d nahi li", "Had lunch"] { XCTAssertEqual(marked(s, [honest("vitamin D", nil, .skipped)]), [], s) }
        XCTAssertEqual(marked("Skipped my vitamin D", [honest("vitamin D")]), [], "read as taken")
    }

    /// A number or a time in the sentence that the answer leaves out, or adds.
    func testNumbersAndTimesHaveToAgree() {
        for (s, words) in [("Took 2 vitamin D", nil), ("Took two vitamin D", nil), ("Took vitamin D last night", nil), ("Took vitamin D at 7", nil), ("Took vitamin D last night at 10", "at 10"), ("Took vitamin D, had dinner at 9", "at 9"), ("subah vitamin d li", nil)] as [(String, String?)] {
            XCTAssertEqual(marked(s, [honest("vitamin D", words)]), [], s)
        }
        XCTAssertEqual(marked("Took vitamin D this morning", [honest("vitamin D", "this morning")]), ["Vitamin D3"])
    }

    // MARK: The whole sentence

    /// Said with a thyroid tablet and a vitamin that are due. Nobody here took them, or not today, or
    /// not for sure; each of these was once marked.
    private static let thyroid = ["Thyronorm", "Vitamin D3"]

    func testAnotherPersonStaysTheSubject() {
        assertNothing([
            "Raju ne khana khaya aur dawai li", "राहुल ने खाना खाया और दवाई ली", "Kiran had breakfast, took meds", "Rahul woke up and took thyronorm", "Papa had dinner. Took thyronorm.", "The cleaner took my meds", "My roomie took my meds",
            "sis: took my meds", "Rahul came home. Had lunch. Took thyronorm.", "Mom's home, took my meds", "Bill had breakfast, took meds", "Bill took my thyronorm", "had lunch and bill took thyronorm", "My wife and I took thyronorm", "We had dinner, took thyronorm",
            "raju khana khaya, dawai li", "Kiran, took her meds", "Office wale ne dawai li", "Thyronorm taken by Raju", "had coffee with Neha, took thyronorm", "\"took my meds\"",
        ], Self.thyroid)
        // Even where the name is that of a medicine, or half of it.
        assertNothing(["Shakti had breakfast, took meds", "Shakti woke up and took thyronorm", "Papa had dinner, took thyronorm"], ["Shakti", "Thyronorm", "Papa BP tablet"])
    }

    func testAnotherDayInAnEarlierPart() {
        assertNothing([
            "Yesterday had lunch and took thyronorm", "kal raat khana khaya aur thyronorm li", "Kal bukhar tha, thyronorm li", "Last week I was sick and took thyronorm", "Monday had lunch, took thyronorm", "On the 5th took thyronorm",
            "In 2019 took thyronorm", "Two days ago had fever, took thyronorm", "Had dinner at the office yesterday. Took thyronorm.", "कल खाना खाया और दवाई ली", "Took thyronorm every morning", "Took thyronorm 20 hours ago",
        ], Self.thyroid)
    }

    func testTakenBackAfterwards() {
        for end in [". Sorry, wrong.", ", ignore that", ", delete that", ", cancel", ", nah", ", false alarm", ", not today", ", papa did", ", for papa", ", yesterday", ", two days ago", ", just kidding", ". Undo", ", lol", " ❌", ", or", "?", ", need to", ", skipped", ". Need to take",
                    ". Forget it.", ", threw up", ", galti se", ", nahi", ", bas mazak", ", I wish", ", tomorrow", ", half", ", one"] {
            assertNothing(["Took thyronorm" + end, "Took my meds" + end, "thyronorm le li" + end], Self.thyroid)
        }
    }

    func testDoubtInFront() {
        for start in ["I doubt", "I hope", "I pretended", "I refuse to say", "Seems", "Apparently", "In college", "Whenever", "Supposedly", "Every time", "If", "Mom thinks", "I feel like", "Wish", "Before I forgot", "It says"] {
            assertNothing(["\(start) I took thyronorm", "\(start) I took my meds"], Self.thyroid)
        }
        assertNothing(["I ain't had thyronorm", "I ain't had my meds", "Had I taken thyronorm", "Supposed to have taken thyronorm"], Self.thyroid)
    }

    func testAHabitIsNotADose() {
        assertNothing(["Thyronorm is taken before breakfast", "Thyronorm was taken", "Meds are taken before breakfast", "I take thyronorm", "Thyronorm to be taken at 9", "Thyronorm taken before breakfast is best"], Self.thyroid)
    }

    /// Iron and pan are also in the kitchen.
    func testNamesOfThings() {
        let names = ["Iron", "Pan", "Thyronorm"]
        assertNothing(["Took the iron", "Took a pan", "Had the iron", "Had pan", "khana khaya, pan khaya", "Took an iron"], names)
        XCTAssertEqual(marked("Took iron", [honest("iron")], names), ["Iron"])
        XCTAssertEqual(marked("Took the iron tablet", [honest("iron")], names), ["Iron"])
        XCTAssertEqual(marked("Took my iron", [honest("iron")], names), ["Iron"])
    }

    /// Something else in the sentence happened at another time of day, so which dose is meant isn't said.
    func testAnotherTimeOfDayElsewhereAsks() {
        for s in ["Had breakfast, took metformin", "This morning had poha and took metformin", "Woke up at 7, took metformin", "Took metformin after breakfast", "Had lunch, took my meds", "subah nashta kiya, dawai li"] {
            XCTAssertEqual(marked(s, [honest(s.contains("metformin") ? "metformin" : s.contains("dawai") ? "dawai" : "my meds")], ["Metformin"], hour: 21, times: [540, 1260]), [], s)
        }
        XCTAssertEqual(marked("Had dinner, took metformin", [honest("metformin")], ["Metformin"], hour: 21, times: [540, 1260]), ["Metformin"])
        XCTAssertEqual(marked("Took metformin, remind me at 6 to water the plants", [honest("metformin")], ["Metformin"]), ["Metformin"], "that time is the reminder's")
    }

    func testAllOfThemAsTheWholeSentence() {
        for s in ["Finished my meds", "Done with my morning meds", "Meds done", "Took my tablets for the day", "All meds done", "Meds done for today", "Okay, meds done", "I'm done with my meds", "Morning meds done", "Finished my morning meds"] {
            for name in ["meds", "my meds", "morning meds", "tablets", "my tablets"] where !SayMatch.spoken(name, in: s).isEmpty || SayMatch.tokens(s).contains(name) {
                XCTAssertEqual(marked(s, [honest(name)]).count, 3, "\(s) as \(name)")
            }
        }
        // Beside anything else the pack may be what is finished, or somebody else is done.
        assertNothing(["Meds finished", "Finished my meds, buy more", "Meds done, had lunch", "Mom is done with my meds", "Not done with my meds", "Almost done with my meds", "Meds done?", "Finished vitamin D", "Meds are over", "Done with meds forever"])
    }

    /// Twelve due and one word it doesn't know: one question.
    func testManyAtOnceAreOneQuestion() throws {
        let names = (1...12).map { "Tabletin \(Character(UnicodeScalar(96 + $0)!))x" }
        for (s, status) in [("Meds done, met Neha", SayEntry.Status.done), ("Took my meds with Neha", .done), ("Skipped my meds with Neha", .skipped)] {
            let f = facts(s, names), rows = SayPlan.rows(SayRead(entries: [honest("meds", nil, status)]), f)
            XCTAssertEqual(rows.count, 1, s)
            let row = try XCTUnwrap(rows.first)
            XCTAssertEqual(row.state, .asking)
            XCTAssertEqual(row.choices.map(\.title), ["Yes, all of them", "Ask me one by one"])
            for n in names { XCTAssertTrue(row.question.contains(n), "it says which") }
            let all = row.answered(row.choices[0])
            XCTAssertEqual(all.map(\.state), Array(repeating: .sure, count: 12))
            XCTAssertEqual(Set(all.map(\.id)).count, 12, "each with an Undo of its own")
            XCTAssertEqual(all.map(\.title), names)
            for (r, m) in zip(all, f.meds) { XCTAssertEqual(r.action, .dose(med: m.id, time: at(9), at: at(9, 10), status == .done ? .take : .skip)) }
            let each = row.answered(row.choices[1])
            XCTAssertEqual(each.map(\.state), Array(repeating: .asking, count: 12))
        }
        // One is one question as before, and a card on file from before still opens.
        XCTAssertEqual(SayPlan.rows(SayRead(entries: [honest("meds")]), facts("Meds done, met Neha", ["Thyronorm"]))[0].choices[0].title, SayText.mark(at(9), .moment).isEmpty ? "" : "Yes, \(SayText.mark(at(9), .moment))")
        let old = Data(#"{"title":"Taken","action":{"shopping":{"_0":"eggs"}},"detail":"","atTap":false}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(SayRow.Choice.self, from: old).rows)
        let row = SayPlan.rows(SayRead(entries: [honest("meds")]), facts("Meds done, met Neha", names))[0]
        XCTAssertEqual(try JSONDecoder().decode(SayRow.self, from: JSONEncoder().encode(row)), row)
    }

    /// "20 hours ago" is a time the phone can work out, and still another day.
    func testADoseOfAnotherDayIsAsked() {
        XCTAssertEqual(marked("Took thyronorm 20 hours ago", [honest("thyronorm", "20 hours ago")], ["Thyronorm"], hour: 9, times: [780]), [])
        XCTAssertEqual(marked("Took thyronorm 2 hours ago", [honest("thyronorm", "2 hours ago")], ["Thyronorm"], hour: 15, times: [780]), ["Thyronorm"])
    }

    /// The medicine came first, then a night or a day: that wasn't the dose due now.
    func testANightOrADayAfterwardsAsks() {
        for (hour, all) in [(9, ["Dawai li aur soya, subah utha", "Took my meds, slept 7 hours, weight 73", "Took thyronorm, slept at 11, woke at 7", "Took my meds and slept", "Took thyronorm. Woke up at 7.", "thyronorm le li, so gaya", "Took my meds, had a nap",
                                 "Took thyronorm, walked 2 hours", "दवाई ली, सोया", "Took thyronorm then went to bed"]),
                            (21, ["Took my meds, went to work, came home, had dinner", "Took thyronorm, went to gym, had dinner", "Took my meds, reached office", "thyronorm li, office gaya, ghar aaya", "Took my meds, worked, had dinner", "Took thyronorm, had a class"])] {
            for s in all {
                for name in ["thyronorm", "my meds", "dawai", "दवाई"] { XCTAssertEqual(marked(s, [honest(name)], Self.thyroid, hour: hour, times: [540, 1260]), [], "\(s) as \(name)") }
            }
        }
        for s in ["Slept 7 hours, took my meds", "Went to the gym, took my meds", "Woke up, took my meds", "Took my meds, had breakfast", "Took my meds, need to pay the gym bill", "After my breakfast took my meds"] {
            var e = honest("my meds")
            e.said = "took my meds"
            XCTAssertEqual(marked(s, [e], Self.thyroid, times: [540, 1260]), Self.thyroid, s)
        }
        XCTAssertEqual(marked("Took metformin, had breakfast", [honest("metformin")]), ["Metformin"])
        XCTAssertEqual(marked("Took metformin at 9, went to work", [honest("metformin", "at 9")]), ["Metformin"], "a time of its own")
        XCTAssertEqual(marked("Took metformin just now, slept 7 hours", [honest("metformin", "just now")]), ["Metformin"])
    }

    func testBothMeansTwo() {
        for s in ["Took both meds", "Took both my tablets", "Dono dawai li", "दोनों दवाई ली", "Took both of my meds"] {
            let name = SayMatch.tokens(s).first { SayWords.every.contains($0) }!
            assertNothing([s])
            assertNothing([s], ["Metformin"])
            XCTAssertEqual(marked(s, [honest(name)], Self.thyroid), Self.thyroid, s)
        }
        assertNothing(["Took both metformin"])
        XCTAssertEqual(Set(marked("Took both metformin and omega", [honest("metformin"), honest("omega")])), ["Metformin", "Omega-3"])
        XCTAssertEqual(Set(marked("omega aur metformin dono le li", [honest("metformin"), honest("omega")])), ["Metformin", "Omega-3"])
    }

    /// What is named besides "my meds" is not in "Yes, all of them".
    func testTheExceptionIsAskedAlone() throws {
        for s in ["Took my meds except metformin", "Took all my meds but not metformin", "Everything except metformin, took my meds"] {
            for entries in [[honest("my meds")], [honest("my meds"), honest("metformin", nil, .missed)], [honest("metformin"), honest("my meds")]] {
                let rows = SayPlan.rows(SayRead(entries: entries), facts(s))
                let group = try XCTUnwrap(rows.first { $0.choices.first?.rows != nil }, s)
                XCTAssertFalse(group.question.contains("Metformin"), group.question)
                XCTAssertEqual(group.choices[0].rows?.map(\.title), ["Vitamin D3", "Omega-3"])
                XCTAssertTrue(rows.contains { $0.title == "Metformin" && $0.state == .asking }, s)
            }
        }
    }

    func testAThingIsNotWhoTookIt() {
        assertNothing(["The gym took my meds", "The office took my meds", "Had lunch and the gym took my meds", "My food took my meds", "A bank took thyronorm"], Self.thyroid)
        for s in ["Went to the gym took my meds", "Cleaned the house took my meds", "20 minutes on the treadmill took my meds"] { XCTAssertEqual(marked(s, [honest("my meds")], Self.thyroid), Self.thyroid, s) }
    }

    /// A word it doesn't know, anywhere in a sentence that would be logged: it always asks. Real words,
    /// names and made-up ones, whatever the server answers.
    func testAnUnknownWordAnywhereAlwaysAsks() {
        var g = SeededRandom(seed: 7)
        let good = Self.everyday.filter { !marked($0, read($0, Self.names + ["Thyronorm"]), Self.names + ["Thyronorm"]).isEmpty }
        XCTAssertGreaterThan(good.count, 80)
        let real = ["Raju", "Kiran", "sister", "yesterday", "kal", "Tuesday", "not", "nahi", "never", "maybe", "shayad", "sorry", "wrong", "cancel", "pretended", "college", "someone", "her", "unless", "nope", "राहुल", "नहीं", "कल", "gestern", "não", "没有", "🤮", "roomie", "refused", "later", "almost", "vomited"]
        let letters = Array("abcdefghijklmnoprstuvyz")
        for s in good {
            let parts = s.components(separatedBy: " ")
            for at in 0...parts.count {
                for odd in [real.randomElement(using: &g)!, String((0..<Int.random(in: 6...9, using: &g)).map { _ in letters.randomElement(using: &g)! })] {
                    var p = parts
                    p.insert(odd, at: at)
                    let t = p.joined(separator: " "), names = Self.names + ["Thyronorm"]
                    XCTAssertEqual(marked(t, read(s, names) + [honest("my meds"), honest("thyronorm", nil, .skipped)], names), [], t)
                }
            }
        }
    }

    // MARK: Everyday sentences

    /// What an honest server makes of a sentence's medicines. The times it takes from it are given.
    private func read(_ s: String, _ names: [String]) -> [SayEntry] {
        let times = ["Took vitamin D after breakfast": "after breakfast", "Took metformin with breakfast": "with breakfast", "Took thyronorm just now": "just now", "Took thyronorm 10 minutes ago": "10 minutes ago", "Took thyronorm at 9": "at 9",
                     "Took thyronorm this morning": "this morning", "Took thyronorm before breakfast": "before breakfast", "Already took thyronorm today": "today"]
        func said(_ word: String) -> String { s.replacingOccurrences(of: " but ", with: ",").components(separatedBy: ",").first { $0.lowercased().contains(word) }?.trimmingCharacters(in: .whitespaces) ?? s }
        let low = s.lowercased(), named = names.map { $0 == "Vitamin D3" ? "vitamin D" : $0.lowercased() }.filter { low.contains($0.lowercased()) }
        let all = SayMatch.tokens(s).first { SayWords.every.contains($0) } ?? "meds"
        return (named.isEmpty ? [all] : named).map { n in
            var e = honest(n, times[s])
            e.said = said(n.lowercased())
            return e
        }
    }

    /// The sentence of the UI tests, at any hour they may run: the magnesium is logged, the iron asks.
    func testTheSampleSentence() throws {
        let read = SayRead(entries: [honest("magnesium"), honest("iron")])
        for hour in 0...23 {
            let rows = SayPlan.rows(read, facts(SaySamples.sentence, ["Magnesium", "Iron bisglycinate", "Iron with folic acid"], hour: hour))
            XCTAssertEqual(rows.map(\.state), [.sure, .asking], "at \(hour)")
        }
    }

    static let everyday = [
            "Took my meds",
            "Took my morning meds",
            "Took thyronorm",
            "Took my thyronorm",
            "I took my thyronorm",
            "Just took thyronorm",
            "Took thyronorm with water",
            "Had breakfast and took my meds",
            "Had breakfast, took thyronorm",
            "Had poha and chai, took thyronorm",
            "Took thyronorm, had two eggs and toast",
            "Took vitamin D after breakfast",
            "Took thyronorm and metformin",
            "Took my thyronorm, metformin and vitamin D",
            "Took thyronorm, need to buy milk",
            "Took my meds and went for a walk",
            "Took thyronorm, walked 30 minutes",
            "Woke up late, took thyronorm",
            "Woke up at 7, took thyronorm, had coffee",
            "Took my meds, weight 73.4",
            "Weight 73.4, took thyronorm",
            "Weight is 73.4 kg, took my thyronorm",
            "BP 120/80, took my meds",
            "Sugar 98 fasting, took metformin",
            "Had idli sambar and filter coffee, took metformin",
            "Had oats with milk and banana, took my vitamin D",
            "Had an omelette and two slices of toast, took metformin",
            "Drank two glasses of water and took thyronorm",
            "Took metformin with breakfast",
            "Took vitamin D with milk",
            "Meds done",
            "Meds taken",
            "Thyronorm taken",
            "Finished my meds",
            "Done with my morning meds",
            "Morning meds done",
            "All meds taken",
            "Took all my meds",
            "Took my tablets for the day",
            "Took my pills",
            "Ok took my meds",
            "Yes, took my meds",
            "I have taken my meds",
            "I've had my vitamin D",
            "Already took thyronorm today",
            "Took thyronorm just now",
            "Took thyronorm 10 minutes ago",
            "Took thyronorm at 9",
            "Took thyronorm this morning",
            "Paid the electricity bill, took my meds",
            "Did yoga for 20 minutes, took vitamin D",
            "Went to the gym, did squats 3x10 at 40 kg, took vitamin D",
            "Ran 5 km, had a protein shake, took vitamin D",
            "20 minutes on the treadmill, took my meds",
            "Took my meds, buy eggs and bread",
            "Took my meds, remind me to pay the rent",
            "Took thyronorm, remind me at 6 to water the plants",
            "Had lunch, took metformin",
            "Had a sandwich for breakfast, took metformin",
            "Slept well, took thyronorm",
            "Had a headache, took my meds",
            "Feeling good today, took my meds",
            "Read 20 pages, took vitamin D",
            "Meditated for 10 minutes and took my meds",
            "Showered, had breakfast, took meds",
            "Reached office, took my meds",
            "Took thyronorm, ordered groceries",
            "Finished breakfast, took metformin",
            "Skipped breakfast, took thyronorm",
            "Skipped breakfast but took my thyronorm",
            "Took the thyronorm",
            "Took a vitamin D",
            "Took my vitamin D tablet",
            "Took one metformin",
            "Took thyronorm before breakfast",
            "Took thyronorm on an empty stomach",
            "Drank coffee then took thyronorm",
            "Coffee, toast, thyronorm taken",
            "Cooked dinner, took my meds",
            "Got groceries and took my meds",
            "dawai le li",
            "maine dawai le li",
            "subah ki dawai le li",
            "thyronorm le li",
            "maine thyronorm kha li",
            "nashta kiya aur dawai li",
            "nashta karke dawai li",
            "chai pi aur thyronorm li",
            "khana khaya, dawai li",
            "poha khaya aur metformin le li",
            "do roti aur dal khayi, dawai le li",
            "aaj ki dawai le li",
            "abhi abhi thyronorm li",
            "haan dawai le li",
            "gym gaya, vitamin d li",
            "sab dawaiyan le li",
            "nashte ke baad metformin li",
            "doodh ke saath vitamin d li",
            "दवाई ले ली",
            "मैंने दवाई ले ली",
            "नाश्ता किया और दवाई ली",
            "चाय पी, दवाई ली",
            "सुबह की दवाई ले ली",
    ]

    /// How many of them need no question. Written down before the word lists were, and not chosen by
    /// what passes: a change that makes the app ask much more often shows here.
    func testMostEverydaySentencesNeedNoQuestion() {
        let names = ["Thyronorm", "Metformin", "Vitamin D3"]
        let asked = Self.everyday.filter { s in
            let e = read(s, names), all = SayWords.every.contains(e[0].name)
            let hour = s.contains("lunch") ? 13 : s.contains("dinner") ? 21 : 9
            return marked(s, e, names, hour: hour).count != (all ? names.count : e.count)
        }
        XCTAssertLessThan(asked.count * 10, Self.everyday.count, asked.joined(separator: " | "))
    }

    // MARK: Any sentence, any answer

    /// Sentences put together at random, each read in every wrong way: a mark needs the medicine, or a
    /// word for all of them, and a verb of taking between the same two commas.
    func testNoAnswerEverMarksWhatWasNotSaid() {
        var g = SeededRandom(seed: 26)
        let subjects = ["", "", "I", "mom", "maine", "papa ne", "Rahul", "we", "she"], verbs = ["took", "had", "bought", "finished", "didn't take", "forgot", "le li", "nahi li", "skipped", "saw", "need", "stopped", "will take", "ran out of", ""]
        let things = ["vitamin D", "metformin", "omega", "my meds", "dawai", "lunch", "a nap", "coffee", "everything", "vitamin C", "eggs", "the bus"], ends = ["", "", "at 9", "today", "maybe", "back", "with milk", "instead of omega", "for mom"]
        let joins = [", ", " and ", ". ", " ", " but ", " aur "]
        let allWords = ["meds", "dawai"], taking = ["took", "had", "le li"], names = ["vitamin d": "Vitamin D3", "metformin": "Metformin", "omega": "Omega-3"]
        var sure = 0
        for _ in 0..<450 {
            var s = ""
            for n in 0..<Int.random(in: 1...3, using: &g) {
                let v = verbs.randomElement(using: &g)!, t = things.randomElement(using: &g)!
                let hindi = v == "le li" || v == "nahi li"
                let part = [subjects.randomElement(using: &g)!, hindi ? t : v, hindi ? v : t, ends.randomElement(using: &g)!].filter { !$0.isEmpty }.joined(separator: " ")
                s += (n == 0 ? "" : joins.randomElement(using: &g)!) + part
            }
            let clauses = s.lowercased().components(separatedBy: CharacterSet(charactersIn: ",."))
            var may: Set<String> = []
            for c in clauses where taking.contains(where: { " \(c) ".contains(" \($0) ") }) {
                for (word, name) in names where c.contains(word) { may.insert(name) }
                if allWords.contains(where: c.contains) { may.formUnion(Self.names) }
            }
            let all = answers(s), right = ["vitamin D", "metformin", "omega", "my meds", "dawai"].filter { s.contains($0) }.flatMap { n in [SayEntry.Status.done, .skipped].map { SayEntry(kind: .dose, name: n, status: $0) } }
            for _ in 0..<12 {
                let entries = (0..<Int.random(in: 1...3, using: &g)).map { _ in (Bool.random(using: &g) ? right.randomElement(using: &g) : nil) ?? all.randomElement(using: &g)! }
                let m = marked(s, entries)
                sure += m.count
                XCTAssertTrue(Set(m.map { $0.replacingOccurrences(of: "skip:", with: "") }).isSubset(of: m.contains { $0.hasPrefix("skip:") } ? Set(Self.names) : may), "«\(s)» marked \(m)")
                XCTAssertEqual(Set(m).count, m.count, "twice: «\(s)»")
                for skip in m where skip.hasPrefix("skip:") { XCTAssertTrue(s.contains("skipped"), "«\(s)» skipped \(skip)") }
            }
        }
        XCTAssertGreaterThan(sure, 40, "the test must meet sentences that are marked too")
    }

    func testWildNumbersInAnAnswer() {
        for v in [1e30, -1e30, 0, -5, 1e9, 0.0001] {
            for kind in [SayEntry.Kind.meal, .dose, .workout, .body, .habit, .bill, .shopping, .stock, .reminder, .countdown, .note] {
                for measure in ["weight", "blood_pressure", "glucose", "pulse", "temperature", ""] {
                    let e = SayEntry(kind: kind, name: "vitamin D", measure: measure, amount: v, amount2: v, minutes: v, km: v, incline: v, sets: v, reps: v, load: v)
                    var f = facts("took vitamin D, weight 73, squats 40 10, 20 minutes on the treadmill")
                    f.exercises = [.init(id: "goblet-squat", name: "Vitamin D squat", measure: .weightReps, yours: true), .init(id: "db.Walking_Treadmill", name: "Treadmill", measure: .minutes, machine: true)]
                    f.items = [.init(name: "Vitamin D drops", medical: true, quantity: 3, unit: "tablets")]
                    f.meds[0].stock = 5
                    _ = SayPlan.rows(SayRead(entries: [e]), f)
                }
            }
        }
    }
}
