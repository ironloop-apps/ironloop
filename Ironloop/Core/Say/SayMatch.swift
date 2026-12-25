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
        for c in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased() {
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
    /// Only named: nothing says what happened to it.
    case bare

    /// As `SayMatch.tokens` writes them.
    private static func spelled(_ words: [String]) -> Set<String> { Set(words.map { SayMatch.tokens($0).joined() }) }

    private static let no: Set<String> = spelled([
        "didnt", "dont", "doesnt", "havent", "hasnt", "hadnt", "wont", "cant", "couldnt", "not", "never", "forgot", "forget", "forgotten", "missed", "miss", "skipped", "skip", "skipping",
        "without", "nahi", "nahin", "nhi", "nai", "mat", "bhool", "bhul", "bhula", "bhuli", "bhooli", "chhod", "chhodi", "chod", "नहीं", "नही", "भूल",
    ])
    private static let will: Set<String> = spelled([
        "will", "ill", "gonna", "later", "need", "needs", "should", "must", "gotta", "lunga", "loonga", "lungi", "loongi", "leni", "lena", "khaunga", "khaungi", "karunga", "karungi", "tomorrow", "remind",
    ])
    private static let others: Set<String> = spelled([
        "mom", "mum", "mummy", "mother", "maa", "dad", "papa", "daddy", "father", "wife", "husband", "son", "daughter", "kid", "kids", "baby", "brother", "sister", "bhai", "behen", "bhaiya", "didi",
        "grandma", "grandpa", "dadi", "dada", "nani", "nana", "he", "she", "him", "her", "his", "their", "them", "they", "friend", "dog", "cat", "gave", "give",
    ])
    private static let verbs: Set<String> = spelled([
        "took", "take", "taken", "taking", "had", "have", "ate", "eaten", "popped", "swallowed", "did", "done", "finished", "drank", "li", "liya", "liye", "le", "lee", "lelo", "kha", "khaya", "khayi", "khali", "khai",
        "pi", "piya", "peeli", "paid", "pay", "bought", "forgot", "forget", "missed", "skipped", "skip", "bhool", "bhul", "didnt", "havent", "will", "need", "remind", "gave", "buy", "chewed", "drink", "applied", "used", "inhaled", "completed", "log", "logged", "mark", "marked",
        "gaya", "gayi", "gya", "kar", "kari", "kiya", "ली", "लिया", "खाई", "खा", "ले",
    ])

    private struct Piece { var words: [String]; var asks: Bool; var hard: Int }

    /// The parts of the sentence about one thing: those that name it, and their neighbours when they
    /// have no verb of their own. "Didn't take vitamin D and omega" is about both.
    /// `lead`: the words before the first of them that hang on nothing else ("This morning, ...").
    private static func parts(_ words: [String], in sentence: String) -> (mine: [Piece], lead: [String]) {
        var pieces: [Piece] = []
        var hard = 0, text = ""
        func close(asks: Bool) {
            var part: [String] = []
            for w in SayMatch.tokens(text) + ["and"] {
                if ["and", "aur", "then", "phir", "और", "but", "lekin"].contains(w) {
                    if !part.isEmpty { pieces.append(Piece(words: part, asks: asks, hard: hard)) }
                    part = []
                } else { part.append(w) }
            }
            text = ""
            hard += 1
        }
        var last: Character = " "
        for c in sentence.replacingOccurrences(of: "&", with: " and ") {
            // A point inside a number ends nothing.
            if ",;!?\n".contains(c) || (c == "." && !last.isNumber) { close(asks: c == "?") } else { text.append(c) }
            last = c
        }
        close(asks: false)
        guard !pieces.isEmpty else { return ([], []) }
        let keys = Set(words)
        var about = pieces.indices.filter { i in !words.isEmpty && !keys.isDisjoint(with: pieces[i].words.flatMap { NameMatch.forms($0) }) }
        if about.isEmpty { about = Array(pieces.indices) }
        var seen = Set(about)
        func hasVerb(_ i: Int) -> Bool { !verbs.isDisjoint(with: pieces[i].words) }
        for i in about where !hasVerb(i) {
            // Back to the verb it hangs on, across commas. Ahead within the same part ("vitamin D aur
            // omega nahi li"), or further when there is none before it.
            let before = pieces.indices.prefix(i).last(where: hasVerb)
            if let before { seen.insert(before) }
            if let f = pieces.indices.suffix(from: i + 1).first(where: hasVerb), before == nil || pieces[f].hard == pieces[i].hard { seen.insert(f) }
        }
        let first = seen.min() ?? 0
        return (seen.sorted().map { pieces[$0] }, first > 0 && !hasVerb(first - 1) ? pieces[first - 1].words : [])
    }

    /// Whether these time words belong to this thing, and not to another one in the same sentence.
    static func isAbout(_ words: [String], time: String, in sentence: String) -> Bool {
        let (mine, lead) = parts(words, in: sentence)
        return Set(SayMatch.tokens(time)).isSubset(of: Set(mine.flatMap(\.words) + lead))
    }

    private static let times: Set<String> = spelled([
        "yesterday", "kal", "parso", "last", "ago", "morning", "subah", "evening", "shaam", "sham", "night", "raat", "tonight", "afternoon", "dopahar", "am", "pm", "baje",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "कल", "सुबह", "शाम", "रात", "बजे",
    ])

    /// The sentence gives a time for this thing, though none was read from it.
    static func hasTime(_ words: [String], in sentence: String) -> Bool {
        let mine = parts(words, in: sentence).mine
        return mine.contains { p in
            !times.isDisjoint(with: p.words) || zip(p.words, p.words.dropFirst()).contains { $0 == "at" && Int($1) != nil }
        }
    }

    static func about(_ words: [String], in sentence: String) -> SayDoubt? {
        let mine = parts(words, in: sentence).mine
        guard !mine.isEmpty else { return nil }
        let all = Set(mine.flatMap(\.words))
        if mine.contains(where: \.asks) || mine.contains(where: { ["did", "have", "should", "kya"].contains($0.words.first ?? "") && ["i", "maine", "mene"].contains($0.words.dropFirst().first ?? "") }) { return .question }
        if !others.isDisjoint(with: all) { return .someoneElse }
        if !will.isDisjoint(with: all) { return .planned }
        if !no.isDisjoint(with: all) { return .denied }
        // "Take vitamin D at 9" is a wish; "took" is a fact.
        if all.contains("take"), all.isDisjoint(with: ["took", "taken", "did", "had"]) { return .planned }
        return all.isDisjoint(with: verbs) ? .bare : nil
    }
}
