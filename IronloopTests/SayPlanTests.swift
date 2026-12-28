import XCTest
@testable import Ironloop

/// What one sentence becomes. The entries are what the server sends back; everything else is
/// decided here. Saturday 26 December 2026, ten past nine, unless a test says otherwise.
final class SayPlanTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c }
    private func at(_ day: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))! }
    private var nine: Date { at(26, 9) }

    private func med(_ name: String, _ times: [Int] = [9], marks: [Date: SayFacts.Mark] = [:], units: Int = 1, stock: Int? = nil) -> SayFacts.Med {
        .init(name: name, schedule: MedSchedule(times: times.map { $0 * 60 }, weekdays: [], start: at(1, 0), end: nil), addedAt: at(1, 0), units: units, stock: stock, marks: marks)
    }

    private func facts(_ sentence: String, said: Date? = nil, now: Date? = nil, _ change: (inout SayFacts) -> Void = { _ in }) -> SayFacts {
        let said = said ?? at(26, 9, 10)
        var f = SayFacts(said: said, now: now ?? said, sentence: sentence, calendar: cal)
        f.lists = [.init(key: "inbox", name: "Inbox"), .init(key: "todo", name: "To-do"), .init(key: "shopping", name: "Shopping"), .init(key: "idea", name: "Ideas"), .init(key: "reminder", name: "Reminders")]
        change(&f)
        return f
    }

    private func rows(_ entries: [SayEntry], _ f: SayFacts) -> [SayRow] { SayPlan.rows(SayRead(entries: entries), f) }

    private func dose(_ name: String, match: String = "", _ status: SayEntry.Status = .done, words: String? = nil, at: String? = nil, amount: Double? = nil, said: String = "") -> SayEntry {
        SayEntry(kind: .dose, said: said, name: name, match: match, status: status, time_words: words, at: at, amount: amount)
    }

    /// The dose a row marks without asking.
    private func marked(_ r: SayRow) -> (med: UUID, time: Date, at: Date, what: SayAction.Dose)? {
        guard r.state == .sure, case let .dose(m, t, a, w)? = r.action else { return nil }
        return (m, t, a, w)
    }

    /// No row may touch a medicine by itself.
    private func assertAsksOrRests(_ r: SayRow, _ note: String = "", line: UInt = #line) {
        XCTAssertNil(marked(r), note, line: line)
        XCTAssertNotEqual(r.state, .sure, note, line: line)
        XCTAssertNil(r.action, note, line: line)
    }

    // MARK: The sentence it was built for

    func testOneSentenceLogsEverythingInIt() {
        let s = "Had poha and coffee, took my vitamin D, 20 minutes on the treadmill, weight 73.2, buy eggs"
        let d3 = med("Vitamin D3")
        let f = facts(s) {
            $0.meds = [d3, med("Omega-3", [9, 21])]
            $0.exercises = [.init(id: "db.Walking_Treadmill", name: "Treadmill", measure: .minutes, machine: true, yours: true)]
            $0.lastWeight = 73.6
        }
        let r = rows([
            SayEntry(kind: .meal, said: "Had poha and coffee", name: "Poha and coffee"),
            dose("vitamin D", match: "Vitamin D3", said: "took my vitamin D"),
            SayEntry(kind: .workout, said: "20 minutes on the treadmill", name: "treadmill", match: "Treadmill", minutes: 20),
            SayEntry(kind: .body, said: "weight 73.2", name: "weight", measure: "weight", amount: 73.2),
            SayEntry(kind: .shopping, said: "buy eggs", name: "eggs", status: .planned),
        ], f)
        XCTAssertEqual(r.map(\.state), Array(repeating: .sure, count: 5))
        XCTAssertEqual(r.map(\.area), ["meals", "meds", "gym", "body", "lists"])
        XCTAssertEqual(r[0].action, .meal(title: "Poha and coffee", slot: .breakfast, date: f.said, eaten: true))
        XCTAssertEqual(r[1].action, .dose(med: d3.id, time: nine, at: f.said, .take))
        XCTAssertEqual(r[2].action, .workout(SayWorkout(exerciseID: "db.Walking_Treadmill", reps: 20, end: f.said, duration: 1200)))
        XCTAssertEqual(r[3].action, .body(.weight, 73.2, nil, date: f.said))
        XCTAssertEqual(r[4].action, .shopping("eggs"))
    }

    // MARK: Medicines

    func testTheDoseDueNow() {
        let omega = med("Omega-3", [9, 21])
        for (said, slot) in [(at(26, 8, 31), nine), (at(26, 10, 59), nine), (at(26, 20, 45), at(26, 21)), (at(26, 22), at(26, 21))] {
            let r = rows([dose("omega")], facts("took my omega", said: said) { $0.meds = [omega] })[0]
            XCTAssertEqual(marked(r)?.time, slot)
            XCTAssertEqual(marked(r)?.at, said)
        }
    }

    func testOutsideItsTimeItAsks() {
        let f = facts("took my vitamin D", said: at(26, 13)) { $0.meds = [med("Vitamin D3")] }
        let r = rows([dose("vitamin D", match: "Vitamin D3")], f)[0]
        XCTAssertEqual(r.state, .asking)
        XCTAssertEqual(r.choices.map(\.action), [.dose(med: f.meds[0].id, time: nine, at: f.said, .take)])
        // The evening one is far off: it isn't even offered.
        let twice = facts("took my omega", said: at(26, 13)) { $0.meds = [med("Omega-3", [9, 21])] }
        XCTAssertEqual(rows([dose("omega")], twice)[0].choices.count, 1)
    }

    func testAlreadyTakenIsNeverMarkedAgain() {
        for said in [at(26, 9, 40), at(26, 10, 50)] {
            let f = facts("took my vitamin D", said: said) { $0.meds = [med("Vitamin D3", marks: [nine: .taken(at(26, 9, 5))])] }
            let r = rows([dose("vitamin D", match: "Vitamin D3")], f)[0]
            XCTAssertEqual(r.state, .nothing)
            assertAsksOrRests(r)
        }
    }

    /// Twice in one sentence, or read twice: one dose.
    func testNeverTwoDosesFromOneSentence() {
        let f = facts("took vitamin D and my meds, vitamin D") { $0.meds = [med("Vitamin D3")] }
        let r = rows([dose("vitamin D"), dose("vitamin D"), dose("my meds")], f)
        XCTAssertEqual(r.filter { marked($0) != nil }.count, 1)
        XCTAssertEqual(r[1].state, .nothing)
    }

    /// The late morning dose was marked minutes ago; the midday one is due now.
    func testASecondDoseWithinTheHourAsks() {
        let f = facts("took metformin", said: at(26, 13, 5)) { $0.meds = [med("Metformin", [9, 13], marks: [nine: .taken(at(26, 12, 50))])] }
        let r = rows([dose("metformin")], f)[0]
        XCTAssertEqual(r.state, .asking)
        XCTAssertEqual(r.choices.count, 1)
    }

    func testTwoSimilarNamesAsk() {
        for (words, names, count) in [
            ("metformin", ["Metformin", "Metformin SR"], 2),
            ("vitamin D", ["Vitamin D3", "Vitamin D3 60K"], 2),
            ("vitamin", ["Vitamin D3", "Vitamin B12"], 2),
            ("vitamin b", ["Vitamin B12", "Vitamin B6"], 2),
            ("telma 40", ["Telma 40", "Telma H 40"], 2),
        ] {
            let f = facts("took my \(words)") { $0.meds = names.map { med($0) } }
            // Whatever the server picked: it can't know either.
            for match in [""] + names {
                let r = rows([dose(words, match: match)], f)[0]
                assertAsksOrRests(r, words)
                XCTAssertEqual(r.state, .asking, words)
                XCTAssertEqual(r.choices.count, count, words)
                XCTAssertEqual(Set(r.choices.compactMap(\.name)), Set(names), words)
            }
        }
    }

    func testTheNameThatFitsIsEnough() {
        let names = ["Vitamin D3", "Vitamin B12", "Omega-3", "Dolo 650", "Thyronorm 50"]
        for (words, want) in [("vitamin D", 0), ("vitamin d3", 0), ("D3", 0), ("b12", 1), ("B 12", 1), ("omega3", 2), ("omega 3", 2), ("omega", 2), ("dolo", 3), ("thyronorm tablet", 4), ("vitamin D ki goli", 0)] {
            let f = facts("took \(words)") { $0.meds = names.map { med($0) } }
            XCTAssertEqual(marked(rows([dose(words)], f)[0])?.med, f.meds[want].id, words)
        }
    }

    /// Another strength, another letter, a slip of the tongue or the server's own idea: never marked.
    func testACloseNameIsNotEnough() {
        for (words, name) in [("vitamin C", "Vitamin D3"), ("vitamin A", "Vitamin D3"), ("vitamin A tablet", "Vitamin D3"), ("metformin 500", "Metformin 1000"), ("omega 6", "Omega-3"), ("metfromin", "Metformin"), ("thyro", "Thyronorm"), ("sugar tablet", "Metformin"), ("BP ki goli", "Amlodipine")] {
            let f = facts("took my \(words)") { $0.meds = [med(name)] }
            for match in ["", name] { assertAsksOrRests(rows([dose(words, match: match)], f)[0], "\(words) for \(name)") }
        }
        // It says so when the name it means isn't the one said.
        let f = facts("took my sugar tablet") { $0.meds = [med("Metformin")] }
        XCTAssertEqual(rows([dose("sugar tablet", match: "Metformin")], f)[0].choices.first?.name, "Metformin")
    }

    /// Two of one name, told apart by the strength.
    func testSameNameTwoStrengths() {
        var low = med("Metformin", [9]), high = med("Metformin", [9])
        low.dose = "500 mg"
        high.dose = "1000 mg"
        func say(_ words: String) -> SayRow { rows([dose(words)], facts("took \(words)") { $0.meds = [low, high] })[0] }
        XCTAssertEqual(marked(say("metformin 500"))?.med, low.id)
        XCTAssertEqual(say("metformin").shown(now: nine).choices.map(\.title), say("metformin").choices.map { c in (c.name ?? "") + ", " + self.nine.formatted(date: .omitted, time: .shortened) })
        XCTAssertEqual(say("metformin").choices.compactMap(\.name), ["Metformin 500 mg", "Metformin 1000 mg"])
    }

    /// The server tidied up what was said: only the words from the sentence count.
    func testANameNeverSaidDoesNotCount() {
        let f = facts("took my vitamin") { $0.meds = [med("Vitamin D3"), med("Vitamin B12")] }
        let r = rows([dose("Vitamin D3", match: "Vitamin D3")], f)[0]
        XCTAssertEqual(r.state, .asking)
        XCTAssertEqual(r.choices.count, 2)
    }

    func testNotTakenIsNeverTaken() {
        for s in ["didn't take my vitamin D", "forgot vitamin D", "vitamin D nahi li", "vitamin D lena bhool gaya", "I have not taken vitamin D", "missed my vitamin D", "haven't had vitamin D yet",
                  "didn't take omega and vitamin D", "vitamin D aur omega nahi li", "will take vitamin D later", "need to take vitamin D", "take vitamin D at 9", "did I take vitamin D?", "vitamin D lunga",
                  "mom took her vitamin D", "gave papa his vitamin D", "vitamin D, omega, didn't take either"] {
            let f = facts(s) { $0.meds = [med("Vitamin D3"), med("Omega-3")] }
            for status in [SayEntry.Status.done, .missed, .planned] {
                let r = rows([dose("vitamin D", match: "Vitamin D3", status)], f)[0]
                assertAsksOrRests(r, s)
            }
        }
    }

    /// Named and nothing more: it may just as well be on the way to the shop.
    func testOnlyTheNameAsks() {
        let f = facts("vitamin D, eggs") { $0.meds = [med("Vitamin D3")] }
        XCTAssertEqual(rows([dose("vitamin D", match: "Vitamin D3")], f)[0].state, .asking)
        let g = facts("had poha, coffee, vitamin D") { $0.meds = [med("Vitamin D3")] }
        XCTAssertEqual(rows([dose("vitamin D", match: "Vitamin D3")], g)[0].state, .asking, "a list of food, then a medicine")
    }

    /// One that was forgotten: the sentence isn't plain any more, so the other one is asked about too.
    func testTakenBesideForgotten() {
        for s in ["took vitamin D and forgot omega", "took vitamin D but forgot the omega", "forgot omega, took vitamin D", "vitamin D le li, omega bhool gaya", "didn't sleep well. Took vitamin D"] {
            let f = facts(s) { $0.meds = [med("Vitamin D3"), med("Omega-3")] }
            let r = rows([dose("vitamin D"), dose("omega", .missed)], f)
            XCTAssertEqual(r[0].state, .asking, s)
            XCTAssertEqual(r[0].choices.first?.action, .dose(med: f.meds[0].id, time: nine, at: f.said, .take), s)
            assertAsksOrRests(r[1], s)
        }
    }

    func testForgottenAsksAndSkippedSkips() {
        let f = facts("forgot my vitamin D", said: at(26, 13)) { $0.meds = [med("Vitamin D3")] }
        let forgot = rows([dose("vitamin D", .missed)], f)[0]
        XCTAssertEqual(forgot.state, .asking)
        XCTAssertEqual(forgot.choices.map(\.action), [.dose(med: f.meds[0].id, time: nine, at: f.said, .skip), .dose(med: f.meds[0].id, time: nine, at: f.said, .take)])

        let g = facts("skipped my vitamin D") { $0.meds = [med("Vitamin D3")] }
        XCTAssertEqual(marked(rows([dose("vitamin D", .skipped)], g)[0])?.what, .skip)
        // Not the next one, unless you say so.
        let early = facts("skipping vitamin D today", said: at(26, 7)) { $0.meds = [med("Vitamin D3")] }
        XCTAssertEqual(rows([dose("vitamin D", .skipped)], early)[0].state, .asking)
    }

    /// The time belongs to the other one, or was overlooked: which dose it was is asked.
    func testATimeFromElsewhereInTheSentenceAsks() {
        let pair = [med("Vitamin D3", [9, 21]), med("Omega-3", [9, 21])]
        func say(_ s: String, _ words: String?, said: Date) -> SayRow { rows([dose("vitamin D", words: words)], facts(s, said: said) { $0.meds = pair })[0] }
        XCTAssertEqual(say("took vitamin D, took omega last night", "last night", said: at(26, 9, 10)).state, .asking)
        XCTAssertEqual(say("took vitamin D last night", nil, said: at(26, 9, 10)).state, .asking)
        XCTAssertEqual(say("took vitamin D at 9", nil, said: at(26, 9, 10)).state, .asking)
        for s in ["This morning, took vitamin D", "this morning I took omega and vitamin D", "took vitamin D this morning"] {
            XCTAssertEqual(marked(say(s, "this morning", said: at(26, 13)))?.time, nine, s)
        }
        XCTAssertNotNil(marked(say("took vitamin D, had poha this morning", nil, said: at(26, 9, 10))))
        for s in ["mom skipped her vitamin D", "will skip vitamin D"] {
            assertAsksOrRests(rows([dose("vitamin D", .skipped)], facts(s) { $0.meds = [med("Vitamin D3")] })[0], s)
        }
    }

    /// Read as taken, though the sentence has a "not" in it.
    func testANotNearbyIsAskedAbout() {
        let f = facts("took vitamin D not omega") { $0.meds = [med("Vitamin D3"), med("Omega-3")] }
        let r = rows([dose("vitamin D")], f)[0]
        XCTAssertEqual(r.question, "Did you take it?")
        XCTAssertEqual(r.choices.map(\.action), [.dose(med: f.meds[0].id, time: nine, at: f.said, .take), .dose(med: f.meds[0].id, time: nine, at: f.said, .skip)])
    }

    func testMarkedTakenButYouSayYouDidnt() {
        let f = facts("didn't take my vitamin D") { $0.meds = [med("Vitamin D3", marks: [nine: .taken(at(26, 9, 1))])] }
        let r = rows([dose("vitamin D", .missed)], f)[0]
        XCTAssertEqual(r.state, .asking)
        XCTAssertEqual(r.choices.count, 2)
        guard case let .dose(_, time, _, what) = r.choices[0].action else { return XCTFail() }
        XCTAssertEqual(time, nine)
        XCTAssertEqual(what, .undo)
    }

    func testSkippedThenTakenAsks() {
        let f = facts("took my vitamin D") { $0.meds = [med("Vitamin D3", marks: [nine: .skipped])] }
        XCTAssertEqual(rows([dose("vitamin D")], f)[0].state, .asking)
    }

    func testYesterdaysDoseAfterMidnight() {
        let night = med("Atorvastatin", [22])
        // Half past eleven's dose, taken at a quarter past twelve: due, and last night's.
        let f = facts("took my atorvastatin", said: at(26, 23, 45).addingTimeInterval(900)) { $0.meds = [night] }
        XCTAssertNil(marked(rows([dose("atorvastatin")], f)[0]))
        let g = facts("took my atorvastatin", said: at(27, 0, 10)) { $0.meds = [med("Atorvastatin", [23])] }
        XCTAssertEqual(marked(rows([dose("atorvastatin")], g)[0])?.time, at(26, 23))
        // Later than that it asks, and offers last night's only.
        let h = facts("took my atorvastatin", said: at(27, 1)) { $0.meds = [night] }
        let r = rows([dose("atorvastatin")], h)[0]
        XCTAssertEqual(r.choices.map(\.action), [.dose(med: night.id, time: at(26, 22), at: h.said, .take)])
        // "Tonight" says which.
        let i = facts("took my atorvastatin tonight", said: at(27, 1)) { $0.meds = [night] }
        XCTAssertEqual(marked(rows([dose("atorvastatin", words: "tonight")], i)[0])?.time, at(26, 22))
        // "Yesterday" at half past midnight can be two days.
        let j = facts("took atorvastatin yesterday", said: at(27, 0, 30)) { $0.meds = [night] }
        let two = rows([dose("atorvastatin", words: "yesterday")], j)[0]
        XCTAssertEqual(two.state, .asking)
        XCTAssertEqual(two.choices.count, 2)
    }

    func testTimeWordsPickTheDose() {
        let omega = med("Omega-3", [9, 21])
        func at(_ words: String, _ said: Date) -> SayRow {
            rows([dose("omega", words: words)], facts("took omega \(words)", said: said) { $0.meds = [omega] })[0]
        }
        let r = at("this morning", self.at(26, 13))
        XCTAssertEqual(marked(r)?.time, nine)
        XCTAssertEqual(marked(r)?.at, nine, "the dose's own time, as only the morning is known")
        // Another day is asked about, and the right dose offered.
        XCTAssertEqual(at("last night", self.at(26, 13)).state, .asking)
        XCTAssertEqual(at("last night", self.at(26, 13)).choices.map(\.action), [.dose(med: omega.id, time: self.at(25, 21), at: self.at(25, 21), .take)])
        XCTAssertEqual(marked(at("at 9:30", self.at(26, 13)))?.at, self.at(26, 9, 30))
        // At ten in the evening "at 9" fits both, and both are open.
        XCTAssertEqual(at("at 9", self.at(26, 22)).state, .asking)
        XCTAssertEqual(at("at 9", self.at(26, 22)).choices.count, 2)
        // Two doses that day: which?
        XCTAssertEqual(at("yesterday", self.at(26, 13)).choices.count, 2)
        // Long before any dose.
        assertAsksOrRests(at("at 5 am", self.at(26, 13)))
    }

    /// The server's own time is good enough for a meal, not for a medicine.
    func testATimeWorkedOutElsewhereAsks() {
        let f = facts("took vitamin D when Sam came", said: at(26, 13)) { $0.meds = [med("Vitamin D3")] }
        XCTAssertEqual(rows([dose("vitamin D", words: "when Sam came", at: "2026-12-26T09:00")], f)[0].state, .asking)
        XCTAssertEqual(rows([dose("vitamin D", at: "2026-12-26T09:00")], f)[0].state, .asking)
    }

    func testMoreThanADoseAsks() {
        let f = facts("took 2 vitamin D") { $0.meds = [med("Vitamin D3")] }
        XCTAssertEqual(rows([dose("vitamin D", amount: 2)], f)[0].state, .asking)
        let two = facts("took 2 vitamin D") { $0.meds = [med("Vitamin D3", units: 2)] }
        XCTAssertNotNil(marked(rows([dose("vitamin D", amount: 2)], two)[0]))
    }

    func testAllOfThem() {
        let meds = [med("Vitamin D3"), med("Omega-3", [9, 21]), med("Cetirizine", [22])]
        for words in ["my meds", "medicines", "sab dawaiyan", "all my pills"] {
            let r = rows([dose(words)], facts("took \(words)") { $0.meds = meds })
            XCTAssertEqual(r.compactMap { marked($0)?.time }, [nine, nine], words)
        }
        // "Everything" may be lunch: asked about, in one question.
        let everything = rows([dose("everything")], facts("took everything") { $0.meds = meds })
        XCTAssertEqual(everything.map(\.state), [.asking])
        XCTAssertEqual(everything[0].answered(everything[0].choices[0]).compactMap { marked($0)?.time }, [nine, nine])
        // Said at one: the morning's are named, so they count; nothing else does.
        let late = rows([dose("morning meds", words: "morning")], facts("took my morning meds", said: at(26, 13)) { $0.meds = meds })
        XCTAssertEqual(late.compactMap { marked($0)?.time }, [nine, nine])
        let plain = rows([dose("my meds")], facts("took my meds", said: at(26, 13)) { $0.meds = meds })
        XCTAssertEqual(plain.map(\.state), [.asking])
        for s in ["didn't take my meds", "forgot my meds", "did I take my meds?"] {
            for r in rows([dose("my meds")], facts(s) { $0.meds = meds }) { assertAsksOrRests(r, s) }
        }
        // One tablet, two due.
        let one = rows([dose("my tablet")], facts("took my tablet") { $0.meds = meds })
        XCTAssertEqual(one.map(\.state), [.asking])
        XCTAssertEqual(one[0].choices.count, 2)
        XCTAssertNil(one[0].action)
        XCTAssertEqual(rows([dose("my vitamins")], facts("took my vitamins") { $0.meds = [med("Vitamin D3"), med("Vitamin B12"), med("Omega-3")] }).compactMap { marked($0) }.count, 2)
    }

    func testAMedicineYouDontHave() {
        let f = facts("took a paracetamol") {
            $0.meds = [med("Vitamin D3")]
            $0.items = [.init(name: "Paracetamol 650", medical: true, quantity: 12, unit: "tablets")]
        }
        let r = rows([dose("paracetamol")], f)[0]
        XCTAssertEqual(r.state, .asking)
        XCTAssertEqual(r.choices.first?.action, .stock(id: f.items[0].id, by: -1))
        // Never offers one of your medicines for it.
        let none = rows([dose("crocin")], facts("took a crocin") { $0.meds = [med("Vitamin D3")] })[0]
        XCTAssertEqual(none.state, .asking)
        XCTAssertFalse(none.choices.contains { if case .dose = $0.action { return true } else { return false } })
    }

    func testAMedicineAddedLaterHasNoEarlierDoses() {
        let f = facts("took vitamin D last night", said: at(26, 10)) {
            var m = med("Vitamin D3", [21])
            m.addedAt = at(26, 8)
            $0.meds = [m]
        }
        assertAsksOrRests(rows([dose("vitamin D", words: "last night")], f)[0])
    }

    /// Every hour of the day, every way of saying it: a dose is only ever marked by itself when it is
    /// open, near, and the only one.
    func testWhateverIsSaidWheneverOnlyOneOpenDoseIsMarked() {
        for h in 0..<24 {
            for taken in [false, true] {
                for words in [nil, "this morning", "tonight", "yesterday", "at 9", "at 9 pm", "last night", "abhi", "2 hours ago", "kal subah"] {
                    let said = at(26, h, 20)
                    let marks: [Date: SayFacts.Mark] = taken ? [nine: .taken(at(26, 9, 2)), at(25, 21): .taken(at(25, 21, 5))] : [:]
                    let f = facts("took omega \(words ?? "")", said: said) { $0.meds = [med("Omega-3", [9, 21], marks: marks)] }
                    for r in rows([dose("omega", words: words)], f) {
                        guard let m = marked(r) else { continue }
                        XCTAssertNil(marks[m.time], "\(words ?? "") at \(h)")
                        XCTAssertLessThanOrEqual(m.at, said)
                        XCTAssertLessThanOrEqual(m.time, said.addingTimeInterval(DoseWindow.early))
                        if words == nil { XCTAssertTrue(DoseWindow.isDue(m.time, at: said)) }
                    }
                }
            }
        }
    }

    // MARK: As the assistant really answers

    /// A long dictation without a comma: each clause speaks for itself.
    func testAnUnpunctuatedRambleKeepsItsPartsApart() {
        let s = "had two idlis and sambar took my vitamin d and omega walked twenty minutes on the treadmill one point six kilometres remind me to call the plumber at six"
        let f = facts(s) { $0.meds = [med("Vitamin D3"), med("Omega-3", [9, 21])]; $0.exercises = gym }
        let r = rows([
            SayEntry(kind: .meal, said: "had two idlis and sambar", name: "Idlis and sambar"),
            dose("vitamin d", match: "Vitamin D3", said: "took my vitamin d"), dose("omega", match: "Omega-3", said: "omega"),
            SayEntry(kind: .workout, said: "walked twenty minutes on the treadmill one point six kilometres", name: "treadmill", match: "Treadmill", minutes: 20, km: 1.6),
            SayEntry(kind: .reminder, said: "remind me to call the plumber at six", name: "Call the plumber", status: .planned, time_words: "at six", at: "2026-12-26T18:00"),
        ], f)
        // The plumber is somebody this doesn't know.
        XCTAssertEqual(r.map(\.state), [.sure, .asking, .sure, .sure])
        XCTAssertEqual(r[1].question, "Did you take all of these, \(SayText.mark(nine, .moment))? Vitamin D3 and Omega-3")
        XCTAssertEqual(r[1].answered(r[1].choices[0]).compactMap { marked($0)?.time }, [nine, nine])
        XCTAssertEqual(r.map(\.area), ["meals", "meds", "gym", "lists"])
    }

    /// One yes for doses of different times shows which they are.
    func testOneQuestionForSeveralShowsTheirTimes() {
        let s = "took omega last night, took vitamin d"
        let r = rows([dose("omega", words: "last night", said: "took omega last night"), dose("vitamin d", said: "took vitamin d")], facts(s) { $0.meds = [med("Vitamin D3"), med("Omega-3", [21])] })
        XCTAssertEqual(r.count, 1)
        XCTAssertTrue(r[0].question.contains("Omega-3 (\(SayText.mark(at(25, 21), .moment)))"), r[0].question)
        XCTAssertTrue(r[0].question.contains("Vitamin D3 (\(SayText.mark(nine, .moment)))"))
        // Twice the same one: two questions.
        let two = rows([dose("omega", words: "last night", said: "took omega last night"), dose("omega", words: "this morning", said: "omega this morning")], facts("took omega last night and omega this morning") { $0.meds = [med("Omega-3", [9, 21])] })
        XCTAssertEqual(two.count, 2)
    }

    func testOtherPeoplesWordsAndOtherThings() {
        // The "d" of "pan d nahi li" isn't vitamin D's.
        let f = facts("didn't take my omega, pan d nahi li, but I did take vitamin d") { $0.meds = [med("Vitamin D3"), med("Omega-3"), med("Pan D")] }
        let r = rows([dose("omega", .missed, said: "didn't take my omega"), dose("pan d", .missed, said: "pan d nahi li"), dose("vitamin d", said: "I did take vitamin d")], f)
        assertAsksOrRests(r[0])
        assertAsksOrRests(r[1])
        XCTAssertEqual(r[2].choices.first?.action, .dose(med: f.meds[0].id, time: nine, at: f.said, .take), "asked, as the sentence isn't plain")
        // A forgotten medicine says nothing about the bill after it.
        let bill = SayFacts.Bill(name: "Bijli", due: at(28, 0), status: .dueSoon(days: 2))
        let g = facts("omega bhool gaya, bijli ka bill bhar diya") { $0.meds = [med("Omega-3")]; $0.bills = [bill] }
        XCTAssertEqual(rows([dose("omega", .missed, said: "omega bhool gaya"), SayEntry(kind: .bill, said: "bijli ka bill bhar diya", name: "bijli ka bill")], g)[1].state, .sure)
    }

    /// The clause the server gives may leave out the very word that matters.
    func testWordsLeftOutOfTheClauseStillCount() {
        for (s, said) in [("I did not take vitamin d", "vitamin d"), ("never took vitamin d", "took vitamin d"), ("had poha didn't take vitamin d", "vitamin d"), ("vitamin d nahi li", "vitamin d"),
                          ("took vitamin d no I didn't", "took vitamin d"), ("took vitamin d and omega, actually no, only omega", "took vitamin d"), ("poha khaya vitamin d aur omega nahi li", "vitamin d")] {
            let f = facts(s) { $0.meds = [med("Vitamin D3"), med("Omega-3")] }
            assertAsksOrRests(rows([SayEntry(kind: .meal, said: "had poha", name: "poha"), dose("vitamin d", match: "Vitamin D3", said: said)], f)[1], s)
        }
    }

    /// "I think", "not sure", "shayad": whichever side noticed it.
    func testNotSureAsks() {
        let d3 = med("Vitamin D3")
        for (s, said) in [("I think I took my vitamin d in the morning but honestly not sure", "I think I took my vitamin d in the morning but honestly not sure"), ("shayad vitamin d le li", "vitamin d le li"),
                          ("took vitamin d maybe", "took vitamin d"), ("took vitamin d, not sure though", "took vitamin d, not sure though")] {
            for status in [SayEntry.Status.done, .unsure] {
                assertAsksOrRests(rows([dose("vitamin d", match: "Vitamin D3", status, said: said)], facts(s) { $0.meds = [d3] })[0], s)
            }
        }
        // Noticed by the server only.
        let r = rows([dose("vitamin d", .unsure), SayEntry(kind: .meal, name: "poha", status: .unsure)], facts("took vitamin d, had poha") { $0.meds = [d3] })
        XCTAssertEqual(r.map(\.state), [.asking, .asking])
        XCTAssertFalse(r[0].isHeldBack)
        // Two that share their words: each still counts.
        let meal = SayEntry(kind: .meal, said: "7 baje dal chawal khaya", name: "Dal chawal", time_words: "7 baje")
        let two = rows([meal, dose("omega", said: "omega aur vitamin d dono le li"), dose("vitamin d", said: "omega aur vitamin d dono le li")],
                       facts("aaj 7 baje dal chawal khaya aur omega aur vitamin d dono le li") { $0.meds = [d3, med("Omega-3")] })
        XCTAssertEqual(two.compactMap { marked($0) }.count, 2)
    }

    func testALateDoseIsOffered() {
        let night = med("Atorvastatin", [22])
        let f = facts("took atorvastatin around 1 am") { $0.meds = [night] }
        let r = rows([dose("atorvastatin", words: "around 1 am")], f)[0]
        XCTAssertEqual(r.state, .asking)
        XCTAssertEqual(r.choices.map(\.action), [.dose(med: night.id, time: at(25, 22), at: at(26, 1), .take)])
    }

    func testStillToTakeOrPay() {
        let f = facts("BP ki goli abhi baaki hai, raat wali dawaiyan baad mein, pay card a tomorrow") { $0.bills = [.init(name: "Card A", due: at(28, 0), status: .dueSoon(days: 2))] }
        let r = rows([dose("BP ki goli", .planned), dose("raat wali dawaiyan", .planned), SayEntry(kind: .bill, said: "pay card a tomorrow", name: "card a", match: "Card A", status: .planned, time_words: "tomorrow")], f)
        XCTAssertEqual(r.map(\.state), [.nothing, .nothing, .sure])
        XCTAssertEqual(r[2].action, .note(text: "Pay card a tomorrow", list: "reminder", remindAt: at(27, 9)))
    }

    func testSkippingOneMealSaysNothingAboutTheNext() {
        let f = facts("skipped breakfast entirely anyway lunch was rajma chawal at two and a chai at five", said: at(26, 21))
        let r = rows([SayEntry(kind: .meal, said: "skipped breakfast entirely", name: "Breakfast", status: .skipped), SayEntry(kind: .meal, said: "lunch was rajma chawal at two", name: "Rajma chawal", time_words: "at two", at: "2026-12-26T14:00", slot: "lunch"),
                      SayEntry(kind: .meal, said: "a chai at five", name: "Chai", time_words: "at five", at: "2026-12-26T17:00")], f)
        XCTAssertEqual(r[1].action, .meal(title: "Rajma chawal", slot: .lunch, date: at(26, 14), eaten: true))
        XCTAssertEqual(r[2].action, .meal(title: "Chai", slot: .snack, date: at(26, 17), eaten: true))
    }

    // MARK: Meals

    func testMealsLandAtTheirTime() {
        func meal(_ s: String, _ e: SayEntry, _ said: Date) -> SayAction? { rows([e], facts(s, said: said))[0].action }
        XCTAssertEqual(meal("had dosa for breakfast", SayEntry(kind: .meal, name: "Dosa", slot: "breakfast"), at(26, 13)), .meal(title: "Dosa", slot: .breakfast, date: nine, eaten: true))
        XCTAssertEqual(meal("had pizza yesterday evening", SayEntry(kind: .meal, name: "Pizza", time_words: "yesterday evening"), at(26, 13)), .meal(title: "Pizza", slot: .snack, date: at(25, 18), eaten: true))
        XCTAssertEqual(meal("kal raat biryani khayi", SayEntry(kind: .meal, name: "Biryani", time_words: "kal raat"), at(26, 13)), .meal(title: "Biryani", slot: .dinner, date: at(25, 21), eaten: true))
        XCTAssertEqual(meal("had poha", SayEntry(kind: .meal, name: "Poha", slot: "breakfast"), at(26, 20)), .meal(title: "Poha", slot: .dinner, date: at(26, 20), eaten: true), "breakfast was never said")
        XCTAssertEqual(meal("lunch at 2, rajma rice", SayEntry(kind: .meal, name: "Rajma rice", time_words: "at 2", slot: "lunch"), at(26, 16)), .meal(title: "Rajma rice", slot: .lunch, date: at(26, 14), eaten: true))
        XCTAssertEqual(meal("pasta for dinner tonight", SayEntry(kind: .meal, name: "Pasta", status: .planned, time_words: "tonight", slot: "dinner"), at(26, 13)), .meal(title: "Pasta", slot: .dinner, date: at(26, 20), eaten: false))
    }

    /// A time nobody said doesn't move anything.
    func testAnInventedTimeIsIgnored() {
        let f = facts("had dosa", said: at(26, 13))
        XCTAssertEqual(rows([SayEntry(kind: .meal, name: "Dosa", at: "2026-12-26T09:00")], f)[0].action, .meal(title: "Dosa", slot: .lunch, date: f.said, eaten: true))
    }

    func testMealsNotEatenAreNotLogged() {
        for (s, status) in [("skipped lunch", SayEntry.Status.skipped), ("didn't have lunch", .missed), ("want to make pasta sometime", .planned)] {
            guard case .note? = rows([SayEntry(kind: .meal, said: s, name: "Lunch", status: status)], facts(s))[0].action else { return XCTFail(s) }
        }
        XCTAssertEqual(rows([SayEntry(kind: .meal, name: "Lunch")], facts("didn't have lunch"))[0].state, .asking)
    }

    func testAPlannedMealIsTickedAndARepeatAsks() {
        let plan = SayFacts.Named(name: "Dal tadka", date: at(26, 20)), had = SayFacts.Named(name: "Poha", date: at(26, 9, 5))
        let f = facts("had dal tadka and poha", said: at(26, 21)) { $0.planned = [plan] }
        XCTAssertEqual(rows([SayEntry(kind: .meal, name: "dal tadka")], f)[0].action, .mealEaten(id: plan.id))
        XCTAssertEqual(rows([SayEntry(kind: .meal, name: "poha")], facts("had poha") { $0.eaten = [had] })[0].state, .asking)
        XCTAssertEqual(rows([SayEntry(kind: .meal, name: "poha")], facts("had poha", said: at(26, 13)) { $0.eaten = [had] })[0].state, .sure)
    }

    // MARK: Body

    private func reading(_ s: String, _ measure: String?, _ a: Double?, _ b: Double? = nil, unit: String? = nil, last: Double? = 73.1) -> SayRow {
        rows([SayEntry(kind: .body, said: s, name: s, measure: measure, amount: a, amount2: b, unit: unit)], facts(s) { $0.lastWeight = last })[0]
    }

    func testReadings() {
        XCTAssertEqual(reading("weight 73.2", "weight", 73.2).action, .body(.weight, 73.2, nil, date: at(26, 9, 10)))
        XCTAssertEqual(reading("vajan 73.2", "weight", 73.2).state, .sure)
        XCTAssertEqual(reading("bp 128 over 84", "blood_pressure", 128, 84).action, .body(.bloodPressure, 128, 84, date: at(26, 9, 10)))
        XCTAssertEqual(reading("fever 101.3", "temperature", 101.3).action, .body(.temperature, 38.5, nil, date: at(26, 9, 10)))
        XCTAssertEqual(reading("fasting sugar 5.6 mmol", "glucose", 5.6, unit: "mmol/L").action, .body(.glucose, 101, nil, date: at(26, 9, 10)))
        XCTAssertEqual(reading("weight 161 pounds", "weight", 161, unit: "pounds").action, .body(.weight, 73.0, nil, date: at(26, 9, 10)))
    }

    /// Numbers that could be something else, or were heard wrong.
    func testNumbersInDoubtAsk() {
        let bare = reading("73.2", "weight", 73.2)
        XCTAssertEqual(bare.state, .asking, "nothing says it is a weight")
        XCTAssertEqual(bare.choices.first?.action, .body(.weight, 73.2, nil, date: at(26, 9, 10)))
        let many = reading("just 72", "", 72)
        XCTAssertEqual(many.choices.compactMap(\.name), ["Weight", "Pulse", "Blood sugar"])
        XCTAssertEqual(reading("weight 161", "weight", 161).choices.map(\.action), [.body(.weight, 73.0, nil, date: at(26, 9, 10)), .body(.weight, 161, nil, date: at(26, 9, 10))])
        XCTAssertEqual(reading("weight 63.2", "weight", 63.2).state, .asking, "ten kilos since last time")
        XCTAssertEqual(reading("weight seventy three point two", "weight", 73.2).state, .asking, "worked out, not said")
        XCTAssertEqual(reading("bp 128", "blood_pressure", 128).state, .nothing)
        XCTAssertEqual(reading("bp 84 over 128", "blood_pressure", 84, 128).state, .nothing)
        XCTAssertEqual(reading("weight 732", "weight", 732).state, .nothing)
        guard case .note? = reading("the number was 3", "", 3).action else { return XCTFail() }
    }

    // MARK: Gym

    private var gym: [SayFacts.Exercise] {
        [.init(id: "db.Walking_Treadmill", name: "Treadmill", aliases: ["walking", "running"], measure: .minutes, machine: true, yours: true, lastReps: 25),
         .init(id: "db.Trail_Running_Walking", name: "Trail Running/Walking", measure: .minutes),
         .init(id: "db.Bicycling_Stationary", name: "Exercise Bike", measure: .minutes, machine: true), .init(id: "db.Bicycling", name: "Bicycling", measure: .minutes),
         .init(id: "goblet-squat", name: "Goblet Squat", measure: .weightReps, yours: true, lastReps: 10, lastWeight: 16),
         .init(id: "barbell-back-squat", name: "Barbell Back Squat", measure: .weightReps),
         .init(id: "barbell-bench-press", name: "Barbell Bench Press", measure: .weightReps, yours: true, lastWeight: 40),
         .init(id: "push-up", name: "Push-up", measure: .reps), .init(id: "plank", name: "Plank", measure: .seconds)]
    }

    private func move(_ s: String, _ change: (inout SayEntry) -> Void, _ more: (inout SayFacts) -> Void = { _ in }) -> SayRow {
        var e = SayEntry(kind: .workout, said: s)
        change(&e)
        return rows([e], facts(s, said: at(26, 19)) { $0.exercises = gym; more(&$0) })[0]
    }

    func testCardio() {
        let r = move("30 min treadmill 3.2 km at 4% incline") { $0.name = "treadmill"; $0.minutes = 30; $0.km = 3.2; $0.incline = 4 }
        XCTAssertEqual(r.action, .workout(SayWorkout(exerciseID: "db.Walking_Treadmill", reps: 30, km: 3.2, incline: 4, end: at(26, 19), duration: 1800)))
        // The time said is when it began.
        let earlier = move("20 minutes on the treadmill at 7 am") { $0.name = "treadmill"; $0.minutes = 20; $0.time_words = "at 7 am" }
        guard case let .workout(w)? = earlier.action else { return XCTFail() }
        XCTAssertEqual(w.end, at(26, 7, 20))
        XCTAssertEqual(move("did the treadmill") { $0.name = "treadmill" }.choices.map(\.title), ["25 min", "20 min", "30 min"])
        XCTAssertEqual(move("32 km in 20 minutes on the treadmill") { $0.name = "treadmill"; $0.minutes = 20; $0.km = 32 }.state, .asking)
        XCTAssertEqual(move("cycled 30 minutes") { $0.name = "cycled"; $0.minutes = 30 }.choices.compactMap(\.name), ["Exercise Bike", "Bicycling"])
        XCTAssertEqual(move("20 minutes on the treadmill") { $0.name = "treadmill"; $0.minutes = 20 } _: { $0.workoutOpen = true }.choices.count, 2)
        let not = move("didn't do the treadmill today") { $0.name = "treadmill"; $0.minutes = 20 }
        guard case .note? = not.action else { return XCTFail() }
        let other = move("played badminton for an hour") { $0.name = "badminton"; $0.minutes = 60 }
        guard case .note? = other.action else { return XCTFail() }
    }

    func testLifting() {
        let r = move("3 sets of 10 goblet squats at 16 kg") { $0.name = "goblet squats"; $0.sets = 3; $0.reps = 10; $0.load = 16; $0.load_unit = "kg" }
        XCTAssertEqual(r.action, .workout(SayWorkout(exerciseID: "goblet-squat", reps: 10, sets: 3, weight: 16, end: at(26, 19), duration: 450)))
        XCTAssertEqual(move("squats 3x10 at 16 kg") { $0.name = "squats"; $0.sets = 3; $0.reps = 10; $0.load = 16; $0.load_unit = "kg" }.title, "Goblet Squat", "the one you do")
        XCTAssertEqual(move("10 pushups") { $0.name = "push ups"; $0.reps = 10 }.title, "Push-up")
        XCTAssertEqual(move("10 pull ups", { $0.name = "pull ups"; $0.reps = 10 }) {
            $0.exercises = [.init(id: "db.Weighted_Pull_Ups", name: "Weighted Pull Ups", measure: .weightReps), .init(id: "pull-up", name: "Pull-up", measure: .reps)]
        }.title, "Pull-up")
        XCTAssertEqual(move("10 push ups") { $0.name = "push ups"; $0.reps = 10 }.state, .sure)
        XCTAssertEqual(move("plank for 1 minute") { $0.name = "plank"; $0.minutes = 1 }.shown(now: at(26, 19)).detail, "60 sec")
        XCTAssertEqual(move("goblet squats 10 reps") { $0.name = "goblet squats"; $0.reps = 10 }.question, "With how much weight?")
    }

    /// Numbers nobody said are never logged by themselves, and the buttons say all of it.
    func testLiftingAsksForWhatWasNotSaid() {
        func squat(_ s: String, sets: Double? = nil, reps: Double? = nil, load: Double? = nil) -> SayRow {
            move(s) { $0.name = "goblet squats"; $0.sets = sets; $0.reps = reps; $0.load = load; $0.load_unit = "kg" }
        }
        let reps = squat("goblet squats at 16 kg", sets: 3, reps: 10, load: 16)
        XCTAssertEqual(reps.question, "How many reps?")
        XCTAssertTrue(reps.choices.allSatisfy { $0.title.hasPrefix("3 × ") }, "\(reps.choices.map(\.title))")
        XCTAssertEqual(squat("goblet squats 10 reps", reps: 10, load: 16).question, "With how much weight?")
        XCTAssertEqual(squat("goblet squats 10 reps", reps: 10, load: 0).question, "With how much weight?")
        XCTAssertEqual(squat("goblet squats 10 reps without weight", reps: 10, load: 0).state, .sure)
        let sets = squat("goblet squats 10 reps at 16 kg", sets: 3, reps: 10, load: 16)
        XCTAssertEqual(sets.question, "How many sets?")
        XCTAssertEqual(sets.choices.compactMap { c -> Int? in if case let .workout(w) = c.action { return w.sets } else { return nil } }, [1, 3])
        XCTAssertEqual(squat("three sets of ten goblet squats at 16 kg", sets: 3, reps: 10, load: 16).state, .sure, "said in words")
        XCTAssertEqual(move("did a plank") { $0.name = "plank"; $0.minutes = 1 }.question, "How long?")
    }

    /// "Bench 40 10": the weight and the reps can't be told apart.
    func testWeightOrReps() {
        for (load, reps) in [(40.0, 10.0), (10, 40), (nil, nil)] as [(Double?, Double?)] {
            let r = move("bench press 40 10") { $0.name = "bench press"; $0.load = load; $0.reps = reps }
            XCTAssertEqual(r.state, .asking)
            XCTAssertEqual(r.choices.compactMap { c -> [Double]? in if case let .workout(w) = c.action { return [w.weight, Double(w.reps)] } else { return nil } }, [[40, 10], [10, 40]])
        }
        for s in ["bench press 40 kg 10", "bench press 10 reps 40", "bench press 40 x 10", "bench press 10 at 40"] {
            XCTAssertEqual(move(s) { $0.name = "bench press"; $0.load = 40; $0.reps = 10 }.state, .sure, s)
        }
    }

    // MARK: Habits

    func testHabits() {
        let water = SayFacts.Habit(name: "Drink 3 L water"), read = SayFacts.Habit(name: "Read 10 pages"), stretch = SayFacts.Habit(name: "Stretch 10 min", done: [cal.startOfDay(for: nine)])
        func tick(_ s: String, _ name: String, match: String = "", _ status: SayEntry.Status = .done, words: String? = nil, amount: Double? = nil, _ unit: String? = nil, said: Date? = nil) -> SayRow {
            rows([SayEntry(kind: .habit, said: s, name: name, match: match, status: status, time_words: words, amount: amount, unit: unit)], facts(s, said: said) { $0.habits = [water, read, stretch] })[0]
        }
        let today = cal.startOfDay(for: nine)
        XCTAssertEqual(tick("did my reading", "reading", match: "Read 10 pages").action, .habit(id: read.id, day: today))
        XCTAssertEqual(tick("drank 3 litres of water", "water", amount: 3, "litres").action, .habit(id: water.id, day: today))
        XCTAssertEqual(tick("drank 2 glasses of water", "water", amount: 2, "glasses").state, .asking)
        XCTAssertEqual(tick("drank water", "water").state, .asking)
        XCTAssertEqual(tick("read 5 pages", "read", amount: 5, "pages").state, .asking)
        XCTAssertEqual(tick("read 12 pages", "read", amount: 12, "pages").state, .sure)
        XCTAssertEqual(tick("stretched", "stretched", match: "Stretch 10 min").state, .nothing, "already ticked")
        XCTAssertEqual(tick("didn't read", "read", match: "Read 10 pages").state, .nothing)
        XCTAssertEqual(tick("read yesterday", "read", words: "yesterday").action, .habit(id: read.id, day: cal.startOfDay(for: at(25, 9))))
        XCTAssertEqual(tick("finished my book", "book", match: "Read 10 pages").state, .asking, "the server's idea, not your words")
        XCTAssertEqual(tick("read", "read", said: at(27, 0, 20)).choices.count, 2, "which day, after midnight")
        guard case .note? = tick("did yoga", "yoga").action else { return XCTFail() }
    }

    // MARK: Bills

    func testBills() {
        let a = SayFacts.Bill(name: "Card A", due: at(29, 0), status: .dueSoon(days: 3)), b = SayFacts.Bill(name: "Card B", due: at(24, 0), status: .overdue(days: 2))
        let power = SayFacts.Bill(name: "Electricity", due: at(20, 0), status: .paid), film = SayFacts.Bill(name: "Streaming", due: at(28, 0), status: .dueSoon(days: 2), autoPays: true)
        let insurance = SayFacts.Bill(name: "Bike insurance", due: cal.date(byAdding: .day, value: 90, to: at(26, 0))!, status: .later(days: 90))
        func paid(_ s: String, _ name: String, match: String = "") -> SayRow { rows([SayEntry(kind: .bill, said: s, name: name, match: match)], facts(s) { $0.bills = [a, b, power, film, insurance] })[0] }
        XCTAssertEqual(paid("paid card A", "card A").action, .bill(id: a.id, due: a.due, paidAt: at(26, 9, 10)))
        XCTAssertEqual(paid("paid my card", "card", match: "Card A").choices.map(\.action), [.bill(id: a.id, due: a.due, paidAt: at(26, 9, 10)), .bill(id: b.id, due: b.due, paidAt: at(26, 9, 10))])
        XCTAssertEqual(paid("bijli ka bill bhar diya", "bijli", match: "Card B").state, .asking)
        XCTAssertEqual(paid("paid electricity", "electricity").state, .nothing)
        XCTAssertEqual(paid("paid streaming", "streaming").state, .nothing)
        XCTAssertEqual(paid("paid bike insurance", "bike insurance").state, .asking)
        XCTAssertEqual(paid("didn't pay card A", "card A").state, .nothing)
        guard case .note? = paid("paid the plumber 500", "plumber").action else { return XCTFail() }
    }

    // MARK: Lists, stock, dates

    func testShopping() {
        let f = facts("buy eggs, milk and eggs") { $0.shopping = [.init(name: "Buy Milk", date: nine)] }
        let r = rows(["eggs", "milk", "eggs"].map { SayEntry(kind: .shopping, name: $0, status: .planned) }, f)
        XCTAssertEqual(r.map(\.state), [.sure, .nothing, .nothing])
        // Bought: off the list.
        XCTAssertEqual(rows([SayEntry(kind: .stock, name: "milk", status: .bought)], facts("bought milk") { $0.shopping = f.shopping })[0].action, .gotIt([f.shopping[0].id]))
        XCTAssertEqual(rows([SayEntry(kind: .shopping, name: "milk", status: .done)], facts("bought milk") { $0.shopping = f.shopping })[0].action, .gotIt([f.shopping[0].id]))
    }

    func testStock() {
        let soap = SayFacts.Item(name: "Dish soap", quantity: 1, unit: "bottle"), paste = SayFacts.Item(name: "Toothpaste", quantity: 3, unit: "tubes"), para = SayFacts.Item(name: "Paracetamol 650", medical: true, quantity: 12, unit: "tablets")
        func home(_ s: String, _ name: String, _ status: SayEntry.Status, _ amount: Double? = nil, _ unit: String? = nil) -> SayRow {
            rows([SayEntry(kind: .stock, said: s, name: name, status: status, amount: amount, unit: unit)], facts(s) {
                $0.items = [soap, paste, para]
                var d = med("Vitamin D3", stock: 3); d.lastRefill = 60
                $0.meds = [d, med("Omega-3")]
            })[0]
        }
        XCTAssertEqual(home("opened a new pack of toothpaste", "toothpaste", .opened).action, .stock(id: paste.id, by: -1))
        XCTAssertEqual(home("bought 2 toothpaste", "toothpaste", .bought, 2).action, .stock(id: paste.id, by: 2))
        XCTAssertEqual(home("opened the last dish soap", "dish soap", .opened).choices.map(\.title), ["1", "0"])
        XCTAssertEqual(home("finished the dish soap", "dish soap", .finished).action, .stock(id: soap.id, by: -1))
        XCTAssertEqual(home("finished the paracetamol", "paracetamol", .finished).action, .stock(id: para.id, by: -12))
        XCTAssertEqual(home("bought a strip of paracetamol", "paracetamol", .bought, 1, "strip").state, .asking, "a strip is how many tablets?")
        XCTAssertEqual(home("bought 15 tablets of paracetamol", "paracetamol", .bought, 15, "tablets").action, .stock(id: para.id, by: 15))
        // A new pack of a scheduled medicine: how many are in it decides when it runs out.
        XCTAssertEqual(home("opened a new pack of vitamin D", "vitamin D", .opened, 1, "pack").choices.map(\.title), ["60", "10", "15"])
        XCTAssertEqual(home("opened a new pack of omega", "omega", .opened).state, .nothing, "not counted")
        XCTAssertEqual(home("bought 30 vitamin D3", "vitamin D3", .bought, 30).state, .sure)
        // Strips hold as many as they hold.
        let strips = home("bought 2 strips of vitamin D3", "vitamin D3", .bought, 2, "strips")
        XCTAssertEqual(strips.state, .asking)
        XCTAssertEqual(strips.choices.map(\.title), ["120", "20", "30"])
        XCTAssertEqual(home("bought a strip of vitamin D3", "vitamin D3", .bought, 1, "strip").choices.map(\.title), ["60", "10", "15"])
        XCTAssertEqual(home("bought 2 strips of 15 vitamin D3", "vitamin D3", .bought, 15, "tablets").state, .asking)
        XCTAssertTrue(home("bought a strip of 30 vitamin D3", "vitamin D3", .bought, 30, "strip").choices.contains { $0.title == "30" })
        XCTAssertTrue(home("bought 200 ml of vitamin D3", "vitamin D3", .bought, 200, "ml").choices.contains { $0.title == "200" })
        guard case .note? = home("opened a new pack of coffee", "coffee", .opened).action else { return XCTFail() }
    }

    /// "Metformin 500" is its strength, not five hundred tablets.
    func testAStrengthIsNoCount() {
        func got(_ s: String, _ amount: Double, _ unit: String? = nil, dose: String = "500 mg") -> SayRow {
            rows([SayEntry(kind: .stock, said: s, name: "metformin", status: .bought, amount: amount, unit: unit)], facts(s) {
                var m = med("Metformin", stock: 3)
                m.dose = dose
                $0.meds = [m]
            })[0]
        }
        for r in [got("bought metformin 500", 500), got("bought metformin 500 mg", 500, "mg", dose: "")] {
            XCTAssertEqual(r.state, .asking)
            XCTAssertEqual(r.choices.map(\.title), ["10", "15", "30"])
        }
        XCTAssertEqual(got("bought 30 metformin 500", 30).state, .sure)
        XCTAssertEqual(got("bought 60 metformin 60", 60, dose: "60 mg").choices.map(\.title), ["10", "60", "15"])
    }

    func testRemindersAndCountdowns() {
        func one(_ s: String, _ e: SayEntry, _ change: (inout SayFacts) -> Void = { _ in }) -> SayRow { rows([e], facts(s, change))[0] }
        XCTAssertEqual(one("remind me to call mom at 6", SayEntry(kind: .reminder, name: "call mom", status: .planned, time_words: "at 6")).action, .note(text: "Call mom", list: "reminder", remindAt: at(26, 18)))
        XCTAssertEqual(one("remind me to call mom", SayEntry(kind: .reminder, name: "call mom", status: .planned)).action, .note(text: "Call mom", list: "reminder", remindAt: nil))
        let march = cal.date(from: DateComponents(year: 2027, month: 3, day: 12))!
        XCTAssertEqual(one("Goa trip on 12 March", SayEntry(kind: .countdown, name: "Goa trip", status: .planned, time_words: "on 12 March", at: "2027-03-12T00:00")).action, .countdown(title: "Goa trip", date: march, since: false, yearly: false))
        guard case .note? = one("Goa trip some day", SayEntry(kind: .countdown, name: "Goa trip", status: .planned)).action else { return XCTFail() }
        let cut = SayFacts.Named(name: "Last haircut", date: at(1, 0), since: true)
        XCTAssertEqual(one("got a haircut", SayEntry(kind: .countdown, name: "haircut", since: true), { $0.countdowns = [cut] }).action, .sinceAgain(id: cut.id, date: at(26, 0)))
        XCTAssertEqual(one("got a haircut", SayEntry(kind: .countdown, name: "haircut", since: true)).state, .asking)
        XCTAssertEqual(one("changed the filter", SayEntry(kind: .note, name: "changed the filter", list: "nowhere")).action, .note(text: "Changed the filter", list: "inbox", remindAt: nil))
    }

    func testANoteKeepsItsWordsUnlessTheNameIsAShortTitleForThem() {
        func text(_ sentence: String, _ e: SayEntry) -> String? {
            guard case let .note(t, _, _)? = rows([e], facts(sentence))[0].action else { return nil }
            return t
        }
        XCTAssertEqual(text("call the bank tomorrow", SayEntry(kind: .note, said: "call the bank tomorrow", name: "call the bank")), "Call the bank")
        let long = "the plumber said the boiler needs a new valve and the whole pipe run replaced before winter starts"
        XCTAssertEqual(text(long, SayEntry(kind: .note, said: long, name: "boiler")), "The plumber said the boiler needs a new valve and the whole pipe run replaced before winter starts")
        XCTAssertEqual(text("a\nb", SayEntry(kind: .note, said: "milk\neggs", name: "shopping")), "Milk\neggs")
        // An older server's word for a secret: the whole sentence, marked for the Vault.
        XCTAssertEqual(text("my pin is 4821", SayEntry(kind: .note, said: "", name: "Sensitive note, move to Vault")), "For the Vault: my pin is 4821")
        XCTAssertEqual(text("my pin is 4821", SayEntry(kind: .note, said: "pin", name: "Sensitive note — move to Vault")), "For the Vault: my pin is 4821")
        // The server's own mark is kept as it is.
        XCTAssertEqual(text("my pin is 4821", SayEntry(kind: .note, said: "", name: "For the Vault: my pin is 4821")), "For the Vault: my pin is 4821")
    }

    func testNothingUnderstoodStaysANote() {
        XCTAssertEqual(rows([], facts("hmm the thing with the door"))[0].action, .note(text: "Hmm the thing with the door", list: "inbox", remindAt: nil))
    }

    // MARK: Late

    /// Written offline last night, read this morning.
    func testSomethingOldAsksFirst() {
        let s = "had khichdi, took atorvastatin, weight 73.2, buy eggs, remind me to call mom at 11 pm"
        let f = facts(s, said: at(25, 22, 10), now: at(26, 9)) { $0.meds = [med("Atorvastatin", [22])]; $0.lastWeight = 73 }
        let r = rows([
            SayEntry(kind: .meal, name: "Khichdi"), dose("atorvastatin"), SayEntry(kind: .body, name: "weight", measure: "weight", amount: 73.2),
            SayEntry(kind: .shopping, name: "eggs", status: .planned), SayEntry(kind: .reminder, name: "call mom", status: .planned, time_words: "at 11 pm"),
        ], f)
        XCTAssertEqual(r.map(\.state), [.asking, .asking, .asking, .sure, .sure])
        // At the time it was said, and about the dose of that evening.
        XCTAssertEqual(r[0].choices.map(\.action), [.meal(title: "Khichdi", slot: .dinner, date: f.said, eaten: true)])
        XCTAssertEqual(r[1].choices.map(\.action), [.dose(med: f.meds[0].id, time: at(25, 22), at: f.said, .take)])
        // A reminder whose time is over doesn't ring, and doesn't get lost.
        XCTAssertEqual(r[4].action, .note(text: "Call mom", list: "reminder", remindAt: nil))
        XCTAssertFalse(SayPlan.isLate(said: at(26, 8), now: at(26, 9)))
    }

    /// A question from yesterday must not look like one about this morning.
    func testAnOldQuestionNamesItsDay() {
        let f = facts("forgot my vitamin D", said: at(25, 13)) { $0.meds = [med("Vitamin D3")] }
        let r = rows([dose("vitamin D", .missed)], f)[0]
        let clock = nine.formatted(date: .omitted, time: .shortened)
        func words(_ now: Date) -> [String] { let s = r.shown(now: now); return [s.question, s.choices[0].detail] }
        XCTAssertEqual(words(at(25, 13)), ["Not taken: the \(clock) dose stays open.", "Skipped · \(clock) dose"])
        XCTAssertEqual(words(at(26, 0, 5)), ["Not taken: the \(clock) dose from yesterday stays open.", "Skipped · \(clock) dose from yesterday"])
        XCTAssertFalse(words(at(28, 9)).joined().contains("yesterday"))
        XCTAssertFalse(words(at(28, 9))[0].contains("the \(clock) dose stays"))
        // "Now" is when it is tapped, not when the sentence was said.
        XCTAssertTrue(r.choices[1].atTap)
        guard case let .dose(_, time, taken, .take) = r.choices[1].chosen else { return XCTFail() }
        XCTAssertEqual(time, at(25, 9))
        XCTAssertGreaterThan(taken.timeIntervalSinceNow, -60)

        var card = Saying(text: "forgot my vitamin D", at: at(25, 13), phase: .done, rows: [r])
        XCTAssertNil(SayText.said(card, now: at(25, 20), calendar: cal))
        XCTAssertTrue(SayText.said(card, now: at(26, 9), calendar: cal)?.contains("yesterday") ?? false)
        card.late = true
        XCTAssertTrue(SayText.said(card, now: at(25, 20), calendar: cal)?.contains("today") ?? false)
        // Nothing to say today, no separator left over; anything else in the text is left alone.
        XCTAssertEqual(SayText.shown("Breakfast · " + SayText.mark(nine, .later), now: nine), "Breakfast")
        XCTAssertEqual(SayText.shown("a ⟨b⟩ · ⟨", now: nine), "a ⟨b⟩ · ⟨")
    }

    // MARK: Cards, Siri, cancelling

    func testCancelThat() {
        for s in ["cancel that", "Cancel that!", "undo that please", "Never mind.", "rehne do", "scratch that"] { XCTAssertTrue(SayShelf.isCancel(s), s) }
        for s in ["took vitamin D, no wait, cancel that", "cancel my gym membership", "cancel that order", "remind me to cancel that"] { XCTAssertFalse(SayShelf.isCancel(s), s) }

        var last = Saying(text: "had poha", at: at(26, 9), phase: .done, doneAt: at(26, 9))
        last.rows = [SayRow(area: "meals", title: "Poha", state: .logged)]
        let before = Saying(text: "buy eggs", at: at(26, 8), phase: .done, rows: last.rows, doneAt: at(26, 8))
        XCTAssertEqual(SayShelf.cancelled([before, last], now: at(26, 9, 5))?.id, last.id)
        XCTAssertNil(SayShelf.cancelled([before, last], now: at(26, 9, 30)), "too long ago to mean it")
        last.rows[0].state = .undone
        XCTAssertNil(SayShelf.cancelled([before, last], now: at(26, 9, 5)), "never the one before it")
        XCTAssertNil(SayShelf.cancelled([]))
    }

    func testCardsDontPileUp() {
        func card(_ minutesAgo: Double, _ state: SayRow.State) -> Saying {
            let t = nine.addingTimeInterval(-minutesAgo * 60)
            return Saying(text: "\(minutesAgo)", at: t, phase: .done, rows: [SayRow(area: "meals", title: "Poha", state: state)], doneAt: t)
        }
        let asks = card(600, .asking), waits = Saying(text: "w", at: nine.addingTimeInterval(-90_000), phase: .waiting)
        let all = [card(1, .logged), card(2, .logged), card(3, .logged), card(40, .logged), asks, waits]
        XCTAssertEqual(SayShelf.visible(all, now: nine).map(\.text), ["1.0", "2.0", "600.0", "w"])
        XCTAssertEqual(SayShelf.questions(all), 1)
        XCTAssertTrue(SayShelf.kept(all + [card(9000, .asking)], now: nine).count == 6)
        XCTAssertTrue(SayShelf.kept([Saying(text: "old", at: at(1, 0), phase: .waiting)], now: nine).count == 1, "never lost unread")
    }

    func testSiriSaysItInOneSentence() {
        let logged = SayRow(area: "meals", title: "Poha and coffee", state: .logged), dose = SayRow(area: "meds", title: "Vitamin D3", detail: "Taken · 9:00 AM dose", state: .logged)
        let ask = SayRow(area: "meds", title: "Iron", state: .asking, question: "Which one?")
        XCTAssertEqual(SayShelf.spoken([logged, dose, ask]), "Logged Poha and coffee and Vitamin D3 (taken, 9:00 AM dose); not logged yet: Iron, open Ironloop to settle it.")
        XCTAssertEqual(SayShelf.spoken([ask]), "Not logged yet: Iron, open Ironloop to settle it.")
        XCTAssertEqual(SayShelf.spoken([]), "Nothing to log in that.")
        XCTAssertNil(SayShelf.notice([logged]))
        XCTAssertEqual(SayShelf.notice([logged, ask])?.body, "Iron: Which one?")
    }

    func testSiriNeverReadsAHeldBackNoteAloud() {
        let secret = SayRow(area: "lists", title: CaptureSorting.vaultPrefix + "my pin is 4821", detail: "Inbox", state: .logged)
        let ask = SayRow(area: "lists", title: CaptureSorting.vaultPrefix + "card 1234", state: .asking, question: "Which list?")
        for text in [SayShelf.spoken([secret]), SayShelf.spoken([ask]), SayShelf.notice([ask])?.body ?? "", SayShelf.notice([ask])?.title ?? ""] {
            XCTAssertFalse(text.contains("4821") || text.contains("1234"), text)
        }
        XCTAssertEqual(SayShelf.spoken([secret]), "Logged For the Vault.")
        XCTAssertEqual(SayShelf.notice([ask])?.body, "For the Vault: Which list?")
    }

    func testAnswerFromTheServer() throws {
        let json = #"{"entries":[{"kind":"dose","said":"took my vitamin D","name":"vitamin D","match":"Vitamin D3","status":"done","time_words":"at 9","amount":1},{"kind":"teleport","said":"x","name":"x","match":"","status":"done"},{"kind":"note","said":"x","name":"x","match":"","status":"planned","list":"idea"}]}"#
        let read = try JSONDecoder().decode(SayRead.self, from: Data(json.utf8))
        XCTAssertEqual(read.entries.map(\.kind), [.dose, .note])
        XCTAssertEqual(read.entries[0].time_words, "at 9")
        XCTAssertThrowsError(try JSONDecoder().decode(SayRead.self, from: Data(#"{"error":"no"}"#.utf8)))
        // What is on file must come back as it was: an answer may be acted on days later.
        let s = Saying(text: "x", at: nine, phase: .done, rows: rows([dose("omega")], facts("took omega") { $0.meds = [med("Omega-3")] }), doneAt: nine)
        XCTAssertEqual(try JSONDecoder().decode(Saying.self, from: JSONEncoder().encode(s)), s)
    }

    /// Written by another version: the card may be gone, a sentence nobody has read yet never is.
    func testTheFileOutlivesAnUpdate() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SayStore(fileURL: folder.appendingPathComponent("Say/sayings.json"))
        XCTAssertEqual(store.load(), [])
        let all = [Saying(text: "had poha", at: nine, phase: .reading, answerID: "a"), Saying(text: "buy eggs", at: nine, phase: .waiting)]
        XCTAssertTrue(store.save(all))
        XCTAssertEqual(store.load(now: nine), all)
        let text = try String(contentsOf: store.fileURL, encoding: .utf8).replacingOccurrences(of: #""late":false"#, with: #""late":"never""#)
        try Data(text.utf8).write(to: store.fileURL)
        XCTAssertEqual(store.load(now: nine).map(\.text), ["had poha", "buy eggs"])
        XCTAssertEqual(store.load(now: nine).map(\.phase), [.waiting, .waiting])
        XCTAssertTrue(store.save([]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    /// The sentence the UI tests type.
    func testTheSample() throws {
        let f = facts(SaySamples.sentence) {
            $0.meds = [med("Magnesium"), med("Iron"), med("Iron with folic acid")]
            $0.exercises = gym
            $0.lastWeight = 73.1
        }
        let r = rows(try XCTUnwrap(SaySamples.read(SaySamples.sentence)).entries, f)
        XCTAssertEqual(r.map(\.state), [.sure, .sure, .asking, .sure, .sure, .sure])
        XCTAssertEqual(r[2].choices.count, 2)
        XCTAssertNil(SaySamples.read("buy eggs"))
    }

    func testSentencesWithPointsAndCommas() {
        XCTAssertNil(SayDoubt.about(nil, ["vitamin", "d"], in: SayDoubt.Sentence("weight 73.2, took vitamin d")))
        XCTAssertEqual(SayDoubt.about(nil, ["omega"], in: SayDoubt.Sentence("Took vitamin D. Omega nahi li.")), .denied)
        XCTAssertEqual(SayMatch.distance("metfromin", "metformin"), 1)
        XCTAssertEqual(SayMatch.distance("", "abc"), 3)
    }
}
