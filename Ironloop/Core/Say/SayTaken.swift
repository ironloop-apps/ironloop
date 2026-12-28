import Foundation

/// Which medicines the sentence itself says were taken, or skipped. Nothing the server answered goes in
/// here. A medicine is marked without a question only when two things hold:
///
/// - The WHOLE sentence is understood: every word of it is in `SayWords`, in a place where it means what
///   it should. One other word anywhere, and that may be who took it, on which day, or that it isn't
///   so. This is why there is no list of doubts, of people or of ways to take something back.
/// - The medicine's own words and a verb of taking stand together in one clause.
///
/// Everything else is asked. An extra question costs one tap, a wrong mark can cost a missed dose.
struct SayTaken {
    enum What: Equatable { case taken, skipped }

    /// One place in the sentence where medicines are named.
    struct Claim {
        /// Positions in the list of names. More than one when the words fit several.
        var meds: Set<Int> = []
        /// Those of them whose name was only said in part: "metformin" may not be Metformin SR.
        var partly: Set<Int> = []
        /// "My meds": all of them. `single`: "my tablet".
        var all = false
        var single = false
        /// "My vitamins": each of `meds`, not one of them.
        var each = false
        /// Nil when it only stands there, or anything about it is unclear.
        var what: What?
        /// "Took 2".
        var count: Int?
        /// "Both my tablets": all of them only if there are two.
        var both = false
        /// "My morning meds".
        var part: String?
        /// The words of its clause, and those of them that say when.
        var words: Set<String> = []
        var times: Set<String> = []
        /// Something in the sentence happened at another time than now: "had breakfast", said at night. Or
        /// a night's sleep or a day at work came after it.
        var clashes = false
        /// It rests on a bare "li": see `SayWords.bareLi`.
        var bareLi = false
    }

    private(set) var claims: [Claim] = []
    /// Every word was, each in its place.
    private(set) var isUnderstood = true

    // MARK: Reading

    private struct Word {
        var t: String
        var capital = false
        /// A comma, or the like, stands before it.
        var comma = false
        /// Which sentence, up to a full stop.
        var stop = 0
    }

    private var words: [Word] = []
    private struct Mention { var from: Int; var to: Int; var claim: Claim }
    private var mentions: [Mention] = []
    /// For each word, the mention it is part of.
    private var at: [Int?] = []
    /// Minutes since midnight when it was said.
    private let now: Int

    /// `names`: for each medicine what it may be called: its name, and its name with the strength.
    init(_ sentence: String, names: [[String]], said: Date, calendar: Calendar) {
        let time = calendar.dateComponents([.hour, .minute], from: said)
        now = (time.hour ?? 0) * 60 + (time.minute ?? 0)
        split(sentence)
        find(names.map { $0.map { Set(SayMatch.tokens($0).flatMap { NameMatch.forms($0) }) } }, whole: names.map { Self.needed($0.first ?? "") })
        claims = mentions.indices.map(judge)
        if let c = wholeSentence() { claims = [c] }
        // "Doodh aur dawai li": li is also "bought". Asked, when the sentence can be about buying.
        if bareLiMayBeBuying() { for i in claims.indices where claims[i].bareLi { claims[i].what = nil } }
        // "Both", with names: two of them.
        if claims.contains(where: { !$0.all && $0.both }), claims.filter({ !$0.all }).count != 2 {
            for i in claims.indices where claims[i].both && !claims[i].all { claims[i].what = nil }
        }
        isUnderstood = isUnderstood && words.indices.allSatisfy(isKnown)
        // "Took my meds, only thyronorm": all of them, or that one?
        if claims.contains(where: \.all), claims.contains(where: { !$0.all }) {
            for i in claims.indices where claims[i].all { claims[i].what = nil }
        }
    }

    private mutating func split(_ sentence: String) {
        let text = Array(sentence.replacingOccurrences(of: "a.m.", with: "am", options: .caseInsensitive).replacingOccurrences(of: "p.m.", with: "pm", options: .caseInsensitive))
        var part = "", comma = false, stop = 0
        func close() {
            for (i, t) in SayMatch.tokens(part).enumerated() {
                words.append(Word(t: t, capital: i == 0 && part.first { $0.isLetter }?.isUppercase == true, comma: i == 0 && comma, stop: stop))
                if i == 0 { comma = false }
            }
            part = ""
        }
        for (i, c) in text.enumerated() {
            let last = i > 0 ? text[i - 1] : " ", next = i + 1 < text.count ? text[i + 1] : " "
            let inNumber = last.isNumber && next.isNumber
            switch c {
            case ".", "!", ";", "।", "\n", "\r\n":
                close()
                guard !(c == "." && inNumber) else { continue }
                stop += 1
                comma = false
            case ",", "(", ")", "–", "—", "…":
                close()
                comma = true
            case "-" where part.isEmpty && !next.isNumber:
                comma = true
            case ":":
                close()
                guard !inNumber else { continue }
                // "Lunch: dal and rice", but "sis: took my meds" is what she wrote.
                if !(words.last.map { SayWords.meals.contains($0.t) || SayWords.parts[$0.t] != nil || $0.t == "today" } ?? false) { isUnderstood = false }
                comma = true
            case "&", "+":
                close()
                words.append(Word(t: "and", comma: comma, stop: stop))
                comma = false
            case "/":
                close()
                // "120/80" is one thing, "vitamin D / metformin" is a choice.
                if !inNumber { isUnderstood = false }
            case "-", "'", "’", "%", "°":
                part.append(c)
            default:
                if c.isLetter || c.isNumber { part.append(c) } else {
                    close()
                    // A question, a quote, a crossed out or a sick face.
                    if !c.isWhitespace { isUnderstood = false }
                }
            }
        }
        close()
    }

    private static func isNumber(_ t: String) -> Bool { t.first?.isNumber == true }
    private static func value(_ t: String) -> Int? { Int(t) ?? SayWords.numbers[t] }

    /// Whether these words can stand for a medicine at all: not "tablet", not "evening", not "d".
    private static func isName(_ run: ArraySlice<Word>) -> Bool {
        let own = run.map(\.t).filter { t in
            !isNumber(t) && ![SayWords.kinds, SayWords.every, SayWords.small, SayWords.mine, SayWords.whens, SayWords.around, SayWords.did, SayWords.li, SayWords.todo].contains { $0.contains(t) }
        }
        return own.contains { $0.count >= 3 } || isCoded(run)
    }

    /// "B12", "D3".
    private static func isCoded(_ run: ArraySlice<Word>) -> Bool {
        zip(run, run.dropFirst()).contains { !isNumber($0.t) && $0.t.count == 1 && isNumber($1.t) }
    }

    /// The words that make up a name: not its numbers, not a "K" behind one, not "tablets".
    private static func needed(_ name: String) -> [String] {
        let t = SayMatch.tokens(name)
        return t.indices.filter { i in !isNumber(t[i]) && !SayWords.kinds.contains(t[i]) && !(i > 0 && isNumber(t[i - 1])) }.map { t[$0] }
    }

    private mutating func find(_ names: [[Set<String>]], whole: [[String]]) {
        at = Array(repeating: nil, count: words.count)
        var i = 0
        while i < words.count {
            var best = 0, meds: Set<Int> = []
            for (m, variants) in names.enumerated() {
                for v in variants {
                    var n = 0
                    while i + n < words.count, words[i + n].stop == words[i].stop, n == 0 || !words[i + n].comma, !NameMatch.forms(words[i + n].t).isDisjoint(with: v) { n += 1 }
                    guard n > 0, Self.isName(words[i..<(i + n)]) else { continue }
                    if n > best { best = n; meds = [m] } else if n == best { meds.insert(m) }
                }
            }
            if best > 0 {
                let plural = best == 1 && words[i].t == "vitamins", run = words[i..<(i + best)]
                let said = Set(run.flatMap { NameMatch.forms($0.t) })
                // "D3" and "B12" are names enough.
                let partly: Set<Int> = plural || Self.isCoded(run) ? [] : meds.filter { m in !whole[m].allSatisfy { !NameMatch.forms($0).isDisjoint(with: said) } }
                add(Mention(from: i, to: i + best - 1, claim: Claim(meds: meds, partly: partly, each: plural)))
                i += best
                continue
            }
            let t = words[i].t
            // "Tablet" may be the one with a screen, "my tablets" are not.
            let isPill = !t.hasPrefix("tablet") || (t == "tablets" && (isIn(i - 1, SayWords.mine) || isIn(i - 1, ["all"])))
            if SayWords.every.contains(t) || SayWords.one.contains(t), isPill {
                // "Vitamin D ki goli" is still vitamin D.
                var b = i - 1
                while b >= 0, ["ki", "ka", "ke", "wali", "की", "का", "वाली"].contains(words[b].t) || SayWords.kinds.contains(words[b].t) && at[b] == nil { b -= 1 }
                let named = b >= 0 && b < i && at[b].map { !mentions[$0].claim.all } == true && words[b].stop == words[i].stop && !words[i].comma
                if !named { add(Mention(from: i, to: i, claim: Claim(all: true, single: !SayWords.every.contains(t)))) }
            }
            i += 1
        }
    }

    private mutating func add(_ m: Mention) {
        for k in m.from...m.to { at[k] = mentions.count }
        mentions.append(m)
    }

    // MARK: Places

    private func joined(_ a: Int, _ b: Int) -> Bool { a >= 0 && b < words.count && words[a].stop == words[b].stop }
    private func isIn(_ k: Int, _ s: Set<String>) -> Bool { words.indices.contains(k) && s.contains(words[k].t) }
    /// The words right before and after, with no comma or full stop in between.
    private func previous(_ k: Int) -> String? { joined(k - 1, k) && !words[k].comma ? words[k - 1].t : nil }
    private func next(_ k: Int, _ n: Int = 1) -> String? { joined(k, k + n) && !(k + 1...k + n).contains { words[$0].comma } ? words[k + n].t : nil }
    private func isPrevious(_ k: Int, _ s: Set<String>) -> Bool { previous(k).map(s.contains) ?? false }
    private func isNext(_ k: Int, _ s: Set<String>) -> Bool { next(k).map(s.contains) ?? false }

    /// The first word after `k` that is more than "my" or "the".
    private func object(after k: Int) -> Int? {
        var n = k + 1
        while joined(k, n), !words[n].comma {
            if at[n] == nil, isIn(n, SayWords.mine) || isIn(n, ["the", "a", "an", "all", "both", "with"]) { n += 1 } else { return n }
        }
        return nil
    }

    // MARK: Every word

    private static let free: Set<String> = [
        SayWords.I, SayWords.mine, SayWords.every, SayWords.one, SayWords.kinds, SayWords.li, SayWords.took, SayWords.hindiDid, SayWords.todo, SayWords.joiners, SayWords.small, SayWords.adverbs,
        SayWords.fillers, SayWords.food, SayWords.meals, SayWords.things, SayWords.body, SayWords.units, SayWords.today, SayWords.ofDay, SayWords.states, SayWords.did,
    ].reduce(into: []) { $0.formUnion($1) }

    /// Whether this word is understood where it stands.
    private func isKnown(_ k: Int) -> Bool {
        let t = words[k].t
        if let n = at[k] {
            // Half a name that wasn't taken may be anything: "Papa" of "Papa's BP tablet".
            guard claims.indices.contains(n), !claims[n].all, !claims[n].partly.isEmpty, claims[n].what == nil else { return isMine(k) }
        }
        guard !SayWords.leads.contains(t) || next(k) != nil else { return false }
        if Self.isNumber(t) || SayWords.numbers[t] != nil, isCounting(k) { return true }
        let isMe = isNext(k, SayWords.I.union(["we"]))
        switch t {
        // "Did I ...", "had I ...", "have I ...".
        case "did", "had": return !isMe && next(k) != nil && isMine(k)
        case "have": return isPrevious(k, ["to"]) || isNext(k, ["taken", "had", "just", "already", "done", "finished"])
        case "take": return isPrevious(k, ["did", "to"])
        case "this": return isNext(k, SayWords.ofDay)
        case "me": return isPrevious(k, ["remind"]) || isPrevious(k, SayWords.ofDay)
        case "for":
            return isNext(k, SayWords.meals.union(["today", "now", "half", "an"])) || (isNext(k, ["a"]) && object(after: k).map { isIn($0, SayWords.things) } == true) || next(k).flatMap(Self.value) != nil || (next(k) == "the" && next(k, 2) == "day")
        case "day": return previous(k) == "the" && k >= 2 && previous(k - 1) == "for"
        case "out": return isPrevious(k, ["worked", "went", "ate"])
        case "up": return isPrevious(k, ["woke", "got", "pick", "wake", "push", "pull"])
        case "is", "was", "are", "were", "am":
            if t == "am", let p = previous(k), Self.value(p) != nil { return true }
            return isPrevious(k, SayWords.body) || (isPrevious(k, SayWords.I) && isNext(k, SayWords.states)) || (t == "are" && isPrevious(k, SayWords.every))
        case "pm", "baje", "बजे", "oclock": return previous(k).flatMap(Self.value) != nil
        case "feeling": return isNext(k, SayWords.states)
        case "to": return isPrevious(k, ["went", "walked", "ran", "cycled", "came", "got", "need"]) || isErrand(k)
        case "half": return isNext(k, ["an", "a", "hour", "past"]) || isNext(k, SayWords.hours)
        case "past": return previous(k) == "half"
        case "ago", "pehle", "पहले": return isPrevious(k, SayWords.minutes.union(SayWords.hours)) || (isPrevious(k, ["se", "से"]) && k >= 2 && isPrevious(k - 1, SayWords.meals))
        case "before", "after": return object(after: k).map { isIn($0, SayWords.meals.union(SayWords.things)) } ?? false
        case "baad", "बाद", "saath", "साथ": return isPrevious(k, ["ke", "k", "के"])
        case "k": return isNext(k, ["saath", "baad"]) || previous(k).map(Self.isNumber) == true
        case "x": return previous(k).map(Self.isNumber) == true && next(k).map(Self.isNumber) == true
        case "ne": return isPrevious(k, ["main", "mai"])
        case "ho": return isNext(k, ["gaya", "gayi", "gaye"])
        case "kar": return isNext(k, SayWords.li.union(["diya", "di", "ke"]))
        case "diya", "di", "दिया", "दी": return isPrevious(k, ["bhar", "kar", "भर", "कर"])
        case "le", "kha", "pi", "ले", "खा", "पी": return isNext(k, SayWords.li) || (t == "pi" || t == "पी") && !isNext(k, SayWords.I)
        // Skipped what?
        case "skipped": return object(after: k).map { at[$0] != nil || isIn($0, SayWords.meals.union(SayWords.things)) } ?? false && isMine(k)
        case "do" where isPrevious(k, ["to"]): return next(k) != nil
        case "log": return k == 0
        // Also a person: "the bill", "bijli ka bill", "bill bhar diya".
        case "bill": return isPrevious(k, SayWords.things.union(SayWords.mine).union(SayWords.did).union(["the", "a", "ka", "pay"])) || isNext(k, ["bhar", "ka"])
        default: break
        }
        if Self.isNumber(t) || SayWords.numbers[t] != nil { return false }
        // "Took my meds and phone" to work.
        if SayWords.carried.contains(t), !isNext(k, SayWords.things), !isErrand(k) {
            var b = k - 1
            while joined(b, k), isIn(b, SayWords.mine) || isIn(b, ["the", "a", "an"]) { b -= 1 }
            return joined(b, k) && SayWords.did.union(["on", "of", "with"]).contains(words[b].t)
        }
        return Self.free.contains(t) && (!SayWords.did.contains(t) || isMine(k))
    }

    /// A number that counts, measures or tells the time. Not "in 2019", and not "took one".
    private func isCounting(_ k: Int) -> Bool {
        let t = words[k].t
        guard Self.value(t) != nil else { return false }
        if let n = next(k) {
            if SayWords.units.contains(n) || SayWords.clock.contains(n) || SayWords.food.contains(n) || SayWords.things.contains(n) || ["x", "a", "an"].contains(n) { return true }
            // "Two vitamin D", "one tablet of vitamin D". But "one pill" of all of them is not all.
            var m = k + 1
            while joined(k, m), !words[m].comma, at[m] == nil, isIn(m, SayWords.kinds) || isIn(m, ["of", "my"]) { m += 1 }
            if joined(k, m), !words[m].comma, let c = at[m], !mentions[c].claim.all { return true }
            if Self.value(n) != nil, isCounting(k + 1) { return true }
        }
        guard let p = previous(k) else { return false }
        return ["at", "around", "about", "x", "is", "was", "point"].contains(p) && !(p == "about" && next(k) == nil) || SayWords.body.contains(p) || (Self.isNumber(p) && k > 0 && isAfterMeasure(k - 1))
    }

    private func isAfterMeasure(_ k: Int) -> Bool {
        guard let p = previous(k) else { return false }
        return ["at", "around", "x", "is", "was"].contains(p) || SayWords.body.contains(p) || SayWords.things.contains(p) || (Self.isNumber(p) && isAfterMeasure(k - 1))
    }

    /// For what is done in English: nobody and nothing stands before it that could have done it. "Bill
    /// had breakfast, took my meds."
    private func isMine(_ v: Int) -> Bool {
        guard SayWords.did.contains(words[v].t) else { return true }
        var k = v - 1
        while joined(k, v), !words[k + 1].comma, at[k] == nil, isIn(k, SayWords.adverbs) || isIn(k, SayWords.today) || isIn(k, ["have"]), !isIn(k, SayWords.joiners) { k -= 1 }
        guard joined(k, v), !words[k + 1].comma else { return true }
        let t = words[k].t
        // He is also a person.
        if t == "bill" { return false }
        if at[k] == nil, SayWords.I.contains(t) || SayWords.joiners.contains(t) || SayWords.whens.contains(t) || Self.isNumber(t) { return true }
        if SayWords.meals.contains(t), !isPrevious(k, SayWords.mine.union(["the", "a"])) { return true }
        // What an earlier verb was about: "went to the gym took ...", "had two idlis took ...".
        var b = k
        while joined(b, v), !words[b + 1].comma, at[b] != nil || SayWords.things.contains(words[b].t) || SayWords.units.contains(words[b].t) || SayWords.food.contains(words[b].t) || SayWords.meals.contains(words[b].t) || SayWords.kinds.contains(words[b].t) { b -= 1 }
        guard joined(b, v), !words[b + 1].comma else { return false }
        let isThing = isIn(b, ["to", "on", "at"]) || Self.value(words[b].t) != nil
        // "Paid the bill took ...", "at the gym took ...". But "the gym took" is who took it.
        let isObject = isPrevious(b, SayWords.did.union(["to", "on", "at", "in", "with", "for", "after", "before"]))
        return isThing || SayWords.did.contains(words[b].t) || isObject && isIn(b, ["the", "a", "an"]) || isObject && SayWords.mine.contains(words[b].t) && (at[k] != nil || SayWords.food.contains(t) || SayWords.meals.contains(t) || SayWords.kinds.contains(t))
            || (at[k] != nil || SayWords.food.contains(t)) && (k + 1 - b) <= 2 && SayWords.joiners.contains(words[b].t) && b > 0
    }

    // MARK: Judging

    private func judge(_ n: Int) -> Claim {
        let m = mentions[n]
        if let c = afterVerb(m, SayWords.took.union(SayWords.li), .taken) ?? afterVerb(m, SayWords.skipped, .skipped)
            ?? beforeVerb(m, SayWords.li.union(["taken"]), .taken) ?? beforeVerb(m, SayWords.chhodi, .skipped) { return c }
        return m.claim
    }

    /// "Meds done", "finished my meds", "done with my morning meds": as the whole sentence they can only
    /// mean one thing. Beside anything else, "finished" may well be the pack.
    private func wholeSentence() -> Claim? {
        guard mentions.count == 1, mentions[0].claim.all, !mentions[0].claim.single, words.allSatisfy({ !$0.comma || $0.stop == words[0].stop }) else { return nil }
        let m = mentions[0]
        var from = 0, to = words.count - 1
        while from < m.from, isIn(from, SayWords.I) || isIn(from, SayWords.adverbs) || isIn(from, SayWords.today) { from += 1 }
        while to > m.to, isIn(to, SayWords.today) || isIn(to, SayWords.tail.subtracting(["done"])) || isIn(to, ["for"]) { to -= 1 }
        if to - 2 >= m.to, words[(to - 2)...to].map(\.t) == ["for", "the", "day"] { to -= 3 }
        var rest = words[from...to].map(\.t), claim = m.claim
        rest.remove(at: m.from - from)
        if let i = rest.firstIndex(where: { SayWords.ofDay.contains($0) }), i == m.from - from - 1 { claim.part = rest.remove(at: i) }
        rest.removeAll { SayWords.mine.contains($0) || ["all", "the", "are"].contains($0) }
        guard [["done"], ["finished"], ["done", "with"], ["finished", "with"], ["took"], ["had"], ["taken"]].contains(rest), !(rest == ["finished"] && isIn(m.to + 1, ["finished"])), !isIn(from, ["are", "with"]) else { return nil }
        claim.what = .taken
        claim.words = Set(claim.part.map { [$0] } ?? [])
        claim.times = claim.words
        return claim
    }

    /// "Took my vitamin D", "took omega and vitamin D".
    private func afterVerb(_ m: Mention, _ verbsOf: Set<String>, _ what: What) -> Claim? {
        var k = m.from - 1, between: [Int] = [], comma = words[m.from].comma, crossed = false, others = 0
        var claim = m.claim
        while k >= 0, joined(k, m.from) {
            if comma {
                // Only from one medicine to the next: "took omega, vitamin D".
                guard at[k] != nil || SayWords.kinds.contains(words[k].t) else { return nil }
                crossed = true
            }
            let t = words[k].t
            if at[k] == nil, verbsOf.contains(t) || (t == "take" && what == .taken && isPrevious(k, ["did"])) { break }
            // "All of my meds", but not "some of" or "one of" them.
            let of = t == "of" && (isIn(k - 1, ["all", "both"]) || isIn(k - 1, SayWords.kinds))
            guard of || at[k] != nil || SayWords.mine.contains(t) || SayWords.small.contains(t) || SayWords.kinds.contains(t) || SayWords.whens.contains(t) || SayWords.numbers[t] != nil || Int(t).map({ $0 < 10 }) == true else { return nil }
            if at[k] != nil { others += 1 }
            between.append(k)
            comma = words[k].comma
            k -= 1
        }
        guard k >= 0, joined(k, m.from), !(crossed && others == 0), !isAlsoAThing(m) else { return nil }

        claim.bareLi = isBareLi(k)
        var start = k
        if words[k].t == "take" { start -= 1 }
        if SayWords.li.contains(words[k].t) {
            // "Kha li vitamin d": only at the beginning, or the verb belongs to what came before.
            while start > 0, isIn(start - 1, SayWords.helpers), !words[start].comma { start -= 1 }
            guard start == 0 || words[start].comma || !joined(start - 1, start) || isIn(start - 1, SayWords.I) || isIn(start - 1, SayWords.joiners) || isIn(start - 1, SayWords.adverbs) else { return nil }
        }
        guard let left = before(start), let right = after(m.to, list: true) else { return nil }
        // "Took 2 vitamin D": the number right before the name.
        for b in between {
            if at[b] != nil || SayWords.joiners.contains(words[b].t) { break }
            if let c = Self.value(words[b].t) { claim.count = c; break }
        }
        return fill(claim, m, what, left + between.filter { at[$0] == nil } + right)
    }

    /// "Took the iron", "took a pan". A vitamin is nothing else, and neither is "the iron tablet".
    private func isAlsoAThing(_ m: Mention) -> Bool {
        guard !m.claim.all else { return false }
        let own = words[m.from...m.to].map(\.t), isPill = isNext(m.to, SayWords.kinds) || !SayWords.kinds.isDisjoint(with: own)
        guard !isPill, !own.contains("vitamin"), !own.contains("vitamins"), !Self.isCoded(words[m.from...m.to]) else { return false }
        // "Pan" is also what is had after dinner.
        return isPrevious(m.from, ["the", "a", "an"]) || own == ["pan"]
    }

    /// "Vitamin D le li", "omega aur vitamin d dono le li", "meds taken".
    private func beforeVerb(_ m: Mention, _ verbsOf: Set<String>, _ what: What) -> Claim? {
        var k = m.to + 1, between: [Int] = []
        while k < words.count, joined(m.to, k) {
            if words[k].comma, at[k] == nil { return nil }
            let t = words[k].t
            if at[k] == nil, verbsOf.contains(t) { break }
            // "Vitamin D ke baad khana khaya", "vitamin D ke liye": about something else.
            if k == m.to + 1, ["ke", "k", "के"].contains(t) { return nil }
            let withIt = (SayWords.meals.contains(t) || SayWords.drinks.contains(t)) && isIn(k + 1, ["ke", "k", "se", "के", "से"])
            let small = SayWords.small.contains(t) || SayWords.kinds.contains(t) || SayWords.helpers.contains(t) || SayWords.I.contains(t) || SayWords.whens.contains(t) || SayWords.around.contains(t)
            guard withIt || at[k] != nil || small || ["toh", "chhod", "chod", "se", "baad", "saath", "तो", "छोड़", "से", "बाद", "साथ"].contains(t) || Int(t).map({ $0 <= 24 }) == true else { return nil }
            between.append(k)
            k += 1
        }
        guard k < words.count, joined(m.to, k), !isAlsoAThing(m) else { return nil }
        // To its left only what can belong to it. "BP ki goli li".
        var i = m.from - 1, left: [Int] = [], count: Int?
        while i >= 0, joined(i, m.from), !words[i + 1].comma {
            let t = words[i].t
            if at[i] == nil {
                if SayWords.joiners.contains(t) || SayWords.did.contains(t) || SayWords.hindiDid.contains(t) || SayWords.li.contains(t) || SayWords.todo.contains(t) {
                    // "... ki dawai": whose? And "buy my meds taken" is nothing.
                    if isIn(i + 1, ["ki", "ka", "ke", "की", "का", "के"]) || SayWords.todo.contains(t) { return nil }
                    break
                }
                let small = SayWords.mine.contains(t) || SayWords.small.contains(t) || SayWords.kinds.contains(t) || SayWords.I.contains(t) || SayWords.adverbs.contains(t) || SayWords.whens.contains(t) || SayWords.around.contains(t)
                let withIt = SayWords.drinks.contains(t) && isIn(i + 1, ["ke", "k", "se", "के", "से"])
                guard small || withIt || SayWords.meals.contains(t) || Self.value(t).map({ $0 <= 24 }) == true
                    || ["log", "please", "ne", "se", "baad", "saath", "से", "बाद", "साथ"].contains(t) else { return nil }
                if i == m.from - 1 { count = Self.value(t) }
            }
            left.append(i)
            i -= 1
        }
        var end = k
        while joined(end, end + 1), !words[end + 1].comma, isIn(end + 1, SayWords.aux) || (what == .skipped && isIn(end + 1, ["di", "दी"])) { end += 1 }
        // "Li gayi": by whom?
        guard !isIn(end + 1, ["gayi", "gaya", "gaye", "गई", "गया"]) || !joined(end, end + 1), let right = after(end) else { return nil }
        var claim = m.claim
        claim.bareLi = isBareLi(k)
        claim.count = count
        return fill(claim, m, what, (left + between).filter { at[$0] == nil } + right + lead(before: i))
    }

    /// "Li" by itself, not "le li" or "kha li".
    private func isBareLi(_ k: Int) -> Bool {
        at[k] == nil && SayWords.bareLi.contains(words[k].t) && !(joined(k - 1, k) && !words[k].comma && SayWords.clearHelpers.contains(words[k - 1].t))
    }

    /// A bare "li" in a sentence that has a shopping word, or where the same "li" covers something that is not a
    /// medicine: "doodh aur dawai li", "sabzi li aur dawai li". "Poha khaya aur dawai li" is one verb each.
    private func bareLiMayBeBuying() -> Bool {
        let bare = words.indices.filter(isBareLi)
        guard !bare.isEmpty else { return false }
        if words.contains(where: { SayWords.shopping.contains($0.t) }) { return true }
        return bare.contains(where: coversMore)
    }

    /// Whether what stands before this "li", back to the verb of the clause before it, holds anything but the medicine.
    private func coversMore(_ v: Int) -> Bool {
        let verbs = SayWords.li.union(SayWords.did).union(SayWords.hindiDid).union(SayWords.helpers)
        var i = v - 1
        // "Le li" is "got": the "le" is no verb of its own here.
        if isIn(i, ["le", "ले"]), joined(i, v), !words[v].comma { i -= 1 }
        while i >= 0, joined(i, v), !words[i + 1].comma {
            let t = words[i].t
            if at[i] == nil, verbs.contains(t) { return false }
            if at[i] == nil, !isPlain(i) { return true }
            i -= 1
        }
        return false
    }

    /// A word that is no thing of its own beside a medicine.
    private func isPlain(_ k: Int) -> Bool {
        let t = words[k].t
        let sets = [SayWords.I, SayWords.mine, SayWords.small, SayWords.adverbs, SayWords.around, SayWords.fillers, SayWords.kinds, SayWords.every, SayWords.one, SayWords.whens, SayWords.today, SayWords.joiners, SayWords.tail, SayWords.aux]
        if sets.contains(where: { $0.contains(t) }) || Self.value(t) != nil || ["ne", "toh", "log", "please", "se", "baad", "saath", "ke", "k", "तो", "से", "बाद", "साथ"].contains(t) { return true }
        // "Doodh ke saath", "nashte ke baad", "BP ki goli".
        return (SayWords.drinks.contains(t) || SayWords.meals.contains(t)) && isNext(k, ["ke", "k", "se", "के", "से"]) || isNext(k, ["ki", "ka", "की", "का"])
    }

    private func fill(_ base: Claim, _ m: Mention, _ what: What, _ clause: [Int]) -> Claim {
        var c = base
        // "One medicine", whichever.
        c.what = base.all && base.count != nil ? nil : what
        let clause = clause + trail(after: max(clause.max() ?? 0, m.to))
        c.words = Set(clause.map { words[$0].t })
        c.both = !c.words.isDisjoint(with: SayWords.both)
        c.times = Set(clause.filter { k in
            let t = words[k].t
            // How long something took is no time of day; "ago" is.
            if SayWords.ofDay.contains(t) || SayWords.clock.contains(t) || (SayWords.ago.contains(t) && !isPrevious(k, ["se", "से"])) { return true }
            // "After breakfast", in the evening.
            if SayWords.parts[t] != nil { return !fits(k) }
            return Self.value(t) != nil && isClock(k)
        }.map { words[$0].t })
        if c.all, let p = [m.from - 1, m.from - 2].first(where: { clause.contains($0) && isIn($0, SayWords.ofDay) && ($0 == m.from - 1 || isIn(m.from - 1, ["ki", "wali", "की", "वाली"])) }) { c.part = words[p].t }
        c.clashes = words.indices.contains { !clause.contains($0) && at[$0] == nil && !isErrand($0) && (!fits($0) || $0 > m.to && isLongAfter($0)) }
        return c
    }

    /// What stands before the verb. Nil when it speaks against it.
    private func before(_ v: Int) -> [Int]? {
        var i = v - 1, clause: [Int] = []
        while i >= 0, joined(i, v), !words[i + 1].comma {
            if at[i] == nil, SayWords.joiners.contains(words[i].t) { break }
            // "Remind me I took ...", "need to have had ...".
            if at[i] == nil, SayWords.todo.contains(words[i].t), !SayWords.food.contains(words[i].t) { return nil }
            clause.append(i)
            i -= 1
        }
        return clause + lead(before: i)
    }

    private func isAboutTime(_ k: Int) -> Bool {
        let t = words[k].t
        return SayWords.whens.contains(t) || SayWords.around.contains(t) || SayWords.meals.contains(t) || SayWords.adverbs.contains(t) || Self.value(t) != nil || ["half", "past", "this", "se", "baad"].contains(t)
    }

    /// "This morning, ..." before a comma.
    private func lead(before i: Int) -> [Int] {
        guard i >= 0, i + 1 < words.count, words[i + 1].comma, joined(i, i + 1) else { return [] }
        var k = i, out: [Int] = []
        while k >= 0, joined(k, i) {
            guard isAboutTime(k) else { return [] }
            out.append(k)
            if words[k].comma { break }
            k -= 1
        }
        return out
    }

    /// "..., at 7", "... Around noon": a time by itself afterwards.
    private func trail(after e: Int) -> [Int] {
        var k = e + 1, out: [Int] = []
        guard k < words.count, words[k].comma || words[k].stop != words[e].stop else { return [] }
        let stop = words[k].stop
        while k < words.count, words[k].stop == stop, out.isEmpty || !words[k].comma {
            guard isAboutTime(k), !SayWords.joiners.contains(words[k].t) else { return [] }
            out.append(k)
            k += 1
        }
        return out
    }

    /// What stands after it, up to where something else begins. Nil when that isn't clear.
    /// `list`: "took omega and vitamin D back" is about both, so the last one's words count for all.
    private func after(_ e: Int, list: Bool = false) -> [Int]? {
        var k = e + 1, clause: [Int] = []
        while k < words.count, joined(e, k), !words[k].comma {
            let t = words[k].t
            if list, at[k] != nil { k += 1; continue }
            if list, ["and", "aur", "और"].contains(t) {
                var n = k + 1
                while isIn(n, SayWords.mine) || isIn(n, SayWords.small) || isIn(n, SayWords.kinds) { n += 1 }
                if joined(k, n), at[n] != nil, !words[n].comma { k = n; continue }
            }
            // "Took my meds and lunch to work", "took my meds and bag": carried, or the list isn't over.
            if at[k] == nil, SayWords.joiners.contains(t), let n = object(after: k), SayWords.things.contains(words[n].t), Self.value(words[n].t) == nil, next(n) == nil || isNext(n, SayWords.joiners) { return nil }
            if at[k] != nil || SayWords.joiners.contains(t) { break }
            let before = k - 1 > e ? words[k - 1].t : ""
            let number = Self.value(t) != nil && t.count <= 9 && (["at", "around", "about", "an", "half", "past"].contains(before) || Self.isNumber(before) || isIn(k + 1, SayWords.whens))
            let drink = SayWords.drinks.contains(t) && (["with", "a", "of"].contains(before) || isIn(k + 1, ["ke", "k", "se", "के", "से"]))
            let stomach = (t == "empty" && isNext(k, ["stomach"])) || (t == "stomach" && before == "empty")
            let day = (t == "for" && (isNext(k, ["today", "now"]) || next(k, 2) == "day")) || (t == "day" && before == "the")
            let glass = (t == "glass" && isNext(k, ["of"])) || (t == "of" && before == "glass")
            let small = SayWords.kinds.contains(t) || SayWords.whens.contains(t) || SayWords.around.contains(t) || SayWords.meals.contains(t) || SayWords.tail.contains(t)
            if small || drink || number || stomach || day || glass || ["this", "half", "past"].contains(t) || (["se", "baad", "saath", "से", "बाद", "साथ"].contains(t) && !before.isEmpty) {
                clause.append(k)
                k += 1
                continue
            }
            // A new clause, or its "I".
            if SayWords.goesOn.contains(t) || SayWords.I.contains(t) || (SayWords.body.contains(t) && next(k).map(Self.isNumber) == true) { break }
            return nil
        }
        // "With", "after", "the" have to lead somewhere: "took vitamin D with the dog".
        if let l = clause.last, ["with", "in", "on", "my", "a", "an", "the", "half", "before", "after", "at", "around", "about", "of", "for", "this"].contains(words[l].t) { return nil }
        return clause
    }

    // MARK: Times

    private func isClock(_ k: Int) -> Bool { isPrevious(k, ["at", "around", "about", "past"]) || isNext(k, SayWords.clock) || (previous(k).map(Self.isNumber) == true && isPrevious(k - 1, ["at", "around", "about"])) }

    /// Still to be done, so its time is no clue to what was.
    private func isErrand(_ k: Int) -> Bool {
        var b = k
        while joined(b, k) {
            if at[b] == nil, SayWords.todo.contains(words[b].t), isIn(b, ["need", "remind", "buy", "get", "pay"]) || b == k || isIn(b + 1, SayWords.mine) || isIn(b + 1, ["the", "a"]) { return true }
            if words[b].comma { return false }
            b -= 1
        }
        return false
    }

    /// "Took my meds, slept 7 hours": that was before the night.
    private func isLongAfter(_ k: Int) -> Bool { SayWords.longAfter.contains(words[k].t) || (isIn(k, ["so", "सो"]) && isNext(k, SayWords.hindiDid)) }

    /// Whether what this word says about the time can be about now. Only then is "took metformin" the
    /// dose that is due now.
    private func fits(_ k: Int) -> Bool {
        let t = words[k].t
        if let hours = SayWords.parts[t] { return hours.contains(now / 60) || hours.contains(now / 60 + 24) }
        if SayWords.ago.contains(t) { return isPrevious(k, SayWords.minutes) || isPrevious(k, ["se", "से"]) }
        guard let h = Self.value(t), isClock(k), !(isPrevious(k, ["past"]) || previous(k).map(Self.isNumber) == true) || isPrevious(k, ["at", "around", "about"]) else { return true }
        // Something counted: "squats at 40 kg", "at 7 km".
        if isNext(k, SayWords.units.subtracting(SayWords.hours).subtracting(SayWords.minutes)) { return true }
        guard (0...24).contains(h) else { return false }
        let minute = next(k).flatMap { Int($0) }.map { min($0, 59) } ?? 0, half = isIn(k + 1, SayWords.clock) ? words[k + 1].t : isIn(k + 2, ["am", "pm"]) ? words[k + 2].t : ""
        let hours = half == "am" ? [h % 12] : half == "pm" ? [h % 12 + 12] : h <= 12 ? [h % 12, h % 12 + 12] : [h % 24]
        return hours.contains { x in
            let d = abs(now - (x * 60 + minute))
            return min(d, 1440 - d) <= 180
        }
    }

    // MARK: Asked by the plan

    /// Whether the sentence says so for this medicine, plainly and everywhere it is named.
    /// `time`: the words the server took the time from: all of them, and no others.
    func says(_ what: What, med i: Int, time: String?) -> Claim? {
        guard isUnderstood else { return nil }
        let named = claims.filter { $0.meds.contains(i) }
        let about = named.isEmpty ? claims.filter(\.all) : named
        guard !about.isEmpty, about.allSatisfy({ $0.what == what && ($0.meds.count < 2 || $0.each) && !$0.partly.contains(i) }) else { return nil }
        let given = Set(SayMatch.tokens(time ?? ""))
        return about.first { c in
            // It has a time of its own.
            let own = given.contains { ["now", "abhi", "अभी"].contains($0) || SayWords.whens.contains($0) || SayWords.parts[$0] != nil || Self.value($0) != nil }
            return given.isSubset(of: c.words) && c.times.isSubset(of: given) && (own || !c.clashes)
        }
    }

    /// The sentence means all of them, and names this one besides: "my meds except metformin".
    func namesApart(_ i: Int) -> Bool { claims.contains(where: \.all) && claims.contains { $0.meds.contains(i) } }

    /// "Both my meds".
    var saysBoth: Bool { claims.contains { $0.all && $0.both } }

    func count(for i: Int) -> Int? { claims.first { $0.meds.contains(i) && $0.count != nil }?.count }

    /// "My morning meds", when that is all the sentence is about.
    var partOfDay: String? { claims.count == 1 ? claims[0].part : nil }
}
