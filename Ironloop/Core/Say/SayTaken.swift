import Foundation

/// Which medicines the sentence itself says were taken, or skipped. Nothing the server answered goes in
/// here: whatever that is, a medicine is marked without a question only when its own words and a verb
/// of taking stand together in the same clause, with nothing between or around them that this doesn't
/// understand. Everything else is asked. So the lists below may be incomplete: a missing word costs one
/// tap, never a wrong mark.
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
        /// The words of its clause, and those of them that say when.
        var words: Set<String> = []
        var times: Set<String> = []
    }

    private(set) var claims: [Claim] = []

    // MARK: Words

    private static func set(_ s: String) -> Set<String> { Set(s.split(whereSeparator: \.isWhitespace).map { SayMatch.tokens(String($0)).joined() }) }

    private static let took = set("took had popped swallowed gulped downed taken")
    /// These end a Hindi clause: "vitamin d le li".
    private static let li = set("li liya lee khayi khai khaya khaye khali leli leliya taken ली लीं लिया खाई खाईं खायी खाया खाए")
    private static let helpers = set("le kha pi ले खा")
    private static let skipped = set("skipped")
    private static let chhodi = set("chhodi chodi chhoddi छोड़ी छोड़")

    /// Say nothing about which medicines, in Hindi's own letters.
    static var vague: Set<String> { small.union(mine).union(I).union(set("सुबह शाम रात दोपहर आज कल नाश्ते खाने")) }
    static let every = set("meds medicine medicines medication medications dawa dawai dava davai dawaiya dawaiyan dawaiyaan davaiyan goliyan goliya goliyaan pills tablets capsules दवा दवाई दवाइयाँ दवाइयां दवाएँ दवाएं दवाईयां गोलियाँ गोलियां")
    static let one = set("med pill tablet capsule goli dose गोली")
    private static let kinds = set("tablet tablets tab tabs capsule capsules cap caps pill pills goli goliyan goliya dose doses drops syrup sachet supplement supplements medicine meds dawa dawai गोली दवा दवाई")

    private static let mine = set("my meri mera mere apni apna apne मेरी मेरा मेरे अपनी अपना अपने")
    private static let small = set("the a an this both all just only also too plus and aur ki ka ke ko wali wala bhi hi dono sab sabhi saari sari saare sare daily usual regular aap todays और की का के को वाली वाला भी ही दोनों सब सभी सारी सारे")
    private static let I = set("i ive maine mene main mai मैंने मैने")
    private static let adverbs = set("just already finally also then so okay ok yes yeah yep now today and aur phir fir have well hi hey first abhi aaj haan ha ji to toh और फिर अभी आज हाँ हां जी तो")
    private static let joiners = set("and aur then phir fir but lekin so magar और फिर लेकिन मगर")
    private static let numbers: [String: Int] = ["one": 1, "ek": 1, "two": 2, "do": 2, "teen": 3, "three": 3, "four": 4, "char": 4, "chaar": 4, "double": 2, "एक": 1, "दो": 2, "तीन": 3]

    private static let meals = set("breakfast lunch dinner supper brunch nashta nashte naashta khana khane food meal meals snack snacks bed bedtime नाश्ता नाश्ते खाना खाने")
    /// Say which dose. Reported or not, they have to be reckoned with.
    private static let whens = set("""
        yesterday kal parso last ago morning subah savere evening shaam sham night raat tonight afternoon dopahar noon midnight am pm baje earlier hour hours ghanta ghante minute minutes min mins days
        monday tuesday wednesday thursday friday saturday sunday कल परसों सुबह शाम रात दोपहर बजे घंटे घंटा मिनट
        """)
    private static let units = set("hour hours ghanta ghante minute minutes min mins days घंटे घंटा मिनट")
    private static let around = set("at around about by the in this on with after before right just now today aaj abhi late early time ke ki ko mein saath baad pehle se my an a को में साथ बाद पहले से आज अभी")
    /// "With milk", "doodh ke saath"; but "vitamin D milk" is something else.
    private static let drinks = set("water milk juice tea coffee curd paani doodh chai dahi पानी दूध चाय")
    private static let aux = set("thi tha the hai hain he h थी था थे है हैं")
    private static let tail = set("too also bhi already finally as well thanks please ok okay done hi भी ही")

    /// With one of these before it, it may not have happened, or not to you.
    private static let doubts = set("""
        didnt dont doesnt havent hasnt hadnt wont cant couldnt not never no none nor forgot forget forgotten missed miss skip skipping without nahi nahin nhi nai na mat bhool bhul bhula bhuli bhooli
        hardly rarely barely scarcely seldom usually often sometimes dream dreamt dreamed dreaming imagine imagined fake lie lied joke joking say says said tell tells told ask asks asked
        think maybe probably perhaps guess unsure might sure believe suppose supposed possibly shayad shaayad lagta yaad remember wish if unless whether would could should almost nearly pretend or ya agar kya
        will ill gonna going need needs must gotta remind remember plan planning until till while when before after
        bought buy buying order ordered pay paid refilled refill restocked picked finished finish ran stopped stop quit changed change switched switch started start replaced instead kharida kharidi khatam khatm band badli badla shuru
        नहीं नही न ना मत भूल शायद अगर या क्या खरीदी ख़रीदी खरीदा खत्म ख़त्म बंद बदली शुरू
        """)
    private static let people = set("""
        mom mum mummy mother maa ma dad papa daddy father wife husband son daughter kid kids child children baby brother sister bhai behen bhaiya didi bhabhi grandma grandpa dadi dada nani nana uncle aunty aunt cousin
        he she him her his hers their theirs them they who whose someone everyone everybody friend neighbour neighbor boss doctor nurse patient dog cat roommate flatmate colleague boyfriend girlfriend partner maid cook driver guard teacher trainer guy man woman boy girl lady person people team client you your we our us tum tumne tumhari aap aapne hamne humne hum gave give given
        usne unhone isne inhone unki uski iski माँ मां मम्मी पापा भाई बहन दीदी पत्नी पति बेटा बेटी उसने उन्होंने इसने डॉक्टर दादी दादा नानी नाना
        """)
    /// Something new begins here, or something else ended. Only ever used to tell where a clause stops.
    private static let verbs = set("""
        took had have ate eat eaten drank drink walked walk ran run jogged cycled did do done paid pay bought buy need needs remind reminder weighed weigh read meditated stretched slept woke went go got get made make called call
        finished opened forgot skipped missed didnt played cooked cleaned booked watched was were is add
        khaya khayi khaye khali piya pi pee kiya kiye kari gaya gayi aaya aayi uthा utha soya bhar bhara diya di de li liya bhool खाया खाई पी पिया किया गया गई दिया दी ली लिया भरा
        """)
    /// What a new clause may begin with instead.
    private static let topics = set("lunch breakfast dinner weight bp sugar pulse temp temperature oxygen note idea treadmill")
    /// "... but honestly not sure", "... or did I", "no I didn't".
    private static let backpedal = set("""
        i im ive honestly actually or did didnt not it that them sure maybe no nahi nahin nhi shayad take taken took have havent yet really was think so though probably perhaps guess dont know remember cant pata yaad li kya wait sorry oops if
        ya nope na never exactly entirely क्या नहीं शायद पता याद ली या
        """)
    private static let denies = set("didnt not no nahi nahin nhi havent never nope na or ya kya नहीं या क्या")
    private static let hedges = set("sure maybe think shayad probably perhaps guess remember pata yaad शायद पता याद")
    private static let takesBack: Set<String> = [
        "no i", "no wait", "wait no", "no actually", "actually no", "actually not", "actually i", "cancel that", "scratch that", "i mean", "i meant", "make that", "that was", "it was", "nahi nahi", "nahin nahin", "oh no", "no sorry", "sorry no", "ruko nahi", "arre nahi", "just kidding", "नहीं नहीं",
    ]
    private static let corrections = set("kidding correction rather meant oops wait matlab lol jk haha nvm mazak galti galat")
    private static let asking = set("did have has had should do does can could is was were when what how why where who kya kab kitni क्या कब कितनी")

    private static let asksOf = set("kya kab when what how why where who were was are is क्या कब"), clock = set("am pm baje बजे"), diya = set("di diya दी दिया")

    /// "... and gave it to mom", "... and spat it out": something else became of it.
    private static let undoing = set("it them vomited vomit puked threw spat back wapas returned lost ulti gir वापस उल्टी")
    private static let passive = set("gayi gaya gai jayegi jaegi jati jaati गई गया गयी जाएगी जाती")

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
    private var questions: Set<Int> = []
    private struct Mention { var from: Int; var to: Int; var claim: Claim }
    private var mentions: [Mention] = []
    /// For each word, the mention it is part of.
    private var at: [Int?] = []

    /// `names`: for each medicine what it may be called: its name, and its name with the strength.
    init(_ sentence: String, names: [[String]]) {
        split(sentence)
        find(names.map { $0.map { Set(SayMatch.tokens($0).flatMap { NameMatch.forms($0) }) } }, whole: names.map { Self.needed($0.first ?? "") })
        claims = mentions.indices.map(judge)
    }

    private mutating func split(_ sentence: String) {
        var part = "", comma = false, stop = 0, last: Character = " "
        func isStop(_ c: Character) -> Bool { "!?;\n।".contains(c) || (c == "." && !last.isNumber) }
        func isComma(_ c: Character) -> Bool { ",()[]{}\\|\"“”–—…".contains(c) }
        func close() {
            for (i, t) in SayMatch.tokens(part).enumerated() {
                words.append(Word(t: t, capital: i == 0 && part.first { $0.isLetter }?.isUppercase == true, comma: i == 0 && comma, stop: stop))
                if i == 0 { comma = false }
            }
            part = ""
        }
        for c in sentence {
            if isStop(c) || c == "." {
                close()
                if isStop(c) {
                    if c == "?" { questions.insert(stop) }
                    stop += 1
                    comma = false
                }
            } else if isComma(c) {
                close()
                comma = true
            } else if c == "&" || c == "+" || c == "/" {
                close()
                words.append(Word(t: c == "/" ? "or" : "and", comma: comma, stop: stop))
                comma = false
            } else if c.isWhitespace || c == ":" {
                close()
            } else {
                part.append(c)
            }
            last = c
        }
        close()
    }

    private static func isNumber(_ t: String) -> Bool { t.first?.isNumber == true }

    /// Whether these words can stand for a medicine at all: not "tablet", not "evening", not "d".
    private static func isName(_ run: ArraySlice<Word>) -> Bool {
        let own = run.map(\.t).filter { !kinds.contains($0) && !every.contains($0) && !small.contains($0) && !mine.contains($0) && !whens.contains($0) && !around.contains($0) && !verbs.contains($0) }
        if own.contains(where: { $0.count >= 3 && !isNumber($0) }) { return true }
        // "B12", "D3".
        return zip(own, own.dropFirst()).contains { !isNumber($0) && isNumber($1) }
    }

    /// The words that make up a name: not its numbers, not a "K" behind one, not "tablets".
    private static func needed(_ name: String) -> [String] {
        let t = SayMatch.tokens(name)
        return t.indices.filter { i in !isNumber(t[i]) && !kinds.contains(t[i]) && !(i > 0 && isNumber(t[i - 1])) }.map { t[$0] }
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
                let plural = best == 1 && words[i].t == "vitamins"
                let said = Set(words[i..<(i + best)].flatMap { NameMatch.forms($0.t) })
                // "D3" and "B12" are names enough.
                let run = words[i..<(i + best)]
                let coded = zip(run, run.dropFirst()).contains { !Self.isNumber($0.t) && $0.t.count == 1 && Self.isNumber($1.t) }
                let partly: Set<Int> = plural || coded ? [] : meds.filter { m in !whole[m].allSatisfy { !NameMatch.forms($0).isDisjoint(with: said) } }
                add(Mention(from: i, to: i + best - 1, claim: Claim(meds: meds, partly: partly, each: plural)))
                i += best
                continue
            }
            let t = words[i].t
            // Not "tablet": that may be the one with a screen.
            if Self.every.contains(t) || Self.one.contains(t), !t.hasPrefix("tablet") {
                // "Vitamin D ki goli" is still vitamin D.
                var b = i - 1
                while b >= 0, ["ki", "ka", "ke", "wali", "की", "का", "वाली"].contains(words[b].t) || Self.kinds.contains(words[b].t) && at[b] == nil { b -= 1 }
                let named = b >= 0 && b < i && at[b].map { !mentions[$0].claim.all } == true && words[b].stop == words[i].stop && !words[i].comma
                if !named { add(Mention(from: i, to: i, claim: Claim(all: true, single: !Self.every.contains(t)))) }
            }
            i += 1
        }
    }

    private mutating func add(_ m: Mention) {
        for k in m.from...m.to { at[k] = mentions.count }
        mentions.append(m)
    }

    // MARK: Judging

    private func joined(_ a: Int, _ b: Int) -> Bool { a >= 0 && b < words.count && words[a].stop == words[b].stop }
    private func isIn(_ k: Int, _ s: Set<String>) -> Bool { words.indices.contains(k) && s.contains(words[k].t) }

    private func judge(_ n: Int) -> Claim {
        let m = mentions[n]
        var claim = m.claim
        for (verbsOf, what) in [(Self.took.union(Self.li), What.taken), (Self.skipped, .skipped)] {
            if let c = afterVerb(m, claim, verbsOf, what) { return c }
        }
        for (verbsOf, what) in [(Self.li, What.taken), (Self.chhodi, .skipped)] {
            if let c = beforeVerb(m, claim, verbsOf, what) { return c }
        }
        claim.what = nil
        return claim
    }

    private func isAsked(_ stop: Int) -> Bool {
        if questions.contains(stop) { return true }
        guard let first = words.firstIndex(where: { $0.stop == stop }), isIn(first, Self.asking), joined(first, first + 1) else { return false }
        return isIn(first + 1, Self.I) || (isIn(first + 1, Self.mine) && !isIn(first, ["had", "have", "has"])) || words[first + 1].t == "we" || isIn(first, Self.asksOf)
    }

    /// "Took my vitamin D", "took omega and vitamin D".
    private func afterVerb(_ m: Mention, _ base: Claim, _ verbsOf: Set<String>, _ what: What) -> Claim? {
        var k = m.from - 1, between: [Int] = [], comma = words[m.from].comma, crossed = false, others = 0
        var claim = base
        while k >= 0, joined(k, m.from) {
            if comma {
                // Only from one medicine to the next: "took omega, vitamin D".
                guard at[k] != nil || Self.kinds.contains(words[k].t) else { return nil }
                crossed = true
            }
            let t = words[k].t
            if at[k] == nil, verbsOf.contains(t) || (t == "take" && what == .taken && isIn(k - 1, ["did"]) && joined(k - 1, k)) { break }
            // "All of my meds", but not "some of" or "one of" them.
            let of = t == "of" && (isIn(k - 1, ["all", "both"]) || isIn(k - 1, Self.kinds))
            guard of || at[k] != nil || Self.mine.contains(t) || Self.small.contains(t) || Self.kinds.contains(t) || Self.whens.contains(t) || Self.numbers[t] != nil || Int(t).map({ $0 < 10 }) == true else { return nil }
            if at[k] != nil { others += 1 }
            between.append(k)
            comma = words[k].comma
            k -= 1
        }
        guard k >= 0, joined(k, m.from), !(crossed && others == 0), !isAsked(words[k].stop) else { return nil }

        var start = k
        if words[k].t == "take" { start -= 1 }
        if Self.li.contains(words[k].t), words[k].t != "taken" {
            // "Kha li vitamin d": only at the beginning, or the verb belongs to what came before.
            while start > 0, isIn(start - 1, Self.helpers), !words[start].comma { start -= 1 }
            guard start == 0 || words[start].comma || !joined(start - 1, start) || isIn(start - 1, Self.I) || isIn(start - 1, Self.joiners) || isIn(start - 1, Self.adverbs) else { return nil }
        }
        let own = between.contains { Self.mine.contains(words[$0].t) }
        guard let left = before(start, own: own, what), let right = after(m.to, list: true) else { return nil }
        // "Took 2 vitamin D": the number right before the name.
        for b in between {
            if at[b] != nil || Self.joiners.contains(words[b].t) { break }
            if let c = Self.numbers[words[b].t] ?? Int(words[b].t) { claim.count = c; break }
        }
        return fill(claim, what, left + between.filter { at[$0] == nil } + right)
    }

    /// "Vitamin D le li", "omega aur vitamin d dono le li", "meds taken".
    private func beforeVerb(_ m: Mention, _ base: Claim, _ verbsOf: Set<String>, _ what: What) -> Claim? {
        var k = m.to + 1, between: [Int] = []
        while k < words.count, joined(m.to, k) {
            if words[k].comma, at[k] == nil { return nil }
            let t = words[k].t
            if at[k] == nil, verbsOf.contains(t) { break }
            // "Vitamin D ke baad khana khaya", "vitamin D ke liye": about something else.
            if k == m.to + 1, ["ke", "k", "के"].contains(t) { return nil }
            let meal = Self.meals.contains(t) && isIn(k + 1, ["ke", "k", "se", "के", "से"])
            let drink = Self.drinks.contains(t) && isIn(k + 1, ["ke", "k", "se", "के", "से"])
            let allowed = meal || drink || at[k] != nil || Self.small.contains(t) || Self.kinds.contains(t) || Self.helpers.contains(t) || Self.I.contains(t) || Self.whens.contains(t) || Self.around.contains(t)
                || ["to", "toh", "was", "is", "been", "chhod", "chod", "तो", "छोड़"].contains(t) || Int(t).map { $0 <= 24 } == true
            guard allowed else { return nil }
            between.append(k)
            k += 1
        }
        guard k < words.count, joined(m.to, k), !isAsked(words[k].stop) else { return nil }
        // To its left only what can belong to it. "Papa ne vitamin d li", "BP ki goli li".
        var i = m.from - 1, left: [Int] = [], own = false, count: Int?
        while i >= 0, joined(i, m.from), !words[i + 1].comma {
            let t = words[i].t
            if at[i] == nil {
                if Self.doubts.contains(t) { return nil }
                if Self.joiners.contains(t) || Self.verbs.contains(t) || Self.li.contains(t) {
                    // "... ki dawai": whose?
                    if isIn(i + 1, ["ki", "ka", "ke", "की", "का", "के"]) { return nil }
                    break
                }
                guard Self.mine.contains(t) || Self.small.contains(t) || Self.kinds.contains(t) || Self.I.contains(t) || Self.adverbs.contains(t) || Self.whens.contains(t) || Self.around.contains(t)
                    || Self.meals.contains(t) || Self.numbers[t] != nil || Int(t).map({ $0 <= 24 }) == true || ["mark", "log", "please"].contains(t) else { return nil }
                if Self.mine.contains(t) { own = true }
                if i == m.from - 1 { count = Self.numbers[t] ?? Int(t) }
            }
            left.append(i)
            i -= 1
        }
        guard !someoneElse(before: m.from, own: own) else { return nil }
        var end = k
        while joined(end, end + 1), !words[end + 1].comma, isIn(end + 1, Self.aux) || (words[k].t != "taken" && isIn(end + 1, Self.diya) && what == .skipped) { end += 1 }
        guard !isIn(end + 1, Self.passive), let right = after(end) else { return nil }
        var claim = base
        claim.count = count
        return fill(claim, what, (left + between).filter { at[$0] == nil } + right + lead(before: i))
    }

    private func fill(_ base: Claim, _ what: What, _ clause: [Int]) -> Claim {
        var c = base
        c.what = what
        c.words = Set(clause.map { words[$0].t })
        c.times = Set(clause.filter { k in
            let t = words[k].t
            // How long something took is no time of day; "ago" is.
            if Self.whens.contains(t), !Self.units.contains(t) { return true }
            return Self.isNumber(t) && (["at", "around", "about", "by"].contains(words.indices.contains(k - 1) ? words[k - 1].t : "") || isIn(k + 1, Self.clock))
        }.map { words[$0].t })
        return c
    }

    /// What stands before the verb. Nil when it speaks against it.
    private func before(_ v: Int, own: Bool, _ what: What) -> [Int]? {
        var i = v - 1, clause: [Int] = [], me = false
        while i >= 0, joined(i, v), !words[i + 1].comma {
            let t = words[i].t
            if at[i] == nil, Self.joiners.contains(t) { break }
            let meal = ["after", "before"].contains(t) && (isIn(i + 1, Self.meals) || (isIn(i + 1, Self.mine) && isIn(i + 2, Self.meals)))
            if Self.doubts.contains(t), !meal { return nil }
            if Self.people.contains(t) { return nil }
            if Self.I.contains(t) { me = true }
            clause.append(i)
            i -= 1
        }
        if !me {
            guard !someoneElse(before: v, own: own), !isStranger(v, own: own) else { return nil }
        }
        return clause + lead(before: i)
    }

    /// Somebody named earlier in the sentence, with no "I" in between.
    private func someoneElse(before v: Int, own: Bool) -> Bool {
        var i = v - 1
        while i >= 0, joined(i, v) {
            if Self.I.contains(words[i].t) { return false }
            if Self.people.contains(words[i].t) { return !own }
            i -= 1
        }
        return false
    }

    /// "Rahul took ...": a word this doesn't know right before the verb, with no other verb it could
    /// belong to.
    private func isStranger(_ v: Int, own: Bool) -> Bool {
        func known(_ k: Int) -> Bool {
            let t = words[k].t
            return Self.adverbs.contains(t) || Self.joiners.contains(t) || Self.whens.contains(t) || Self.around.contains(t) || Self.meals.contains(t) || Self.I.contains(t) || Self.isNumber(t) || Self.verbs.contains(t) || Self.topics.contains(t) || at[k] != nil
        }
        var k = v - 1, count = 0
        guard k >= 0, joined(k, v), !words[v].comma, !known(k) else { return false }
        // Names are written large, also in the middle; but so is every first word.
        if words[k].capital, k > 0, words[k - 1].stop == words[k].stop { return true }
        while k >= 0, joined(k, v), !known(k) {
            count += 1
            if words[k].comma { return !own && count <= 2 }
            k -= 1
        }
        // "On the treadmill took omega": a thing, people's names have no "the".
        if k >= 0, joined(k, v), ["the", "a", "an", "on", "with"].contains(words[k].t) { return false }
        // "Had two idlis took ...": what was had. A single word could still be who took it.
        if k >= 0, joined(k, v), Self.verbs.contains(words[k].t) { return !own && count == 1 }
        return !own && count <= 2
    }

    /// "This morning, ..." before a comma.
    private func lead(before i: Int) -> [Int] {
        guard i >= 0, i + 1 < words.count, words[i + 1].comma, joined(i, i + 1) else { return [] }
        var k = i, out: [Int] = []
        while k >= 0, joined(k, i) {
            let t = words[k].t
            guard Self.whens.contains(t) || Self.around.contains(t) || Self.meals.contains(t) || Self.adverbs.contains(t) || Self.isNumber(t) else { return [] }
            out.append(k)
            if words[k].comma { break }
            k -= 1
        }
        return out
    }

    /// What stands after it, up to where something else begins. Nil when that isn't understood, or when
    /// it is taken back further on.
    /// `list`: "took omega and vitamin D back" is about both, so the last one's words count for all.
    private func after(_ e: Int, list: Bool = false) -> [Int]? {
        var k = e + 1, clause: [Int] = []
        while k < words.count, joined(e, k), !words[k].comma {
            let t = words[k].t
            if list, at[k] != nil { k += 1; continue }
            if list, ["and", "aur", "और"].contains(t) {
                var n = k + 1
                while isIn(n, Self.mine) || isIn(n, Self.small) || isIn(n, Self.kinds) { n += 1 }
                if joined(k, n), at[n] != nil, !words[n].comma { k = n; continue }
            }
            if at[k] != nil || Self.joiners.contains(t) { break }
            let previous = k - 1 > e ? words[k - 1].t : ""
            let number = Self.isNumber(t) && t.count <= 2 && (["at", "around", "about", "by"].contains(previous) || Self.isNumber(previous) || isIn(k + 1, Self.whens))
            let drink = Self.drinks.contains(t) && (["with", "a", "of"].contains(previous) || isIn(k + 1, ["ke", "k", "se", "के", "से"]))
            if drink || Self.kinds.contains(t) || Self.whens.contains(t) || Self.around.contains(t) || Self.meals.contains(t) || Self.tail.contains(t) || number {
                clause.append(k)
                k += 1
                continue
            }
            // A new clause, or its "I".
            if Self.verbs.contains(t) || Self.topics.contains(t) || Self.I.contains(t) { break }
            return nil
        }
        // "With", "after", "the" have to lead somewhere: "took vitamin D with the dog".
        if let l = clause.last, ["with", "in", "on", "by", "my", "a", "an", "the", "half", "before", "after", "from", "at", "around", "about", "last"].contains(words[l].t) { return nil }
        return isTakenBack(from: k) ? nil : clause
    }

    private func isTakenBack(from k: Int) -> Bool {
        guard k < words.count else { return false }
        let rest = Array(words[k...])
        if zip(rest, rest.dropFirst()).contains(where: { Self.takesBack.contains("\($0.t) \($1.t)") }) || rest.contains(where: { Self.corrections.contains($0.t) }) { return true }
        var part: [String] = [], first = true
        func speaks(_ p: [String]) -> Bool {
            let head = p.prefix { Self.backpedal.contains($0) }
            if first, !Self.undoing.isDisjoint(with: p) { return true }
            guard !head.isEmpty else { return false }
            if head.count == p.count, head.contains(where: { Self.denies.contains($0) || Self.hedges.contains($0) }) { return true }
            return first && head.contains { Self.hedges.contains($0) }
        }
        for w in rest.indices {
            if rest[w].comma || Self.joiners.contains(rest[w].t) || (w > 0 && rest[w].stop != rest[w - 1].stop) {
                if speaks(part) { return true }
                if !part.isEmpty { first = false }
                part = []
            }
            if !Self.joiners.contains(rest[w].t) { part.append(rest[w].t) }
        }
        return speaks(part)
    }

    // MARK: Asked by the plan

    /// Whether the sentence says so for this medicine, plainly and everywhere it is named.
    /// `time`: the words the server took the time from: all of them, and no others.
    func says(_ what: What, med i: Int, time: String?) -> Claim? {
        let named = claims.filter { $0.meds.contains(i) }
        let about = named.isEmpty ? claims.filter(\.all) : named
        guard !about.isEmpty, about.allSatisfy({ $0.what == what && ($0.meds.count < 2 || $0.each) && !$0.partly.contains(i) }) else { return nil }
        let given = Set(SayMatch.tokens(time ?? ""))
        return about.first { c in
            given.isEmpty ? c.times.isEmpty : given.isSubset(of: c.words) && c.times.isSubset(of: given)
        }
    }

    func count(for i: Int) -> Int? { claims.first { $0.meds.contains(i) && $0.count != nil }?.count }
}
