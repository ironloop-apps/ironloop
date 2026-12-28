import Foundation

/// Your own things as they are now, plain, so every decision can be tested without a database.
struct SayFacts {
    enum Mark: Equatable { case taken(Date), skipped }

    struct Med: Identifiable {
        var id = UUID()
        var name: String
        var dose = ""
        var schedule: MedSchedule
        var addedAt: Date
        var units = 1
        /// Nil when it isn't counted.
        var stock: Int?
        /// What you added last time.
        var lastRefill: Int?
        var marks: [Date: Mark] = [:]
    }

    struct Habit: Identifiable {
        var id = UUID()
        var name: String
        var weekdays: [Int] = []
        /// Starts of the days it is ticked.
        var done: Set<Date> = []
    }

    struct Bill: Identifiable {
        var id = UUID()
        var name: String
        var due: Date
        var status: DueStatus
        var autoPays = false
    }

    struct Exercise: Identifiable {
        var id: String
        var name: String
        var aliases: [String] = []
        var measure: Ironloop.Exercise.Measure
        var machine = false
        /// In your plan or your log.
        var yours = false
        var lastReps: Int?
        /// kg
        var lastWeight: Double?
    }

    struct Item: Identifiable {
        var id = UUID()
        var name: String
        var medical = false
        var quantity: Int
        var unit = ""
    }

    struct Named: Identifiable {
        var id = UUID()
        var name: String
        var date: Date
        var since = false
    }

    struct List { var key: String; var name: String }

    /// When it was said; every "now" is this moment.
    var said: Date
    /// When it is being logged.
    var now: Date
    var sentence: String
    var calendar = Calendar.current
    var meds: [Med] = []
    var habits: [Habit] = []
    var bills: [Bill] = []
    var exercises: [Exercise] = []
    var items: [Item] = []
    var countdowns: [Named] = []
    /// Meals eaten lately and planned for today.
    var eaten: [Named] = []
    var planned: [Named] = []
    /// Open entries on the shopping list.
    var shopping: [Named] = []
    var lists: [List] = [List(key: "inbox", name: "Inbox")]
    var lastWeight: Double?
    var gymUnit = WeightUnit.kg
    var workoutOpen = false
}

/// Turns what was read into rows: logged where nothing is in doubt, a question where something is.
struct SayPlan {
    /// From then on it asks before logging: a sentence written offline may be from yesterday.
    static let late: TimeInterval = 2 * 3600

    private let f: SayFacts
    private let sentence: SayDoubt.Sentence
    /// What the sentence itself says about medicines. The server's answer has no say in it.
    private let taken: SayTaken
    /// Which entry is being decided.
    private var entry = 0
    /// Doses this sentence already covers, so no dose is ever marked twice by it.
    private var claimed: Set<DoseSlot> = []
    private var ticked: Set<HabitSlot> = []
    private var listed: [String] = []

    private init(_ facts: SayFacts, _ entries: [SayEntry]) {
        f = facts
        sentence = SayDoubt.Sentence(facts.sentence, entries)
        taken = SayTaken(facts.sentence, names: facts.meds.map(Self.names), said: facts.said, calendar: facts.calendar)
    }

    static func rows(_ read: SayRead, _ facts: SayFacts) -> [SayRow] {
        let entries = read.entries.prefix(SayRead.most).map(\.sane)
        var plan = SayPlan(facts, entries)
        var rows = entries.indices.flatMap { i -> [SayRow] in
            plan.entry = i
            return plan.rows(for: entries[i])
        }
        rows = plan.together(rows)
        if rows.isEmpty { rows = [plan.note(facts.sentence, list: nil)] }
        return isLate(said: facts.said, now: facts.now) ? rows.map(asksFirst) : rows
    }

    static func isLate(said: Date, now: Date) -> Bool { now.timeIntervalSince(said) >= late }

    /// Said long ago: what goes into a log waits for your OK. Lists and notes don't mind the delay.
    private static func asksFirst(_ row: SayRow) -> SayRow { held(row, SayRow.stillLog) }

    private static func held(_ row: SayRow, _ question: String) -> SayRow {
        guard row.state == .sure, let action = row.action else { return row }
        switch action {
        case .shopping, .gotIt, .note, .countdown: return row
        default: break
        }
        var r = row
        r.state = .asking
        r.question = question
        r.choices = [.init(title: "Log it", action: action, detail: row.detail)]
        r.action = nil
        return r
    }

    private mutating func rows(for e: SayEntry) -> [SayRow] {
        guard e.status == .unsure else { return decide(e) }
        var plain = e
        plain.status = .done
        return decide(plain).map { Self.held($0, "You weren't sure. Log it?") }
    }

    private mutating func decide(_ e: SayEntry) -> [SayRow] {
        switch e.kind {
        case .meal: return [meal(e)]
        case .dose: return doses(e)
        case .workout: return [workout(e)]
        case .body: return [body(e)]
        case .habit: return [habit(e)]
        case .bill: return [bill(e)]
        case .shopping: return [shopping(e)]
        case .stock: return [stock(e)]
        case .reminder: return [reminder(e)]
        case .countdown: return [countdown(e)]
        case .note: return [note(noteText(e), list: e.list)]
        }
    }

    // MARK: Words

    // Marks, not words: see `SayText`.
    private func moment(_ d: Date) -> String { SayText.mark(d, .moment) }
    /// For what happens as it is said: silent that day, and with its time once the card is older.
    private func later(_ d: Date) -> String { SayText.mark(d, .later) }

    private func upper(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
    private func lines(_ parts: String...) -> String { parts.filter { !$0.isEmpty }.joined(separator: " · ") }

    /// The thing's own words, or failing that the part of the sentence.
    private func named(_ e: SayEntry) -> String {
        let n = e.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? e.said.trimmingCharacters(in: .whitespacesAndNewlines) : n
    }

    /// A note keeps its own words: the name stands for them only when it is a short title for them.
    /// A withheld secret ("For the Vault: …", or an older server's "Sensitive note") is the whole sentence, marked for the Vault.
    private func noteText(_ e: SayEntry) -> String {
        let n = e.name.trimmingCharacters(in: .whitespacesAndNewlines), said = e.said.trimmingCharacters(in: .whitespacesAndNewlines)
        // Held back by the server as a secret: the whole sentence, marked for the Vault.
        if CaptureSorting.isForVault(n) { return n }
        if n.lowercased().hasPrefix("sensitive note") { return CaptureSorting.vaultPrefix + f.sentence }
        if n.isEmpty || said.isEmpty { return named(e) }
        return CaptureSorting.title(n, for: said) ?? said
    }

    /// What the sentence itself holds against it.
    private func doubt(_ e: SayEntry) -> SayDoubt? {
        SayDoubt.about(entry, SayMatch.spoken(e.name, in: f.sentence), in: sentence, careful: e.kind == .dose)
    }

    private func when(_ e: SayEntry, ahead: Bool = false) -> SayWhen {
        SayTime.of(e, sentence: f.sentence, said: f.said, ahead: ahead, calendar: f.calendar)
    }

    private func has(_ words: Set<String>, in text: String) -> Bool { !words.isDisjoint(with: SayMatch.tokens(text)) }

    /// Whether this very number was said, not worked out from something else.
    private func wasSaid(_ v: Double) -> Bool {
        let text = f.sentence.replacingOccurrences(of: #"(?<=\d),(?=\d{2,3})"#, with: "", options: .regularExpression)
        let numbers = text.split { !($0.isNumber || $0 == ".") }.compactMap { Double($0.trimmingCharacters(in: CharacterSet(charactersIn: "."))) }
        return numbers.contains { abs($0 - v) < 0.0001 }
    }

    /// The same for a number that may have been a word: "three sets of ten", "teen set".
    private func wasCounted(_ v: Double) -> Bool {
        guard !wasSaid(v) else { return true }
        let words = SayMatch.tokens(f.sentence)
        return words.contains { SayWords.numbers[$0].map(Double.init) == v } || (v == 2 && words.contains("twice"))
    }

    // MARK: Notes and lists

    /// Where everything goes that fits nowhere else, so nothing said is lost.
    private func note(_ text: String, list key: String?) -> SayRow {
        let list = f.lists.first { $0.key == key } ?? f.lists.first { $0.key == "inbox" }
        let t = upper(text.trimmingCharacters(in: .whitespacesAndNewlines))
        return .sure("lists", t, list?.name ?? "Inbox", .note(text: t, list: list?.key ?? "inbox", remindAt: nil))
    }

    private mutating func shopping(_ e: SayEntry) -> SayRow {
        if [.done, .bought].contains(e.status) {
            var bought = e
            bought.status = .bought
            return stock(bought)
        }
        let name = named(e)
        if SayDoubt.about(entry, SayMatch.key(name), in: sentence) == .denied { return note(e.said.isEmpty ? name : e.said, list: nil) }
        if ShoppingLogic.alreadyListed(name, in: f.shopping.map(\.name) + listed) { return .nothing("lists", upper(name), "Already on the shopping list") }
        listed.append(name)
        return .sure("lists", upper(name), f.lists.first { $0.key == "shopping" }?.name ?? "Inbox", .shopping(name))
    }

    private func reminder(_ e: SayEntry) -> SayRow {
        let text = upper(named(e)), w = when(e, ahead: true)
        let list = f.lists.first { $0.key == "reminder" } ?? f.lists.first { $0.key == "inbox" }
        let key = list?.key ?? "inbox", name = list?.name ?? "Inbox"
        guard w.kind != .now else {
            return .sure("lists", text, "\(name) · no time set", .note(text: text, list: key, remindAt: nil))
        }
        guard w.at > f.now else {
            return .sure("lists", text, "\(name) · its time had passed", .note(text: text, list: key, remindAt: nil))
        }
        return .sure("lists", text, "Reminder \(SayText.mark(w.at, .full))", .note(text: text, list: key, remindAt: w.at))
    }

    // MARK: Meals

    private static let mealWords: Set<String> = [
        "breakfast", "brunch", "lunch", "dinner", "supper", "snack", "snacks", "nashta", "nashte", "naashta", "khana", "khane", "tiffin", "नाश्ता", "खाना",
    ].reduce(into: []) { $0.insert(SayMatch.tokens($1).joined()) }

    private func meal(_ e: SayEntry) -> SayRow {
        let title = upper(named(e))
        if e.status == .skipped || e.status == .missed { return note(e.said.isEmpty ? title : e.said, list: nil) }
        let ahead = e.status == .planned
        let doubt = self.doubt(e)
        let w = when(e, ahead: ahead)
        // Only a meal that was named: otherwise the time of day says which it was.
        let asked = has(Self.mealWords, in: f.sentence) ? e.slot.flatMap(MealSlot.init(rawValue:)) : nil
        if ahead {
            guard asked != nil || w.kind != .now else { return note(e.said.isEmpty ? title : e.said, list: nil) }
            let day = w.kind == .now ? f.said : w.at
            let slot = asked ?? .at(w.at, calendar: f.calendar)
            var date = w.kind == .clock ? w.at : MealLogic.time(slot: slot, day: day, now: f.said, calendar: f.calendar)
            if date < f.said { date = f.said }
            return .sure("meals", title, "Planned · \(slot.title)\(SayText.mark(date, .comma))",
                         .meal(title: title, slot: slot, date: date, eaten: false))
        }
        var slot = asked ?? .at(w.at, calendar: f.calendar), date = w.at
        if let asked, w.kind != .clock {
            // "Dosa for breakfast", said at noon.
            date = min(MealLogic.time(slot: asked, day: w.at, now: f.said, calendar: f.calendar), f.said)
        } else if w.kind == .day, !f.calendar.isDate(w.at, inSameDayAs: f.said) {
            slot = .lunch
        }
        let detail = lines(slot.title, date < f.now.addingTimeInterval(-1800) ? moment(date) : later(date))
        let action = SayAction.meal(title: title, slot: slot, date: date, eaten: true)
        if doubt == .denied || doubt == .question || doubt == .unsure {
            return .ask("meals", title, "Did you have it?", [.init(title: "Yes, log it", action: action, detail: detail)])
        }
        let key = MealLogic.key(title)
        if let again = f.eaten.first(where: { MealLogic.key($0.name) == key && abs($0.date.timeIntervalSince(date)) < 900 }) {
            return .ask("meals", title, "Already logged \(moment(again.date)). Once more?", [.init(title: "Yes, again", action: action, detail: detail)])
        }
        if let plan = f.planned.first(where: { MealLogic.key($0.name) == key && f.calendar.isDate($0.date, inSameDayAs: date) }) {
            return .sure("meals", plan.name, lines("From your plan", "eaten"), .mealEaten(id: plan.id))
        }
        return .sure("meals", title, detail, action)
    }

    // MARK: Medicines

    private static func names(_ m: SayFacts.Med) -> [String] { [m.name, "\(m.name) \(m.dose)"] }

    private struct Slot { var med: SayFacts.Med; var time: Date }

    /// Words that mean everything due, and no medicine in particular.
    private static let everything: Set<String> = SayWords.every.union(["med", "supplements", "everything", "doses", "goliya", "davai"])
    private static let single: Set<String> = SayWords.one.subtracting(["med"]).union(["supplement"])
    private static let vague: Set<String> = SayWords.small.union(SayWords.mine).union(SayWords.I).union(SayWords.ofDay).union(SayWords.set("कल नाश्ते खाने")).union([
        "my", "all", "the", "of", "both", "sab", "saari", "sari", "saare", "meri", "mera", "mere", "apni", "apna", "morning", "evening", "night", "afternoon", "subah", "shaam", "sham", "raat", "dopahar", "ki", "ka", "ke", "wali", "wala",
        "today", "todays", "aaj", "yesterday", "yesterdays", "daily", "usual", "regular", "breakfast", "lunch", "dinner", "bedtime", "a", "one", "ek",
    ])

    private func slots(_ med: SayFacts.Med, from: Date, to: Date) -> [Date] {
        let cal = f.calendar, first = cal.date(byAdding: .day, value: -1, to: from) ?? from
        var out: [Date] = [], day = cal.startOfDay(for: first)
        while day <= to {
            out += med.schedule.doses(on: day, calendar: cal)
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return out.filter { $0 >= from && $0 <= to && $0 >= med.addedAt.addingTimeInterval(-60) }
    }

    /// The doses a time can be about: due then, by the same rule as every "Took it" button, or
    /// within the part of the day that was named.
    private func near(_ med: SayFacts.Med, _ kind: SayWhen.Kind, _ r: SayWhen.Reading) -> [Date] {
        switch kind {
        case .now, .clock:
            return slots(med, from: r.at.addingTimeInterval(-DoseWindow.grace), to: r.at.addingTimeInterval(DoseWindow.early)).filter { DoseWindow.isDue($0, at: r.at) }
        case .part, .day:
            return slots(med, from: r.from, to: min(r.to, f.said.addingTimeInterval(DoseWindow.early)))
        }
    }

    private func isOpen(_ med: SayFacts.Med, _ t: Date) -> Bool { med.marks[t] == nil && !claimed.contains(DoseSlot(med: med.id, time: t)) }

    /// The time to note: the one said, or the dose's own when only the part of the day is known.
    private func takenAt(_ w: SayWhen, _ slot: Date) -> Date {
        switch w.kind {
        case .now: return f.said
        case .clock: return w.readings.min { abs($0.at.timeIntervalSince(slot)) < abs($1.at.timeIntervalSince(slot)) }?.at ?? f.said
        case .part, .day: return min(slot, f.said)
        }
    }

    /// With its strength where two share a name.
    private func name(of med: SayFacts.Med) -> String {
        f.meds.contains { $0.id != med.id && $0.name.caseInsensitiveCompare(med.name) == .orderedSame } ? "\(med.name) \(med.dose)" : med.name
    }

    private func doseLabel(_ t: Date) -> String { SayText.mark(t, .dose) }

    private func choice(_ s: Slot, _ w: SayWhen, _ what: SayAction.Dose, title: String? = nil, named: Bool = false) -> SayRow.Choice {
        let word = what == .take ? "Taken" : what == .skip ? "Skipped" : "Not taken"
        return .init(title: title ?? (named ? "\(name(of: s.med)), \(moment(s.time))" : SayText.mark(s.time, .Moment)),
                     action: .dose(med: s.med.id, time: s.time, at: what == .take ? takenAt(w, s.time) : f.said, what),
                     detail: "\(word) · \(doseLabel(s.time))", name: name(of: s.med))
    }

    private mutating func doses(_ given: SayEntry) -> [SayRow] {
        var e = given
        // Neither the name nor any word for medicines was said: the server made it up.
        let said = SayMatch.spoken(e.name, in: f.sentence), asAll = SayMatch.tokens(e.name.isEmpty ? e.said : e.name).filter { !Self.vague.contains($0) }
        let forAll = !asAll.isEmpty && asAll.allSatisfy { Self.everything.contains($0) || Self.single.contains($0) }
        if forAll ? !has(Self.everything.union(Self.single).union(["sab"]), in: f.sentence) : said.isEmpty && !SayMatch.key(e.name).isEmpty {
            return [.nothing("meds", "Medicines", "No medicine of yours was named, so nothing is marked")]
        }
        // "Took 2", whether the server noticed or not.
        if e.amount == nil, let i = f.meds.firstIndex(where: { m in Self.names(m).contains { SayMatch.fit(said, $0) == .words } }), let n = taken.count(for: i) { e.amount = Double(n) }
        // "My morning meds", when the server left out which.
        if forAll, (e.time_words ?? "").isEmpty { e.time_words = taken.partOfDay }
        // "Both": those two that are due, or it isn't clear which.
        let w = when(e), isClear = !taken.saysBoth || f.meds.filter { m in near(m, w.kind, w.readings[0]).contains { isOpen(m, $0) } }.count == 2
        return sorted(e).map { proven($0, e, isClear: isClear) }
    }

    /// Nothing is marked unless the sentence says so in its own words, see `SayTaken`: whatever came
    /// back from the server can only lead to a question.
    private mutating func proven(_ row: SayRow, _ e: SayEntry, isClear: Bool) -> SayRow {
        guard row.state == .sure, let action = row.action, case let .dose(id, time, _, what) = action else { return row }
        // Until four it is still the day before.
        func day(_ d: Date) -> Date { f.calendar.startOfDay(for: d.addingTimeInterval(-Double(SayTime.dayStarts) * 3600)) }
        if isClear, day(time) == day(f.said), let i = f.meds.firstIndex(where: { $0.id == id }), what != .undo, let claim = taken.says(what == .take ? .taken : .skipped, med: i, time: e.time_words) {
            let n = claim.count ?? f.meds[i].units
            if n == f.meds[i].units || SayMatch.tokens(f.meds[i].dose).contains(String(n)) { return row }
        }
        claimed.remove(DoseSlot(med: id, time: time))
        return .ask("meds", row.title, what == .take ? Self.didTake : Self.didSkip, [
            .init(title: "Yes, \(moment(time))", action: action, detail: row.detail, name: row.title),
        ])
    }

    private static let didTake = "Did you take it?", didSkip = "Did you skip it?", isThisIt = "Is this the dose?"

    /// "My meds", with twelve due and something unclear about the sentence: one question, not twelve. The
    /// same for several that were named. Only plain ones: "which dose?" can't be answered for all at once.
    private func together(_ all: [SayRow]) -> [SayRow] {
        var rows = all
        for question in [Self.didTake, Self.didSkip] {
            let same = rows.filter { $0.state == .asking && ($0.question == question || (question == Self.didTake && $0.question == Self.isThisIt)) && !$0.choices.isEmpty && !isNamedApart($0) }
            // Two doses of one medicine are better told apart.
            guard same.count > 1, Set(same.map(\.title)).count == same.count else { continue }
            let skip = question == Self.didSkip
            let sure = same.map { r -> SayRow in
                var s = SayRow.sure(r.area, r.choices[0].name ?? r.title, r.choices[0].detail, r.choices[0].action)
                s.id = r.id
                return s
            }
            // With the time, or a yes to last night's would be one unseen.
            let times = sure.map { Self.slot($0.action!)?.time ?? .distantPast }, isOneTime = Set(times).count == 1
            let names = zip(same, times).map { isOneTime ? $0.title : "\($0.title) (\(SayText.mark($1, .moment)))" }.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
            let one = SayRow.ask("meds", "\(same.count) medicines", "\(skip ? "Did you skip" : "Did you take") all of these\(isOneTime ? ", \(SayText.mark(times[0], .moment))" : "")? \(names)", [
                .init(title: "Yes, all of them", action: sure[0].action!, detail: "", rows: sure),
                .init(title: "Ask me one by one", action: sure[0].action!, detail: "", rows: same),
            ])
            let i = rows.firstIndex { $0.id == same[0].id } ?? 0
            rows = Array(rows[..<i]) + [one] + rows[i...].filter { r in !same.contains { $0.id == r.id } }
        }
        return rows
    }

    /// "My meds except metformin": that one is asked about by itself.
    private func isNamedApart(_ row: SayRow) -> Bool {
        guard let slot = row.choices.first.flatMap({ Self.slot($0.action) }), let i = f.meds.firstIndex(where: { $0.id == slot.med }) else { return false }
        return taken.namesApart(i)
    }

    private mutating func sorted(_ e: SayEntry) -> [SayRow] {
        var w = when(e)
        let said = SayMatch.tokens(e.name.isEmpty ? e.said : e.name)
        // A time that was overlooked, or one that belongs to something else in the sentence: ask.
        let about = said.filter { !Self.vague.contains($0) }
        if (e.time_words ?? "").isEmpty { if SayDoubt.hasTime(entry, about, in: sentence) { w.loose = true } }
        else if !SayDoubt.isAbout(entry, about, time: e.time_words ?? "", in: sentence) { w.loose = true }
        let content = said.filter { !Self.vague.contains($0) && !Self.everything.contains($0) && !Self.single.contains($0) }
        // "Took my meds", "morning medicines", "sab dawaiyan".
        if content.isEmpty, has(Self.everything.union(Self.single), in: said.joined(separator: " ")) {
            return allDoses(e, w, one: !has(Self.everything, in: said.joined(separator: " ")))
        }
        // "My vitamins": each of them, when there are several.
        if content == ["vitamins"], e.match.isEmpty {
            let all = f.meds.filter { SayMatch.fit(["vitamin"], $0.name) == .words }
            if all.count > 1 { return all.map { dose(e, w, of: [$0], sure: true) } }
        }
        let found = SayMatch.find(e, sentence: f.sentence, in: f.meds, names: Self.names)
        if found.items.isEmpty { return [strange(e, w)] }
        return [dose(e, w, of: found.items, sure: found.sure)]
    }

    /// A medicine that isn't in Meds.
    private func strange(_ e: SayEntry, _ w: SayWhen) -> SayRow {
        let name = upper(named(e))
        if e.status != .done { return .nothing("meds", name, e.status == .planned ? "Not marked: it sounds like you still have to take it" : "Not one of your medicines, so nothing is marked") }
        let took = [nil, .bare].contains(doubt(e))
        let keep = SayRow.Choice(title: "Keep as a note", action: .note(text: upper(e.said.isEmpty ? name : e.said), list: "inbox", remindAt: nil), detail: "Inbox")
        // One from the medicine cabinet, taken when needed.
        let words = SayMatch.spoken(e.name, in: f.sentence)
        let cabinet = f.items.filter { $0.medical && $0.quantity > 0 && SayMatch.fit(words, $0.name) == .words }
        if took, let item = cabinet.first, cabinet.count == 1 {
            let n = SafeNumber.whole(e.amount ?? 1, in: 1...50) ?? 1
            let left = max(0, item.quantity - n)
            return .ask("medCabinet", item.name, "Not on your schedule. Take \(n) off the medicine cabinet?",
                        [.init(title: "Yes, \(left) left", action: .stock(id: item.id, by: left - item.quantity), detail: "\(left) left"), keep])
        }
        // "BP ki goli", or "mom took hers, I had mine": a medicine for sure, but which?
        let pointing = !words.isEmpty && Set(words).isSubset(of: ["mine", "it", "that", "them", "same", "both", "wahi", "woh"])
        if pointing || has(Self.everything.union(Self.single).union(["dawa", "dawai", "goli"]), in: e.name + " " + e.said) {
            let due = f.meds.flatMap { m in near(m, w.kind, w.readings[0]).filter { isOpen(m, $0) }.map { Slot(med: m, time: $0) } }
            if took, !due.isEmpty, due.count <= 3 { return .ask("meds", name, "Which medicine is that?", due.map { choice($0, w, .take, named: true) }) }
            return .ask("meds", name, "It isn't clear which medicine, so nothing is marked.", [keep])
        }
        return .ask("meds", name, "Not one of your medicines, so nothing is marked.", [keep])
    }

    /// Everything due at that time, a row for each.
    private mutating func allDoses(_ e: SayEntry, _ w: SayWhen, one: Bool) -> [SayRow] {
        if e.status == .planned { return [.nothing("meds", "Medicines", "Not marked: it sounds like you still have to take them")] }
        // "My goli" is one of them, whatever the server calls it.
        let said = taken.claims.filter(\.all), one = one || (!said.isEmpty && said.allSatisfy(\.single))
        let doubt = SayDoubt.about(entry, SayMatch.tokens(e.name).filter { Self.everything.contains($0) || Self.single.contains($0) }, in: sentence, careful: true)
        var rows: [SayRow] = []
        for med in f.meds {
            let open = near(med, w.kind, w.readings[0]).filter { isOpen(med, $0) }
            guard !open.isEmpty else { continue }
            rows.append(dose(e, w, of: [med], sure: true, doubt: doubt))
        }
        if one, rows.count > 1 {
            let picks = rows.compactMap { r -> SayRow.Choice? in
                guard let a = r.action, case let .dose(_, time, _, _) = a else { return r.choices.first }
                claimed = claimed.filter { !(r.action.map(Self.slot) == $0) }
                return .init(title: "\(r.title), \(moment(time))", action: a, detail: r.detail, name: r.title)
            }
            return [.ask("meds", "One medicine", "Which one?", picks)]
        }
        if !rows.isEmpty { return rows }
        let taken = f.meds.flatMap { m in near(m, w.kind, w.readings[0]).filter { if case .taken = m.marks[$0] { return true } else { return false } } }
        if !taken.isEmpty { return [.nothing("meds", "Medicines", "Everything due then is already marked")] }
        let missed = f.meds.flatMap { m in openEarlier(m).map { Slot(med: m, time: $0) } }.sorted { $0.time > $1.time }
        if e.status == .done, !missed.isEmpty {
            return [.ask("meds", "Medicines", "Nothing is due right now. One from earlier?", missed.prefix(3).map { choice($0, w, .take, named: true) })]
        }
        return [.nothing("meds", "Medicines", "Nothing was due then")]
    }

    private static func slot(_ a: SayAction) -> DoseSlot? {
        if case let .dose(med, time, _, _) = a { return DoseSlot(med: med, time: time) }
        return nil
    }

    /// Missed earlier in the day still going on, newest first.
    private func openEarlier(_ med: SayFacts.Med) -> [Date] {
        let early = f.calendar.component(.hour, from: f.said) < SayTime.dayStarts
        let day = f.calendar.date(byAdding: .day, value: early ? -1 : 0, to: f.calendar.startOfDay(for: f.said)) ?? f.said
        return slots(med, from: day.addingTimeInterval(Double(SayTime.dayStarts) * 3600), to: f.said).filter { isOpen(med, $0) && DoseWindow.isMissed($0, at: f.said) }.reversed()
    }

    /// One said dose. Marked only when one medicine, one dose and one time fit, and nothing in the
    /// sentence speaks against it.
    private mutating func dose(_ e: SayEntry, _ w: SayWhen, of meds: [SayFacts.Med], sure: Bool, doubt given: SayDoubt? = nil) -> SayRow {
        let several = meds.count > 1
        let title = several ? upper(named(e)) : meds[0].name
        let words = SayMatch.spoken(e.name, in: f.sentence)
        let doubt = given ?? SayDoubt.about(entry, words, in: sentence, careful: true)
        var status = e.status
        // The sentence outranks what was read into it.
        if status == .done || status == .bought || status == .finished || status == .opened {
            status = doubt == .planned ? .planned : .done
        }
        if status == .planned { return .nothing("meds", title, "Not marked: it sounds like you still have to take it") }
        if doubt == .question { return .nothing("meds", title, answer(meds, w)) }

        let main = meds.flatMap { m in near(m, w.kind, w.readings[0]).map { Slot(med: m, time: $0) } }
        let other = w.readings.dropFirst().flatMap { r in meds.flatMap { m in near(m, w.kind, r).map { Slot(med: m, time: $0) } } }
            .filter { o in !main.contains { $0.med.id == o.med.id && $0.time == o.time } }
        let open = (main + other).filter { isOpen($0.med, $0.time) }

        if status != .done { return notTaken(status, title, meds, w, main: main, open: open, sure: sure && doubt != .someoneElse && doubt != .planned) }

        let count = e.amount.map { SafeNumber.whole($0, in: 0...999) ?? 999 }
        var question = ""
        if several { question = "Which one?" }
        else if !sure { question = "Did you mean \(meds[0].name)?" }
        else if doubt == .someoneElse { question = "Was this yours?" }
        else if doubt == .denied || doubt == .bare || doubt == .unsure { question = Self.didTake }
        else if open.count > 1 { question = "Which dose?" }
        else if w.loose { question = Self.isThisIt }
        else if let count, count != meds[0].units, !SayMatch.tokens(meds[0].dose).contains(String(count)) {
            question = "You said \(count), a dose is \(meds[0].units). Mark one dose?"
        }

        if open.isEmpty {
            if let s = main.first(where: { if case .taken = $0.med.marks[$0.time] { return true } else { return false } }), !several {
                if case let .taken(at)? = s.med.marks[s.time] { return .nothing("meds", title, "Already marked taken \(moment(at))") }
            }
            if let s = main.first(where: { claimed.contains(DoseSlot(med: $0.med.id, time: $0.time)) }), !several {
                return .nothing("meds", title, "The \(doseLabel(s.time)) is already covered")
            }
            if let s = main.first(where: { $0.med.marks[$0.time] == .skipped }) {
                return .ask("meds", title, "You skipped the \(doseLabel(s.time)). Taken after all?", [choice(s, w, .take, title: "Mark it taken")])
            }
            // Nothing is due then: the ones near it are offered, never taken for granted.
            var offers = meds.flatMap { m in openEarlier(m).prefix(2).map { Slot(med: m, time: $0) } }
            if w.kind == .now {
                offers += meds.flatMap { m in
                    slots(m, from: f.said, to: f.said.addingTimeInterval(3 * 3600)).filter { isOpen(m, $0) }.prefix(1).map { Slot(med: m, time: $0) }
                }
            }
            if w.kind == .clock {
                // "Around one", for the dose of ten in the evening: late, and still that one.
                offers += meds.flatMap { m in
                    slots(m, from: w.at.addingTimeInterval(-8 * 3600), to: w.at).filter { isOpen(m, $0) }.suffix(1).map { Slot(med: m, time: $0) }
                }.filter { o in !offers.contains { $0.med.id == o.med.id && $0.time == o.time } }
            }
            if offers.isEmpty { return .nothing("meds", title, answer(meds, w)) }
            return .ask("meds", title, "No dose is due then. Is it one of these?", offers.map { choice($0, w, .take, named: several) })
        }

        if question.isEmpty, let recent = recentlyTaken(meds[0], w) {
            question = "You marked one taken \(moment(recent)). Is this another dose?"
        }
        guard question.isEmpty else {
            var choices = open.map { choice($0, w, .take, named: several || !sure) }
            if doubt == .denied, open.count == 1 {
                choices[0].title = "Yes, \(moment(open[0].time))"
                choices.append(choice(open[0], w, .skip, title: "No, skipped"))
            }
            return .ask("meds", title, question, choices)
        }
        let s = open[0], c = choice(s, w, .take)
        claimed.insert(DoseSlot(med: s.med.id, time: s.time))
        return .sure("meds", s.med.name, c.detail, c.action)
    }

    /// Another dose of the same medicine, taken within the hour before.
    private func recentlyTaken(_ med: SayFacts.Med, _ w: SayWhen) -> Date? {
        let at = w.at
        return med.marks.values.compactMap { m -> Date? in if case let .taken(t) = m { return t } else { return nil } }
            .filter { abs($0.timeIntervalSince(at)) < 3600 }.max()
    }

    /// What Meds knows, for a question or when nothing fits.
    private func answer(_ meds: [SayFacts.Med], _ w: SayWhen) -> String {
        let taken = meds.flatMap { m in m.marks.values.compactMap { mark -> Date? in if case let .taken(t) = mark { return t } else { return nil } } }
            .filter { $0 <= f.said && f.said.timeIntervalSince($0) < 86_400 }.max()
        if let taken { return "Last marked taken \(moment(taken))" }
        return "No dose was due then, so nothing is marked"
    }

    /// Skipped on purpose, or forgotten. Forgetting isn't deciding: that asks.
    private mutating func notTaken(_ status: SayEntry.Status, _ title: String, _ meds: [SayFacts.Med], _ w: SayWhen, main: [Slot], open: [Slot], sure: Bool) -> SayRow {
        var targets = open
        if targets.isEmpty, main.isEmpty || w.kind == .now {
            targets = meds.flatMap { m in openEarlier(m).prefix(1).map { Slot(med: m, time: $0) } }
        }
        if targets.isEmpty {
            if let s = main.first(where: { if case .taken = $0.med.marks[$0.time] { return true } else { return false } }) {
                return .ask("meds", title, "The \(doseLabel(s.time)) is marked as taken. Change it?",
                            [choice(s, w, .undo, title: "Not taken after all"), choice(s, w, .skip, title: "Mark it skipped")])
            }
            if main.contains(where: { $0.med.marks[$0.time] == .skipped }) { return .nothing("meds", title, "Already marked skipped") }
            let later = meds.flatMap { m in slots(m, from: f.said, to: f.said.addingTimeInterval(12 * 3600)).filter { isOpen(m, $0) }.prefix(1).map { Slot(med: m, time: $0) } }
            guard status == .skipped, !later.isEmpty else { return .nothing("meds", title, "No open dose near then, so nothing changed") }
            return .ask("meds", title, "Skip the next one?", later.map { choice($0, w, .skip, title: "Skip \(moment($0.time))") })
        }
        if status == .skipped, sure, targets.count == 1, !w.loose {
            claimed.insert(DoseSlot(med: targets[0].med.id, time: targets[0].time))
            let c = choice(targets[0], w, .skip)
            return .sure("meds", targets[0].med.name, c.detail, c.action)
        }
        if targets.count == 1 {
            let s = targets[0]
            var choices = [choice(s, w, .skip, title: "Mark it skipped")]
            if !DoseWindow.isMissed(s.time, at: f.said) || status == .missed { 
                var now = choice(s, .moment(.now, f.said), .take, title: "I've taken it now")
                now.atTap = true
                choices.append(now)
            }
            return .ask("meds", meds.count > 1 || !sure ? s.med.name : title, "Not taken: the \(doseLabel(s.time)) stays open.", choices)
        }
        return .ask("meds", title, status == .skipped ? "Which one did you skip?" : "Which one didn't you take?", targets.map { choice($0, w, .skip, named: meds.count > 1) })
    }

    // MARK: Body

    private static let bodyWords: [BodyKind: Set<String>] = [
        .weight: ["weight", "weigh", "weighed", "wt", "vajan", "wajan", "wazan", "vazan", "kg", "kgs", "kilo", "kilos", "lb", "lbs", "pounds", "वजन"],
        .bloodPressure: ["bp", "pressure"],
        .glucose: ["sugar", "glucose", "fasting", "shugar"],
        .pulse: ["pulse", "heart", "hr", "bpm", "heartrate"],
        .spo2: ["oxygen", "spo", "sats", "saturation", "ox"],
        .temperature: ["temp", "temperature", "fever", "bukhar", "bukhaar", "degrees", "degree"],
    ]

    private func body(_ e: SayEntry) -> SayRow {
        let w = when(e)
        guard let raw = e.amount else { return note(e.said.isEmpty ? named(e) : e.said, list: nil) }
        let unit = (e.unit ?? "").lowercased()
        let kinds: [String: BodyKind] = ["weight": .weight, "blood_pressure": .bloodPressure, "glucose": .glucose, "pulse": .pulse, "spo2": .spo2, "temperature": .temperature]
        let kind = e.measure.flatMap { kinds[$0] }
        func row(_ k: BodyKind, _ v: Double, _ v2: Double? = nil) -> SayRow.Choice {
            let shown = "\(BodyLogic.display(k, value: v, value2: v2)) \(k.unit)"
            return .init(title: shown, action: .body(k, v, v2, date: w.at),
                         detail: lines(shown, w.kind == .now ? later(w.at) : moment(w.at)), name: k.title)
        }
        guard let kind, has(Self.bodyWords[kind] ?? [], in: f.sentence) else {
            // A bare number: only what it can be is offered.
            var fits: [BodyKind] = []
            if let last = f.lastWeight, abs(raw - last) / last < 0.15 { fits.append(.weight) } else if f.lastWeight == nil, (35...200).contains(raw) { fits.append(.weight) }
            if raw == raw.rounded(), (45...180).contains(raw) { fits.append(.pulse) }
            if raw == raw.rounded(), (60...400).contains(raw) { fits.append(.glucose) }
            if let kind, !fits.contains(kind), value(kind, raw, e.amount2, unit) != nil { fits.insert(kind, at: 0) }
            let choices = fits.compactMap { k -> SayRow.Choice? in
                guard let v = value(k, raw, e.amount2, unit) else { return nil }
                var c = row(k, v.0, v.1)
                c.title = "\(k.title) \(c.title)"
                return c
            }
            guard !choices.isEmpty else { return note(e.said.isEmpty ? named(e) : e.said, list: nil) }
            return .ask("body", LabLogic.format(raw), "What was measured?", choices)
        }
        if kind == .bloodPressure, e.amount2 == nil { return .nothing("body", kind.title, "Needs both numbers, like 120 over 80") }
        guard let v = value(kind, raw, e.amount2, unit) else { return .nothing("body", kind.title, "\(LabLogic.format(raw)) can't be right, so it isn't logged") }
        let c = row(kind, v.0, v.1)
        let heard = wasSaid(raw) && (e.amount2.map(wasSaid) ?? true)
        if kind == .weight {
            let inPounds = WeightUnit.lb.kg(raw)
            // "Weight 161" from someone of 73 kg.
            if !["kg", "kgs", "kilo", "kilos", "lb", "lbs", "pound", "pounds"].contains(unit), let last = f.lastWeight, abs(raw - last) / last > 0.15, abs(inPounds - last) / last < 0.1 {
                return .ask("body", kind.title, "\(LabLogic.format(raw)) what?", [row(.weight, (inPounds * 10).rounded() / 10), row(.weight, raw)])
            }
            if let last = f.lastWeight, abs(v.0 - last) / last > 0.08 {
                return .ask("body", kind.title, "Last time it was \(BodyLogic.display(.weight, value: last, value2: nil)) kg. Is this right?", [c])
            }
        }
        if e.status != .done || !heard || w.loose { return .ask("body", kind.title, "Is this right?", [c]) }
        return .sure("body", kind.title, c.detail, c.action)
    }

    /// In the unit it is stored in; nil when no body has that value.
    private func value(_ k: BodyKind, _ raw: Double, _ second: Double?, _ unit: String) -> (Double, Double?)? {
        var v = raw
        switch k {
        case .weight: if ["lb", "lbs", "pound", "pounds"].contains(unit) { v = (WeightUnit.lb.kg(raw) * 10).rounded() / 10 }
        case .temperature: if (90...112).contains(raw) { v = ((raw - 32) / 1.8 * 10).rounded() / 10 }
        case .glucose: if unit.contains("mmol") || raw < 25 { v = (raw * 18).rounded() }
        default: break
        }
        let sane: ClosedRange<Double> = switch k {
        case .weight: 25...350
        case .bloodPressure: 60...260
        case .glucose: 20...700
        case .pulse: 25...250
        case .spo2: 50...100
        case .temperature: 32...43.5
        }
        guard sane.contains(v) else { return nil }
        guard k == .bloodPressure else { return (v, nil) }
        guard let second, (30...160).contains(second), second < v else { return nil }
        return (v, second)
    }

    // MARK: Habits

    private mutating func habit(_ e: SayEntry) -> SayRow {
        // Often named after the habit instead of in your words: then those are looked at.
        var e = e
        if SayMatch.spoken(e.name, in: f.sentence).isEmpty, !e.said.isEmpty { e.name = e.said }
        let found = SayMatch.find(e, sentence: f.sentence, in: f.habits, names: { [$0.name] })
        guard !found.items.isEmpty else { return note(e.said.isEmpty ? named(e) : e.said, list: nil) }
        let w = when(e), cal = f.calendar
        let words = SayMatch.spoken(e.name, in: f.sentence)
        let doubt = self.doubt(e)
        let one = found.items[0], title = found.items.count > 1 ? upper(named(e)) : one.name
        if e.status == .planned { return note(e.said.isEmpty ? named(e) : e.said, list: nil) }
        if e.status != .done || doubt == .denied || doubt == .question { return .nothing("habits", title, "Not ticked") }

        let day = cal.startOfDay(for: w.kind == .part ? w.readings[0].from : w.at)
        func pick(_ h: SayFacts.Habit, _ d: Date, _ title: String? = nil) -> SayRow.Choice {
            .init(title: title ?? SayText.mark(d, .Day), action: .habit(id: h.id, day: d), detail: "Ticked for \(SayText.mark(d, .day))", name: h.name)
        }
        let open = found.items.filter { !$0.done.contains(day) && !ticked.contains(HabitSlot(habit: $0.id, day: day)) }
        if open.isEmpty { return .nothing("habits", title, "Already ticked for \(SayText.mark(day, .day))") }
        if found.items.count > 1 { return .ask("habits", title, "Which habit?", open.map { pick($0, day, $0.name) }) }
        // Picked by the server for what it means, with none of its words: it may not be the same thing.
        if !found.sure, words.isEmpty || !found.agreed {
            return .ask("habits", one.name, "Does that count?", [pick(one, day, "Tick it")])
        }
        if let short = Self.short(of: one.name, amount: e.amount, unit: e.unit ?? "") {
            return .ask("habits", one.name, short, [pick(one, day, "Tick it")])
        }
        // Said between midnight and four: the day that just ended may be meant.
        if w.kind == .now, cal.component(.hour, from: f.said) < SayTime.dayStarts, let before = cal.date(byAdding: .day, value: -1, to: day), !one.done.contains(before) {
            return .ask("habits", one.name, "For which day?", [pick(one, before), pick(one, day)])
        }
        if w.readings.count > 1 {
            return .ask("habits", one.name, "For which day?", w.readings.map { pick(one, cal.startOfDay(for: $0.at)) })
        }
        ticked.insert(HabitSlot(habit: one.id, day: day))
        let c = pick(one, day)
        return .sure("habits", one.name, c.detail, c.action)
    }

    private static let volumes: [String: Double] = [
        "l": 1000, "litre": 1000, "litres": 1000, "liter": 1000, "liters": 1000, "ml": 1, "glass": 250, "glasses": 250, "gilas": 250, "cup": 200, "cups": 200, "bottle": 750, "bottles": 750,
    ]
    private static let counted: Set<String> = ["steps", "step", "pages", "page", "km", "kms"]

    /// A habit is done or not done, there is no "half of it". What to ask when what was said may
    /// not be all of it; nil when it is, or when the habit names no amount.
    static func short(of name: String, amount: Double?, unit: String) -> String? {
        let t = SayTime.tokens(name)
        guard let i = t.firstIndex(where: { Double($0) != nil }), let goal = Double(t[i]), goal > 0 else { return nil }
        let goalUnit = i + 1 < t.count ? t[i + 1] : "", u = unit.lowercased()
        if let g = volumes[goalUnit] {
            guard let amount else { return "Is that all of it for today?" }
            guard let had = volumes[u] else { return "Is that all of it for today?" }
            return amount * had + 1 >= goal * g ? nil : "That's less than the \(LabLogic.format(goal)) \(goalUnit) it says. Tick it?"
        }
        guard let amount else { return counted.contains(goalUnit) && goalUnit.hasPrefix("step") ? "Is that all of it for today?" : nil }
        if u.isEmpty || NameMatch.forms(u).contains(where: { NameMatch.forms(goalUnit).contains($0) }) || goalUnit.hasPrefix(u) || u.hasPrefix(goalUnit) {
            return amount >= goal ? nil : "That's less than the \(LabLogic.format(goal)) \(goalUnit) it says. Tick it?"
        }
        return "Is that all of it for today?"
    }

    // MARK: Bills

    private static let paying: Set<String> = Set(["paid", "pay", "payed", "cleared", "settled", "payment", "bhar", "bhara", "bhari", "diya", "chukaya", "done", "भर", "भरा", "दिया", "चुकाया"].map { SayMatch.tokens($0).joined() })

    private func bill(_ e: SayEntry) -> SayRow {
        let found = SayMatch.find(e, sentence: f.sentence, in: f.bills, names: { [$0.name] })
        guard !found.items.isEmpty else { return note(e.said.isEmpty ? named(e) : e.said, list: nil) }
        let doubt = self.doubt(e)
        let one = found.items[0], w = when(e), title = found.items.count > 1 ? upper(named(e)) : one.name
        // "Pay card A tomorrow".
        if e.status == .planned {
            var later = e
            later.name = e.said.isEmpty ? "Pay \(one.name)" : e.said
            return reminder(later)
        }
        if e.status != .done || doubt == .denied || doubt == .question { return .nothing("dues", title, "Still open") }
        func day(_ d: Date) -> String { d.formatted(.dateTime.day().month(.abbreviated)) }
        func pick(_ b: SayFacts.Bill, _ title: String) -> SayRow.Choice {
            .init(title: title, action: .bill(id: b.id, due: b.due, paidAt: w.at), detail: "Paid · due \(day(b.due))", name: b.name)
        }
        let open = found.items.filter { $0.status != .paid && !$0.autoPays }
        guard let next = open.first else {
            return .nothing("dues", title, one.autoPays ? "Pays itself, nothing to mark" : "Already marked paid")
        }
        if found.items.count > 1 { return .ask("dues", title, "Which one?", open.map { pick($0, "\($0.name), due \(day($0.due))") }) }
        // Paying has to be said, whatever was read into it.
        if !found.sure || !has(Self.paying, in: f.sentence) { return .ask("dues", next.name, "Is this the one you paid?", [pick(next, "Yes, mark it paid")]) }
        if case let .later(days) = next.status, days > 10 {
            return .ask("dues", next.name, "The next one isn't due until \(day(next.due)). Paid already?", [pick(next, "Yes, mark it paid")])
        }
        let c = pick(next, "")
        return .sure("dues", next.name, c.detail, c.action)
    }

    // MARK: At home

    private static let packs: Set<String> = [
        "", "pack", "packs", "packet", "packets", "bottle", "bottles", "tube", "tubes", "box", "boxes", "bag", "bags", "tin", "tins", "can", "cans", "jar", "jars", "roll", "rolls", "piece", "pieces", "pc", "pcs", "refill", "refills",
    ]

    /// Hold as many as is printed on them, and nobody says how many that is.
    private static let strips: Set<String> = ["strip", "strips", "sheet", "sheets", "blister", "blisters", "patta", "patte", "पत्ता", "पत्ते"]
    /// How strong one is, not how many there are.
    private static let strengths: Set<String> = ["mg", "mcg", "ug", "g", "gm", "iu", "ml", "percent"]

    private func stock(_ e: SayEntry) -> SayRow {
        let words = SayMatch.spoken(e.name, in: f.sentence)
        let doubt = self.doubt(e)
        if e.status == .planned || e.status == .missed || e.status == .skipped || doubt == .denied || doubt == .question {
            return note(e.said.isEmpty ? named(e) : e.said, list: nil)
        }
        let status = e.status == .done ? .bought : e.status
        let title = upper(named(e))
        let meds = SayMatch.find(e, sentence: f.sentence, in: f.meds, names: { [$0.name, "\($0.name) \($0.dose)"] })
        var plain = e
        plain.match = ""
        let items = SayMatch.find(plain, sentence: f.sentence, in: f.items, names: { [$0.name] })
        let amount = SafeNumber.whole(e.amount, in: 1...999), unit = (e.unit ?? "").lowercased()
        let wanted = status == .bought ? f.shopping.filter { ShoppingLogic.isEntry($0.name, for: named(e), onShoppingList: true) } : []

        if !meds.items.isEmpty, items.items.isEmpty {
            guard meds.items.count == 1, let med = meds.items.first else {
                return .nothing("meds", title, "More than one medicine fits, so no stock is changed")
            }
            guard let stock = med.stock else { return .nothing("meds", med.name, "Its stock isn't counted in Meds") }
            guard status != .finished else { return .nothing("meds", med.name, "\(stock) left in Meds. Refill it there when you have more") }
            // A pack is as many tablets as it holds, and only you know that.
            func add(_ n: Int) -> SayRow.Choice { .init(title: "\(n)", action: .refill(med: med.id, by: n), detail: "\(n) added · \(stock + n) left", name: med.name) }
            let got = has(["bought", "got", "refilled", "refill", "added", "add", "new", "picked", "received", "kharida", "kharidi", "laya", "laaya", "layi", "mangwayi", "mangwaya", "li"], in: f.sentence)
            let unitWords = Set(SayMatch.tokens(unit)), inStrips = !unitWords.isDisjoint(with: Self.strips)
            // "Metformin 500": that is its strength.
            let isStrength = !unitWords.isDisjoint(with: Self.strengths) || amount.map { SayMatch.tokens("\(med.name) \(med.dose)").contains("\($0)") } == true
            if let amount, !inStrips, !isStrength, !Self.packs.contains(unit) || amount >= 10 {
                // "2 strips of 15": one of the two numbers isn't how many there are.
                guard !has(Self.strips, in: f.sentence), wasSaid(Double(amount)), got, meds.sure else { return .ask("meds", med.name, "Add \(amount) to its stock?", [add(amount)]) }
                return .sure("meds", med.name, add(amount).detail, .refill(med: med.id, by: amount))
            }
            var sizes: [Int] = []
            for n in [med.lastRefill ?? 0, 10, 15, 30] where n > 0 && !sizes.contains(n) { sizes.append(n) }
            if let amount, amount > 1, amount <= 20, !unit.isEmpty, !isStrength {
                // "2 strips": twice what is in one.
                return .ask("meds", med.name, "How many is that in all?", sizes.map { add($0 * amount) })
            }
            if let amount, amount > 1, amount <= 120 || unitWords.contains("ml"), wasSaid(Double(amount)), sizes.first != amount {
                sizes.removeAll { $0 == amount }
                sizes.insert(amount, at: min(1, sizes.count))
            }
            return .ask("meds", med.name, "How many are in it?", sizes.map(add))
        }

        guard let item = items.items.first else {
            if !wanted.isEmpty { return .sure("lists", title, "Off the shopping list", .gotIt(wanted.map(\.id))) }
            return note(e.said.isEmpty ? title : e.said, list: nil)
        }
        let area = item.medical ? "medCabinet" : "homeCabinet"
        func set(_ i: SayFacts.Item, to n: Int, _ title: String? = nil) -> SayRow.Choice {
            .init(title: title ?? "\(n)", action: .stock(id: i.id, by: n - i.quantity), detail: n == 0 ? "None left" : "\(n) left", name: i.name)
        }
        func change(_ i: SayFacts.Item) -> Int {
            switch status {
            case .bought: i.quantity + (amount ?? 1)
            case .finished: Self.packs.contains(i.unit.lowercased()) ? max(0, i.quantity - 1) : 0
            default: max(0, i.quantity - 1)
            }
        }
        if items.items.count > 1 || !items.sure || !meds.items.isEmpty {
            return .ask(area, title, "Which one?", items.items.map { set($0, to: change($0), $0.name) })
        }
        let inPacks = Self.packs.contains(item.unit.lowercased()), saysUnit = unit.isEmpty || NameMatch.covers(item.unit, name: unit)
        switch status {
        case .bought where !inPacks && (amount == nil || !saysUnit):
            // The cabinet counts tablets, you bought a strip.
            return .ask(area, item.name, "How many \(item.unit)?", [10, 15, 30].map { set(item, to: item.quantity + $0, "\($0)") })
        case .opened where item.quantity <= 1 || !inPacks:
            // The last one: is it the one just opened, or was that one finished?
            return .ask(area, item.name, "How many are left now?", (inPacks ? [1, 0] : [item.quantity, max(0, item.quantity - 1)]).map { set(item, to: $0) })
        default:
            let c = set(item, to: change(item))
            return .sure(area, item.name, c.detail, c.action)
        }
    }

    // MARK: Countdowns

    private func countdown(_ e: SayEntry) -> SayRow {
        let title = upper(named(e))
        func day(_ d: Date) -> String { d.formatted(.dateTime.day().month(.abbreviated).year()) }
        if e.since == true {
            guard e.status == .done, [nil, .bare].contains(doubt(e)) else { return note(e.said.isEmpty ? title : e.said, list: nil) }
            let date = f.calendar.startOfDay(for: when(e).at)
            var plain = e
            plain.match = ""
            let found = SayMatch.find(plain, sentence: f.sentence, in: f.countdowns.filter(\.since), names: { [$0.name] })
            let label = SayText.mark(date, .day)
            if let one = found.items.first, found.items.count == 1 {
                if f.calendar.isDate(one.date, inSameDayAs: date) { return .nothing("countdowns", one.name, "Already counts from \(label)") }
                let action = SayAction.sinceAgain(id: one.id, date: date)
                return found.sure ? .sure("countdowns", one.name, "Counts from \(label)", action)
                    : .ask("countdowns", one.name, "Start this one again?", [.init(title: "Yes, from \(label)", action: action, detail: "Counts from \(label)")])
            }
            return .ask("countdowns", title, "Count the days since?", [
                .init(title: "Yes, from \(label)", action: .countdown(title: title, date: date, since: true, yearly: false), detail: "Counts from \(label)"),
                .init(title: "Keep as a note", action: .note(text: upper(e.said.isEmpty ? title : e.said), list: "inbox", remindAt: nil), detail: "Inbox"),
            ])
        }
        let w = when(e, ahead: true)
        guard w.kind != .now else { return note(e.said.isEmpty ? title : e.said, list: nil) }
        let date = f.calendar.startOfDay(for: w.at)
        let key = MealLogic.key(title)
        if f.countdowns.contains(where: { !$0.since && MealLogic.key($0.name) == key && f.calendar.isDate($0.date, inSameDayAs: date) }) {
            return .nothing("countdowns", title, "Already there")
        }
        let yearly = e.yearly == true || CountdownLogic.looksYearly(title)
        return .sure("countdowns", title, lines(day(date), yearly ? "every year" : ""), .countdown(title: title, date: date, since: false, yearly: yearly))
    }

    // MARK: Gym

    private static let machines: [(words: Set<String>, ids: [String])] = [
        (["treadmill"], ["db.Walking_Treadmill"]),
        (["elliptical", "crosstrainer"], ["db.Elliptical_Trainer"]),
        (["rower", "rowing", "rowed", "erg"], ["db.Rowing_Stationary"]),
        (["spin", "spinning", "bike"], ["db.Bicycling_Stationary"]),
        (["cycle", "cycled", "cycling"], ["db.Bicycling_Stationary", "db.Bicycling"]),
        (["stairmaster", "stepmill", "stepper", "stairs"], ["db.Stairmaster"]),
        (["rope", "skipping"], ["db.Rope_Jumping"]),
        (["run", "ran", "running", "jog", "jogged", "jogging", "walk", "walked", "walking"], ["db.Walking_Treadmill", "db.Trail_Running_Walking"]),
    ]

    /// The exercise, or the few it can be.
    private func exercises(_ e: SayEntry) -> (found: [SayFacts.Exercise], sure: Bool) {
        let said = SayMatch.spoken(e.name, in: f.sentence), words = Set(said)
        for m in Self.machines where !m.words.isDisjoint(with: words) {
            let own = f.exercises.filter { $0.id.hasPrefix(ExerciseLibrary.customPrefix) && $0.measure == .minutes && SayMatch.fit(said, $0.name) == .words }
            if own.count == 1 { return (own, true) }
            let all = m.ids.compactMap { id in f.exercises.first { $0.id == id } }
            let used = all.filter(\.yours)
            return used.count == 1 ? (used, true) : (all, all.count == 1)
        }
        let yours = f.exercises.filter(\.yours)
        func names(_ x: SayFacts.Exercise) -> [String] { [x.name] + x.aliases }
        let mine = SayMatch.find(e, sentence: f.sentence, in: yours, names: names)
        if !mine.items.isEmpty { return (mine.items, mine.sure) }
        var plain = e
        plain.match = ""
        let any = SayMatch.find(plain, sentence: f.sentence, in: f.exercises, names: names)
        // The library has a dozen squats: its shortest names are the plain ones.
        let exact = any.items.filter { names($0).contains { SayMatch.isWhole(said, $0) } }
        if exact.count == 1 { return (exact, true) }
        return (any.items.sorted { $0.name.count < $1.name.count }, any.sure)
    }

    private func workout(_ e: SayEntry) -> SayRow {
        guard e.status == .done else { return note(e.said.isEmpty ? named(e) : e.said, list: nil) }
        let title = upper(named(e))
        let doubt = self.doubt(e)
        if doubt == .denied || doubt == .question || doubt == .planned { return note(e.said.isEmpty ? title : e.said, list: nil) }
        let found = exercises(e)
        guard let first = found.found.first else { return note(e.said.isEmpty ? title : e.said, list: nil) }
        let w = when(e)
        if found.found.count > 1 || !found.sure {
            let picks = found.found.prefix(3).compactMap { x -> SayRow.Choice? in
                let c = first.measure == .minutes ? cardio(e, x, w) : lift(e, x, w)
                guard let action = c.action ?? c.choices.first?.action else { return nil }
                // Not all of it was said: then the choice shows what it would log.
                var title = x.name
                if c.action == nil, case let .workout(guess) = action {
                    title += first.measure == .minutes ? ", \(guess.reps) min" : ", " + lifted(x, guess.reps, guess.weight, guess.sets)
                }
                return .init(title: title, action: action, detail: c.action == nil ? c.choices[0].detail : c.detail, name: x.name)
            }
            return picks.isEmpty ? note(e.said.isEmpty ? title : e.said, list: nil) : .ask("gym", title, "Which exercise?", picks)
        }
        var row = first.measure == .minutes ? cardio(e, first, w) : lift(e, first, w)
        if row.state == .sure, w.loose { row = .ask("gym", row.title, "\(SayText.mark(w.at, .Moment)), is that right?", [.init(title: "Yes, log it", action: row.action!, detail: row.detail)]) }
        guard row.state == .sure, f.workoutOpen, w.kind == .now, case let .workout(done)? = row.action else { return row }
        var into = done
        into.intoOpen = true
        return .ask("gym", row.title, "A workout is open. Does this belong to it?", [
            .init(title: "Add it there", action: .workout(into), detail: "\(row.detail) · in the open workout"),
            .init(title: "On its own", action: .workout(done), detail: row.detail),
        ])
    }

    /// When it ended: now, or as long after the time said as it took.
    private func end(_ w: SayWhen, _ duration: TimeInterval) -> Date {
        w.kind == .now ? f.said : min(w.at.addingTimeInterval(duration), f.said)
    }

    private static let timed: Set<String> = [
        "min", "mins", "minute", "minutes", "minat", "hour", "hours", "hr", "hrs", "ghanta", "ghante", "ghanto", "h", "m", "मिनट", "घंटा", "घंटे", "s", "sec", "secs", "second", "seconds",
    ]

    private func cardio(_ e: SayEntry, _ x: SayFacts.Exercise, _ w: SayWhen) -> SayRow {
        func pick(_ minutes: Int, km: Double?, title: String? = nil) -> SayRow.Choice {
            let length = Double(minutes) * 60
            let distance = x.machine ? km.flatMap { CardioFormat.stored($0, max: CardioFormat.maxKm) } : nil
            let incline = x.machine && x.id.contains("Treadmill") ? e.incline.flatMap { CardioFormat.stored($0, max: CardioFormat.maxIncline) } : nil
            let line = CardioFormat.line(minutes: minutes, km: distance, incline: incline)
            let action = SayAction.workout(SayWorkout(exerciseID: x.id, reps: minutes, km: distance, incline: incline, end: end(w, length), duration: length))
            return .init(title: title ?? line, action: action, detail: lines(line, w.kind == .now ? later(end(w, length)) : moment(end(w, length).addingTimeInterval(-length))), name: x.name)
        }
        let spokenLength = has(Self.timed.subtracting(["s", "sec", "secs", "second", "seconds"]), in: f.sentence)
        guard let m = SafeNumber.sane(e.minutes, in: 1...600), spokenLength else {
            var guesses: [Int] = []
            for n in [x.lastReps ?? 0, 20, 30, 45] where n > 0 && !guesses.contains(n) { guesses.append(n) }
            return .ask("gym", x.name, "How long?", guesses.map { pick($0, km: e.km, title: "\($0) min") })
        }
        let minutes = Int(m.rounded())
        if let km = e.km, x.machine, let speed = CardioFormat.speed(km: km, minutes: m), speed > (x.id.contains("Bicycling") ? WorkoutSplit.maxKmh : 30) {
            return .ask("gym", x.name, "\(CardioFormat.distance(km)) in \(minutes) min is very fast. Is it right?",
                        [pick(minutes, km: nil, title: "Only the \(minutes) min"), pick(minutes, km: km, title: "Yes, log both")])
        }
        let c = pick(minutes, km: e.km)
        return .sure("gym", x.name, c.detail, c.action)
    }

    /// "3 × 10 reps at 40 kg".
    private func lifted(_ x: SayFacts.Exercise, _ reps: Int, _ kg: Double, _ sets: Int) -> String {
        let unit = x.measure == .seconds ? "\(reps) sec" : "\(reps) reps"
        return (sets > 1 ? "\(sets) × " : "") + unit + (kg > 0 ? " at \(f.gymUnit.format(kg))" : "")
    }

    /// A number the server filled in and nobody said is asked about, with all of it on the button.
    private func lift(_ e: SayEntry, _ x: SayFacts.Exercise, _ w: SayWhen) -> SayRow {
        let sets = SafeNumber.whole(e.sets, in: 1...30) ?? 1, saidSets = sets == 1 || wasCounted(Double(sets))
        func pick(_ reps: Int, _ kg: Double, _ title: String? = nil, sets: Int = sets) -> SayRow.Choice {
            let length = max(300, Double(sets) * 150), stop = end(w, length)
            let shown = lifted(x, reps, kg, sets)
            return .init(title: title ?? shown,
                         action: .workout(SayWorkout(exerciseID: x.id, reps: reps, sets: sets, weight: kg, end: stop, duration: length)),
                         detail: lines(shown, w.kind == .now ? later(stop) : moment(stop.addingTimeInterval(-length))), name: x.name)
        }
        if x.measure == .seconds {
            let unit = (e.unit ?? "").lowercased()
            let seconds = e.minutes.map { $0 * 60 } ?? (unit.hasPrefix("s") ? e.amount : nil) ?? e.reps
            guard let seconds = SafeNumber.sane(seconds, in: 1...7200) else { return .ask("gym", x.name, "How long?", [30, 45, 60].map { pick($0, 0) }) }
            let length = Int(seconds.rounded())
            guard has(Self.timed, in: f.sentence) || wasCounted(seconds) else { return .ask("gym", x.name, "How long?", [pick(length, 0), pick(30, 0), pick(60, 0)]) }
            guard saidSets else { return .ask("gym", x.name, "How many sets?", [pick(length, 0, sets: 1), pick(length, 0)]) }
            return .sure("gym", x.name, pick(length, 0).detail, pick(length, 0).action)
        }
        func kg(_ v: Double) -> Double { (e.load_unit == "kg" ? .kg : e.load_unit == "lb" ? .lb : f.gymUnit).kg(v) }
        let numbers = Labelled(e.said.isEmpty ? f.sentence : e.said)
        // "Bench 40 10": which is the weight? Only when both were said.
        if x.measure == .weightReps, e.load.map(wasCounted) ?? true, e.reps.map(wasCounted) ?? true, let pair = numbers.unclear(load: e.load, reps: e.reps) {
            return .ask("gym", x.name, "Which is the weight?", [(pair.0, pair.1), (pair.1, pair.0)].compactMap { load, reps in
                SafeNumber.whole(reps, in: 1...1000).map { pick($0, kg(load)) }
            })
        }
        // No weight at all is a number too, unless it was said.
        let noWeight = e.load == 0 && !has(["without", "bodyweight", "body", "no", "empty", "bina"], in: f.sentence)
        let given = noWeight ? nil : e.load
        let saidLoad = x.measure != .weightReps || given.map { $0 == 0 || wasCounted($0) } ?? true
        guard let reps = SafeNumber.whole(e.reps, in: 1...1000), wasCounted(Double(reps)) else {
            let last = x.lastReps ?? 10
            var guesses: [Int] = []
            for n in [last, 8, 10, 12] where !guesses.contains(n) { guesses.append(n) }
            return .ask("gym", x.name, "How many reps?", guesses.map { pick($0, given.map(kg) ?? 0, saidSets && given.map(numbers.loads.contains) == true ? "\($0)" : nil) })
        }
        if x.measure == .weightReps, given == nil || !saidLoad {
            var choices: [SayRow.Choice] = []
            if let given, kg(given) != x.lastWeight { choices.append(pick(reps, kg(given))) }
            if let last = x.lastWeight, last > 0 { choices.append(pick(reps, last, "\(saidSets ? f.gymUnit.format(last) : lifted(x, reps, last, sets)), as last time")) }
            choices.append(pick(reps, 0, saidSets ? "Without a weight" : "\(lifted(x, reps, 0, sets)), without a weight"))
            return .ask("gym", x.name, "With how much weight?", choices)
        }
        let load = x.measure == .weightReps ? kg(given ?? 0) : 0
        guard saidSets else { return .ask("gym", x.name, "How many sets?", [pick(reps, load, sets: 1), pick(reps, load)]) }
        if let last = x.lastWeight, last > 0, load > last * 2.5 { return .ask("gym", x.name, "Last time it was \(f.gymUnit.format(last)). Is this right?", [pick(reps, load)]) }
        let c = pick(reps, load)
        return .sure("gym", x.name, c.detail, c.action)
    }

    /// Which numbers in the words say themselves what they are: "20 kg", "3 sets of 10", "at 40", "x8".
    struct Labelled {
        var loads: [Double] = []
        var reps: [Double] = []
        var all: [Double] = []

        init(_ text: String) {
            let t = text.lowercased().replacingOccurrences(of: "×", with: "x")
            func find(_ pattern: String, _ group: Int = 1) -> [Double] {
                guard let r = try? NSRegularExpression(pattern: pattern) else { return [] }
                return r.matches(in: t, range: NSRange(t.startIndex..., in: t)).compactMap { m in
                    Range(m.range(at: group), in: t).flatMap { Double(t[$0]) }
                }
            }
            let n = #"(\d+(?:\.\d+)?)"#
            all = find(n)
            loads = find(n + #"\s*(?:kgs?|kilos?|lbs?|pounds?)\b"#) + find(#"(?:\bat|@|\bwith)\s*"# + n + #"(?!\s*(?:reps?|times|x|sets?))"#)
            reps = find(n + #"\s*(?:reps?|times|baar)\b"#) + find(#"(?:sets? of|\d\s*x)\s*"# + n)
        }

        /// The two numbers in question, the likelier weight first; nil when it is clear.
        func unclear(load: Double?, reps r: Double?) -> (Double, Double)? {
            if let load, loads.contains(load) { return nil }
            if let r, reps.contains(r), load == nil || all.contains(load ?? 0) { return nil }
            if let load, let r { return (max(load, r), min(load, r)) }
            // Left out by the server because it couldn't tell either.
            let bare = all.filter { !loads.contains($0) && !reps.contains($0) }
            guard load == nil, r == nil, bare.count == 2 else { return nil }
            return (max(bare[0], bare[1]), min(bare[0], bare[1]))
        }
    }
}
