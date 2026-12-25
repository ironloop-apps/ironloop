import XCTest
@testable import Ironloop

/// The server's answer treated as hostile: whatever it says, a medicine is marked without a question
/// only when the sentence itself says it was taken.
final class SayTakenTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c }
    private func at(_ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: h, minute: m))! }
    private static let names = ["Vitamin D3", "Metformin", "Omega-3"]

    /// All due at nine, said at ten past.
    private func facts(_ sentence: String, _ names: [String] = names) -> SayFacts {
        var f = SayFacts(said: at(9, 10), now: at(9, 10), sentence: sentence, calendar: cal)
        f.meds = names.map { .init(name: $0, schedule: MedSchedule(times: [540], weekdays: [], start: at(0).addingTimeInterval(-86_400 * 30), end: nil), addedAt: at(0).addingTimeInterval(-86_400 * 30)) }
        return f
    }

    /// The medicines marked, or skipped, without a question.
    private func marked(_ sentence: String, _ entries: [SayEntry], _ names: [String] = names) -> [String] {
        let f = facts(sentence, names)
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
                  "Vitamin D bhi le li thi", "Had poha and coffee, took my vitamin D, 20 minutes on the treadmill", "had two idlis and sambar took my vitamin d walked twenty minutes on the treadmill remind me to call mom", "took vitamin D with milk",
                  "Woke up late, took vitamin D after breakfast", "took omega and vitamin D", "took omega, vitamin D and metformin", "omega aur vitamin d dono le li", "didn't sleep well. Took vitamin D.", "called mom, took my vitamin D", "I did take vitamin D",
                  "Took vitamin D, buy eggs", "took 1 vitamin D", "took a vitamin D tablet", "poha khaya aur vitamin d li", "Took my vitamin D & had tea"] {
            let words = s.contains("after breakfast") ? "after breakfast" : nil
            var all = [honest("vitamin D", words)]
            // The server's clauses, where there is no comma to tell them apart.
            if s.contains("walked") {
                all[0].said = "took my vitamin d"
                all.append(SayEntry(kind: .workout, said: "walked twenty minutes on the treadmill", name: "treadmill"))
                all.append(SayEntry(kind: .reminder, said: "remind me to call mom", name: "call mom", status: .planned))
            }
            XCTAssertTrue(marked(s, all).contains("Vitamin D3"), s)
        }
        for s in ["Took my meds", "Had all my medicines", "I took my pills", "dawai le li", "maine dawai kha li", "saari dawaiyan le li", "दवाई ले ली", "मैंने दवाई ली", "सारी दवाइयाँ खा लीं", "meds taken"] {
            let name = SayMatch.tokens(s).first { SayTaken.every.contains($0) } ?? "meds"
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
