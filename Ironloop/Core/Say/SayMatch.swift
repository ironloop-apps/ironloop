import Foundation

/// Which of your own things a few words mean. Nothing is ever picked because it is the likelier one:
/// either one name fits, or several are offered.
enum SayMatch {
    /// How well the words fit a name.
    enum Fit: Int, Comparable {
        /// Every word is in the name, as written or as people shorten it ("vitamin D" for D3).
        case words = 1
        /// The same, but a word is only close ("metfromin"), or only begins like it.
        case close = 0

        static func < (a: Fit, b: Fit) -> Bool { a.rawValue < b.rawValue }
    }

    private static let fillers: Set<String> = [
        "my", "the", "of", "some", "meri", "mera", "mere", "apni", "apna", "wali", "wala", "waali", "ki", "ka", "ke", "ko", "ne", "and", "for", "bhi", "hi",
        "tablet", "tablets", "tab", "tabs", "capsule", "capsules", "cap", "caps", "pill", "pills", "goli", "goliya", "goliyan", "dose", "doses", "drops", "syrup", "sachet", "sachets", "strip",
        "medicine", "medicines", "meds", "med", "medication", "medications", "dawa", "dawai", "dawaiyan", "dava", "davai", "supplement", "supplements", "bill", "habit", "payment",
    ]

    /// Letters and numbers apart, accents and punctuation gone: "Omega-3" is "omega", "3".
    static func tokens(_ s: String) -> [String] {
        var out: [String] = [], word = ""
        let low = s.lowercased()
        for c in low.utf8.allSatisfy({ $0 < 0x80 }) ? low : low.map(plain).joined() {
            if c == "'" || c == "’" { continue }
            if c.isLetter || c.isNumber {
                if let l = word.last, l.isNumber != c.isNumber { out.append(word); word = "" }
                word.append(c)
            } else if !word.isEmpty {
                out.append(word)
                word = ""
            }
        }
        if !word.isEmpty { out.append(word) }
        return out
    }

    /// Without accents. Not in Hindi: there they are vowels, and "le" and "li" would become one word.
    private static func plain(_ c: Character) -> String {
        if c.isASCII || c.unicodeScalars.contains(where: { (0x0900...0x097F).contains($0.value) }) { return String(c) }
        return String(c).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// The words that tell one thing from another. "A vitamin" is a vitamin, "vitamin A" is another one.
    static func key(_ s: String) -> [String] {
        tokens(s).filter { !fillers.contains($0) }.drop { ["a", "an", "one", "ek"].contains($0) }.map { $0 }
    }

    /// The words of `name` that were really said. What the server made of them doesn't count.
    static func spoken(_ name: String, in sentence: String) -> [String] {
        let words = key(name)
        let all = Set(tokens(sentence).flatMap { NameMatch.forms($0) })
        // "Push ups", said as one word.
        if words.count > 1, !NameMatch.forms(words.joined()).isDisjoint(with: all) { return words }
        return words.filter { !NameMatch.forms($0).isDisjoint(with: all) }
    }

    /// The words are the name, all of it: "pull ups" for Pull-up, not for Weighted Pull Ups.
    static func isWhole(_ words: [String], _ name: String) -> Bool {
        let have = tokens(name)
        if !NameMatch.forms(words.joined()).isDisjoint(with: NameMatch.forms(have.joined())) { return true }
        let forms = Set(have.flatMap { NameMatch.forms($0) })
        return have.count == words.count && words.allSatisfy { !NameMatch.forms($0).isDisjoint(with: forms) }
    }

    static func fit(_ words: [String], _ name: String) -> Fit? {
        let have = tokens(name)
        guard !words.isEmpty else { return nil }
        // "Omega 3", "omega3" and "d 3" are the same however they're spaced.
        if !NameMatch.forms(words.joined()).isDisjoint(with: NameMatch.forms(have.joined())) { return .words }
        var worst = Fit.words
        for w in words {
            let forms = NameMatch.forms(w)
            if have.contains(where: { !forms.isDisjoint(with: NameMatch.forms($0)) }) { continue }
            guard w.count >= 4, !w.contains(where: \.isNumber), have.contains(where: { near(w, $0) }) else { return nil }
            worst = .close
        }
        return worst
    }

    private static func near(_ a: String, _ b: String) -> Bool {
        guard b.count >= 4 else { return false }
        if a.hasPrefix(b) || b.hasPrefix(a) { return true }
        let limit = min(a.count, b.count) >= 8 ? 2 : 1
        return min(a.count, b.count) >= 5 && distance(a, b, limit: limit) <= limit
    }

    /// Letters to change, add, drop or swap.
    static func distance(_ a: String, _ b: String, limit: Int = .max) -> Int {
        let a = Array(a), b = Array(b)
        guard abs(a.count - b.count) <= limit else { return abs(a.count - b.count) }
        var before: [Int] = [], last = Array(0...b.count)
        for i in 1...max(1, a.count) where !a.isEmpty {
            var row = [i] + Array(repeating: 0, count: b.count)
            for j in stride(from: 1, through: b.count, by: 1) {
                row[j] = min(last[j] + 1, row[j - 1] + 1, last[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { row[j] = min(row[j], before[j - 2] + 1) }
            }
            before = last
            last = row
        }
        return last[b.count]
    }

    struct Found<T> {
        var items: [T]
        /// One, and by its own words.
        var sure: Bool
        /// One, by words close to its own, and the server means the same one.
        var agreed: Bool
    }

    /// The things that `name` may mean. `match` is the server's own pick: it can add doubt, never
    /// take it away.
    static func find<T>(_ entry: SayEntry, sentence: String, in all: [T], names: (T) -> [String]) -> Found<T> {
        let words = spoken(entry.name, in: sentence)
        let picked = entry.match.isEmpty ? nil : all.firstIndex { t in names(t).contains { $0.prefix(80) == entry.match } }
        var hits = Self.hits(words, .words, all, names)
        let close = hits.isEmpty
        if close { hits = Self.hits(words, .close, all, names) }
        let agrees = picked.map(hits.contains) ?? true
        if !agrees, let picked { hits.append(picked) }
        let one = hits.count == 1 && agrees
        return Found(items: hits.map { all[$0] }, sure: one && !close, agreed: one && picked != nil)
    }

    private static func hits<T>(_ words: [String], _ least: Fit, _ all: [T], _ names: (T) -> [String]) -> [Int] {
        all.indices.filter { i in names(all[i]).contains { fit(words, $0).map { $0 >= least } ?? false } }
    }
}

/// Signs in the sentence itself that something did not happen, whatever was read into it.
enum SayDoubt: Equatable {
    /// "didn't take", "forgot", "nahi li"
    case denied
    /// "will take", "need to"
    case planned
    /// "did I take ...?"
    case question
    /// "gave mum her ..."
    case someoneElse
    /// "I think I took", "not sure", "shayad"
    case unsure
    /// Only named: nothing says what happened to it.
    case bare

    /// As `SayMatch.tokens` writes them.
    private static func spelled(_ words: [String]) -> Set<String> { Set(words.map { SayMatch.tokens($0).joined() }) }

    private static let no: Set<String> = spelled([
        "didnt", "dont", "doesnt", "havent", "hasnt", "hadnt", "wont", "cant", "couldnt", "not", "never", "forgot", "forget", "forgotten", "missed", "miss", "skipped", "skip", "skipping",
        "without", "nahi", "nahin", "nhi", "nai", "mat", "bhool", "bhul", "bhula", "bhuli", "bhooli", "chhod", "chhodi", "chod", "नहीं", "नही", "भूल",
    ])
    private static let hedges: Set<String> = spelled([
        "think", "maybe", "probably", "perhaps", "guess", "unsure", "might", "sure", "believe", "suppose", "possibly", "shayad", "shaayad", "lagta", "yaad", "remember", "शायद",
    ])
    private static let will: Set<String> = spelled([
        "will", "ill", "gonna", "later", "need", "needs", "should", "must", "gotta", "lunga", "loonga", "lungi", "loongi", "leni", "lena", "khaunga", "khaungi", "karunga", "karungi", "tomorrow", "remind",
    ])
    private static let others: Set<String> = spelled([
        "mom", "mum", "mummy", "mother", "maa", "dad", "papa", "daddy", "father", "wife", "husband", "son", "daughter", "kid", "kids", "baby", "brother", "sister", "bhai", "behen", "bhaiya", "didi",
        "grandma", "grandpa", "dadi", "dada", "nani", "nana", "he", "she", "him", "her", "his", "their", "them", "they", "friend", "dog", "cat", "gave", "give",
    ])
    fileprivate static let verbs: Set<String> = spelled([
        "took", "take", "taken", "taking", "had", "have", "ate", "eaten", "popped", "swallowed", "did", "done", "finished", "drank", "li", "liya", "liye", "le", "lee", "leli", "leliya", "lelo", "kha", "khaya", "khayi", "khali", "khai",
        "pi", "piya", "peeli", "paid", "pay", "bought", "forgot", "forget", "missed", "skipped", "skip", "bhool", "bhul", "didnt", "havent", "will", "need", "remind", "gave", "buy", "chewed", "drink", "applied", "used", "inhaled", "completed", "log", "logged", "mark", "marked",
        "gaya", "gayi", "gya", "kar", "kari", "kiya", "bhar", "bhara", "bhari", "diya", "diye", "chukaya", "chukaye", "was", "were", "got", "made", "ली", "लिया", "खाई", "खा", "ले",
    ])

    // MARK: Which words are about it

    /// The sentence cut into the parts that each say one thing, along commas, "and" and the clauses
    /// the server found. Where the server cuts can only narrow what is looked at to words that are
    /// really there; words it left out stay with the parts on both sides of them.
    struct Sentence {
        fileprivate struct Piece {
            var words: [String] = []
            /// Said just before the clause the server found: "I did not take", then the name.
            var gap: [String] = []
            var all: [String] { gap + words }
            var asks = false
            /// Which stretch between commas and full stops it is in.
            var hard = 0
            /// Of which entries, when the server gave their words: two medicines often share theirs.
            var entries: Set<Int> = []
        }

        fileprivate var pieces: [Piece] = []
        private var kinds: [SayEntry.Kind]

        init(_ text: String, _ entries: [SayEntry] = []) {
            kinds = entries.map(\.kind)
            struct Word { var text: String; var hard: Int; var joins = false; var entries: Set<Int> = []; var starts = false }
            var words: [Word] = [], questions: Set<Int> = []
            var hard = 0, part = ""
            func close(asks: Bool) {
                words += SayMatch.tokens(part).map { Word(text: $0, hard: hard, joins: SayDoubt.joiners.contains($0)) }
                if asks { questions.insert(hard) }
                part = ""
                hard += 1
            }
            var last: Character = " "
            for c in text.replacingOccurrences(of: "&", with: " and ") {
                // A point inside a number ends nothing.
                if ",;!?\n।".contains(c) || (c == "." && !last.isNumber) { close(asks: c == "?") } else { part.append(c) }
                last = c
            }
            close(asks: false)

            // Each clause where it stands, looked for from the one before it on.
            var from = 0
            for (n, e) in entries.enumerated() {
                let said = SayMatch.tokens(e.said)
                guard !said.isEmpty, said.count <= words.count else { continue }
                let places = (0...(words.count - said.count)).filter { at in said.indices.allSatisfy { words[at + $0].text == said[$0] } }
                guard let at = places.first(where: { $0 >= from }) ?? places.first else { continue }
                words[at].starts = true
                for k in said.indices { words[at + k].entries.insert(n) }
                from = at + 1
            }
            for k in words.indices {
                let w = words[k]
                if w.joins { continue }
                let new = k == 0 || words[k - 1].joins || words[k - 1].hard != w.hard || w.starts
                if new {
                    var piece = Piece(asks: questions.contains(w.hard), hard: w.hard, entries: w.entries)
                    var b = k - 1
                    while w.starts, b >= 0, words[b].hard == w.hard, !words[b].joins, words[b].entries.isEmpty {
                        piece.gap.insert(words[b].text, at: 0)
                        b -= 1
                    }
                    pieces.append(piece)
                }
                pieces[pieces.count - 1].words.append(w.text)
            }
        }

        private func hasVerb(_ i: Int) -> Bool { !SayDoubt.verbs.isDisjoint(with: pieces[i].words) }

        /// The parts about one entry: those that name it, and their neighbours when they have no verb
        /// of their own. "Didn't take vitamin D and omega" is about both. `lead`: the words before the
        /// first of them that hang on nothing else ("This morning, ...").
        fileprivate func parts(of n: Int?, naming names: [String]) -> (mine: [Piece], lead: [String]) {
            guard !pieces.isEmpty else { return ([], []) }
            let own = pieces.indices.filter { i in n.map { pieces[i].entries.contains($0) } ?? false }
            let around = own.isEmpty ? Array(pieces.indices) : own
            func named(_ i: Int) -> Int {
                let forms = Set(pieces[i].words.flatMap { NameMatch.forms($0) })
                return names.filter { !NameMatch.forms($0).isDisjoint(with: forms) || forms.contains(names.joined()) }.count
            }
            // The part with the most of its name: the "d" of "pan d" isn't vitamin D's.
            let most = around.map(named).max() ?? 0
            let about = most == 0 ? around : around.filter { named($0) == most }
            let kind = n.flatMap { kinds.indices.contains($0) ? kinds[$0] : nil }
            func sameKind(_ i: Int) -> Bool { pieces[i].entries.contains { kinds[$0] == kind } }
            /// A medicine hangs on any verb before it, so that a "forgot" is never overlooked.
            func reaches(_ i: Int) -> Bool { kind == nil || kind == .dose || pieces[i].entries.isEmpty || sameKind(i) }
            var seen = Set(about)
            // All the server took for this one alone: "..., but honestly not sure".
            if let n { seen.formUnion(own.filter { pieces[$0].entries == [n] }) }
            for i in about where !hasVerb(i) {
                let before = pieces.indices.prefix(i).last(where: hasVerb)
                if let before, reaches(before) { seen.insert(before) }
                // Ahead within the same stretch when it goes on about the same kind of thing ("vitamin D
                // aur omega nahi li"), or anywhere when nothing before it has a verb.
                if let f = pieces.indices.suffix(from: i + 1).first(where: hasVerb) {
                    if before == nil ? reaches(f) : pieces[f].hard == pieces[i].hard && (sameKind(f) || pieces[f].entries.isEmpty) { seen.insert(f) }
                }
            }
            let first = seen.min() ?? 0
            return (seen.sorted().map { pieces[$0] }, first > 0 && !hasVerb(first - 1) ? pieces[first - 1].all : [])
        }

        /// "Took vitamin D and omega, no I didn't": taken back somewhere after it.
        fileprivate func takenBack(after words: [String]) -> Bool {
            let all = pieces.flatMap(\.words)
            guard let start = all.firstIndex(where: { words.contains($0) }) else { return false }
            let rest = Array(all[start...])
            return zip(rest, rest.dropFirst()).contains { SayDoubt.takesBack.contains("\($0) \($1)") }
        }
    }

    fileprivate static let joiners: Set<String> = spelled(["and", "aur", "then", "phir", "और", "but", "lekin"])
    fileprivate static let takesBack: Set<String> = [
        "no i", "no wait", "wait no", "no actually", "actually no", "actually not", "actually i", "cancel that", "scratch that", "nahi nahi", "nahin nahin", "oh no", "no sorry", "sorry no", "ruko nahi", "arre nahi",
    ]

    /// Whether these time words belong to this thing, and not to another one in the same sentence.
    static func isAbout(_ n: Int?, _ words: [String], time: String, in sentence: Sentence) -> Bool {
        let (mine, lead) = sentence.parts(of: n, naming: words)
        return Set(SayMatch.tokens(time)).isSubset(of: Set(mine.flatMap(\.all) + lead))
    }

    private static let times: Set<String> = spelled([
        "yesterday", "kal", "parso", "last", "ago", "morning", "subah", "evening", "shaam", "sham", "night", "raat", "tonight", "afternoon", "dopahar", "am", "pm", "baje",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "कल", "सुबह", "शाम", "रात", "बजे",
    ])

    /// The sentence gives a time for this thing, though none was read from it.
    static func hasTime(_ n: Int?, _ words: [String], in sentence: Sentence) -> Bool {
        // "7 baje khana khaya aur omega li": the seven is the meal's.
        let mine = sentence.parts(of: n, naming: words).mine.filter { p in p.entries.isEmpty || n.map { p.entries.contains($0) } ?? true }
        return mine.contains { p in
            !times.isDisjoint(with: p.all) || zip(p.all, p.all.dropFirst()).contains { $0 == "at" && Int($1) != nil }
        }
    }

    /// `n`: which entry it is, `words`: how it was named.
    static func about(_ n: Int?, _ words: [String], in sentence: Sentence, careful: Bool = false) -> SayDoubt? {
        let mine = sentence.parts(of: n, naming: words).mine
        guard !mine.isEmpty else { return nil }
        let all = Set(mine.flatMap(\.all))
        if careful, sentence.takenBack(after: words) { return .denied }
        if mine.contains(where: \.asks) || mine.contains(where: { ["did", "have", "should", "kya"].contains($0.all.first ?? "") && ["i", "maine", "mene"].contains($0.all.dropFirst().first ?? "") }) { return .question }
        if !others.isDisjoint(with: all) { return .someoneElse }
        if !will.isDisjoint(with: all) { return .planned }
        if !no.isDisjoint(with: all) { return .denied }
        if !hedges.isDisjoint(with: all) { return .unsure }
        // "Take vitamin D at 9" is a wish; "took" is a fact.
        if all.contains("take"), all.isDisjoint(with: ["took", "taken", "did", "had"]) { return .planned }
        return all.isDisjoint(with: verbs) ? .bare : nil
    }
}
