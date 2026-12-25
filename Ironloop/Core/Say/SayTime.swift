import Foundation

/// When something was, or will be, from the words said about it. Read on the phone, because a dose
/// hangs on it. English, Hindi in Latin letters and the common Hindi words in their own.
struct SayWhen: Equatable {
    enum Kind { case now, clock, part, day }

    struct Reading: Equatable {
        /// The moment to note.
        var at: Date
        /// The time it lies in. For a clock time, that moment.
        var from: Date
        var to: Date
    }

    var kind: Kind
    /// The likeliest first. More than one when the words fit more: "at 9" said late in the evening.
    var readings: [Reading]
    /// Worked out by the server, or a stretch. Fine for a meal, not for a medicine.
    var loose = false

    var at: Date { readings[0].at }

    static func moment(_ kind: Kind, _ d: Date, loose: Bool = false) -> SayWhen {
        SayWhen(kind: kind, readings: [Reading(at: d, from: d, to: d)], loose: loose)
    }
}

enum SayTime {
    enum Part: String {
        case morning, afternoon, evening, night

        /// Hours after midnight; the night ends the next morning.
        var hours: (from: Int, to: Int) {
            switch self {
            case .morning: (4, 12)
            case .afternoon: (12, 17)
            case .evening: (16, 21)
            case .night: (19, 28)
            }
        }

        /// The time to note when only the part of the day is known.
        var usual: Int {
            switch self {
            case .morning: 9
            case .afternoon: 14
            case .evening: 18
            case .night: 21
            }
        }
    }

    /// Until then the day before is still going on: nobody up at one in the morning means the
    /// morning to come by "this morning".
    static let dayStarts = 4

    /// Words only, with numbers and letters apart: "2pm" is "2 pm", "10:30" stays.
    static func tokens(_ s: String) -> [String] {
        var out: [String] = [], word = ""
        func close() {
            while let c = word.last, c == ":" || c == "." { word.removeLast() }
            if !word.isEmpty { out.append(word) }
            word = ""
        }
        let text = s.lowercased().replacingOccurrences(of: "a.m.", with: "am").replacingOccurrences(of: "p.m.", with: "pm")
            .replacingOccurrences(of: "o'clock", with: "").replacingOccurrences(of: "o’clock", with: "")
        for c in text {
            if c.isNumber {
                if let l = word.last, !(l.isNumber || ((l == ":" || l == ".") && word.first?.isNumber == true)) { close() }
                word.append(c)
            } else if c == ":" || c == ".", word.last?.isNumber == true, !word.contains(":"), !word.contains(".") {
                word.append(c)
            } else if c.isLetter {
                if let l = word.last, !l.isLetter { close() }
                word.append(c)
            } else if c != "'" && c != "’" {
                close()
            }
        }
        close()
        return out
    }

    private static let small: Set<String> = [
        "at", "around", "about", "approx", "approximately", "roughly", "the", "on", "by", "of", "in", "ko", "ke", "ka", "ki", "me", "mein", "mai", "main",
        "par", "pe", "se", "hi", "tak", "early", "late", "with", "after", "before", "time", "baje", "bje", "baj", "बजे", "को", "में", "तक", "oclock", "it", "was", "karib", "lagbhag", "saath",
        "from", "today's", "sharp", "exactly", "baad", "going", "to", "my",
    ]
    private static let nowWords: Set<String> = ["now", "abhi", "अभी", "right", "just", "immediately", "currently", "moment"]
    private static let agoWords: Set<String> = ["ago", "back", "pehle", "pahle", "phle", "earlier", "before", "पहले"]
    private static let laterWords: Set<String> = ["in", "mein", "me", "after", "baad", "later", "within", "में", "बाद"]
    private static let parts: [String: Part] = [
        "morning": .morning, "subah": .morning, "subeh": .morning, "savere": .morning, "सुबह": .morning, "breakfast": .morning, "nashta": .morning, "nashte": .morning,
        "afternoon": .afternoon, "dopahar": .afternoon, "dopeher": .afternoon, "दोपहर": .afternoon, "lunch": .afternoon,
        "evening": .evening, "shaam": .evening, "sham": .evening, "शाम": .evening,
        "night": .night, "raat": .night, "rat": .night, "रात": .night, "tonight": .night, "dinner": .night, "bed": .night, "bedtime": .night, "sleep": .night,
    ]
    private static let weekdays: [String: Int] = [
        "sunday": 1, "sun": 1, "ravivar": 1, "itvaar": 1, "itwar": 1, "monday": 2, "mon": 2, "somvar": 2, "somwar": 2, "tuesday": 3, "tue": 3, "tues": 3, "mangalvar": 3, "mangalwar": 3,
        "wednesday": 4, "wed": 4, "budhvar": 4, "budhwar": 4, "thursday": 5, "thu": 5, "thurs": 5, "guruvar": 5, "guruwar": 5,
        "friday": 6, "fri": 6, "shukravar": 6, "shukrawar": 6, "saturday": 7, "sat": 7, "shanivar": 7, "shaniwar": 7,
    ]
    private static let minuteWords: Set<String> = ["min", "mins", "minute", "minutes", "minat", "mint", "मिनट"]
    private static let hourWords: Set<String> = ["hour", "hours", "hr", "hrs", "ghanta", "ghante", "ghnte", "ghanto", "घंटे", "घंटा"]
    private static let dayWords: Set<String> = ["day", "days", "din", "दिन"]

    /// Nil unless every word was understood: half a reading is worse than none. `ahead`: about
    /// something still to come, which decides what "kal" and "at 6" mean.
    static func parse(_ words: String, said: Date, ahead: Bool, calendar cal: Calendar = .current) -> SayWhen? {
        let t = tokens(words)
        guard !t.isEmpty else { return nil }
        var offset: Int?, part: Part?, weekday: Int?, lastWeek = false
        var hour: Int?, minute = 0, pm: Bool?
        var sawNow = false, sawThis = false, sameDay = false, dayBefore = false
        var i = 0
        func next(_ n: Int = 1) -> String? { i + n < t.count ? t[i + n] : nil }

        // "two hours ago", "in 20 minutes": a moment of its own.
        if let moment = relative(t, said: said, ahead: ahead, calendar: cal) { return moment }

        while i < t.count {
            let w = t[i]
            switch w {
            case "today", "aaj", "आज": offset = 0; sameDay = true
            case "yesterday", "yday": offset = -1; dayBefore = true
            case "tomorrow", "tmrw", "tmr", "tomo": offset = 1
            case "kal", "कल": offset = ahead ? 1 : -1; dayBefore = !ahead
            case "parso", "parson", "परसों": offset = ahead ? 2 : -2
            case "day" where next() == "before" && next(2) == "yesterday": offset = -2; i += 2
            case "day" where next() == "after" && next(2) == "tomorrow": offset = 2; i += 2
            case "last", "previous", "pichli", "pichle":
                if let n = next(), let p = parts[n], p == .night || p == .evening { offset = -1; part = p; i += 1 }
                else if let n = next(), weekdays[n] != nil { lastWeek = true }
                else { return nil }
            case "tonight": part = .night; sawThis = true
            case "this": sawThis = true
            case "before" where next() == "lunch": part = .morning; i += 1
            case "before" where next() == "dinner": part = .evening; i += 1
            case "noon": hour = 12; pm = true
            case "midnight": hour = 12; pm = false
            case "half" where next() == "past", "quarter" where next() == "past" || next() == "to":
                guard let n = next(2).flatMap(Int.init), (1...12).contains(n) else { return nil }
                let to = next() == "to"
                hour = to ? (n == 1 ? 12 : n - 1) : n
                minute = w == "half" ? 30 : to ? 45 : 15
                i += 2
            case "am": guard hour != nil else { return nil }; pm = false
            case "pm": guard hour != nil else { return nil }; pm = true
            case "earlier", "pehle", "पहले": if offset == nil { offset = 0; sameDay = true }
            default:
                if let p = parts[w] { part = p }
                else if let d = weekdays[w] { weekday = d }
                else if nowWords.contains(w) { sawNow = true }
                else if let c = clock(w) {
                    guard hour == nil else { return nil }
                    hour = c.0; minute = c.1
                    // "9 15", as dictation writes it.
                    if !w.contains(":"), !w.contains("."), let m = next(), m.count == 2, let n = Int(m), (10...59).contains(n) {
                        minute = n
                        i += 1
                    }
                    // "for 20 minutes" says how long, not when.
                    if let n = next(), minuteWords.contains(n) || hourWords.contains(n) || dayWords.contains(n) { return nil }
                } else if !small.contains(w) { return nil }
            }
            i += 1
        }

        let today = cal.startOfDay(for: said), saidHour = cal.component(.hour, from: said)
        let smallHours = saidHour < dayStarts
        func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today) ?? today }
        func time(_ h: Int, _ m: Int, on d: Date) -> Date {
            let base = h >= 24 ? (cal.date(byAdding: .day, value: 1, to: d) ?? d) : d
            return cal.date(bySettingHour: h % 24, minute: m, second: 0, of: base) ?? base
        }

        if let weekday {
            let now = cal.component(.weekday, from: said)
            let back = (now - weekday + 7) % 7
            // Today's own name means today when a time comes with it.
            let today = back == 0 && !lastWeek && (part != nil || hour != nil)
            offset = today ? 0 : ahead ? 7 - back : -(back == 0 ? 7 : back)
        }
        // "Today" after midnight is the day still going on.
        if sameDay, smallHours, !ahead { offset = -1 }
        /// "Yesterday" said after midnight: the day that just ended, or the one before it?
        let twoDays = dayBefore && smallHours && !ahead

        if var h = hour {
            var hours: [Int]
            if pm == nil, let part {
                switch part {
                case .morning: break
                case .afternoon, .evening: if h < 12 { h += 12 }
                case .night: if h == 12 { h = 24 } else if h < 4 { h += 24 } else if h < 12 { h += 12 }
                }
                hours = [h]
            } else if let pm {
                hours = [pm ? (h < 12 ? h + 12 : h) : (h == 12 ? 0 : h)]
                if part == .night, hours[0] < dayStarts { hours = [hours[0] + 24] }
            } else if h > 12 || h == 0 {
                hours = [h]
            } else {
                // 1 to 5 is the afternoon before it is the small hours; from 6 on it can be either.
                hours = h == 12 ? [12, 0] : h < 6 ? [h + 12, h] : [h, h + 12]
            }
            let slack: TimeInterval = 300
            func fits(_ d: Date) -> Bool { ahead ? d > said : d <= said.addingTimeInterval(slack) }
            var found: [Date]
            var loose = false
            if let offset {
                found = hours.map { time($0, minute, on: day(offset)) }.filter(fits)
                if hours.count > 1, found.count > 1, cal.component(.hour, from: found[1]) < 5 { found.removeLast() }
                if twoDays { found += found.map { cal.date(byAdding: .day, value: -1, to: $0) ?? $0 } }
            } else {
                let days = ahead ? [0, 1] : [0, -1]
                found = days.flatMap { d in hours.map { time($0, minute, on: day(d)) } }.filter(fits).sorted { ahead ? $0 < $1 : $0 > $1 }
                // A bare "at 2" is the afternoon's, unless you're up at that hour.
                let awake = found.filter { hours.count == 1 || cal.component(.hour, from: $0) >= 5 || (!ahead && smallHours && said.timeIntervalSince($0) < 6 * 3600) }
                if !awake.isEmpty { found = awake }
                if !ahead, let first = found.first {
                    // The same waking day only: at ten in the morning, "at 9" isn't last night.
                    let dayStart = time(dayStarts, 0, on: day(smallHours ? -1 : 0))
                    loose = first < dayStart
                    found = [first] + found.dropFirst().filter { $0 >= dayStart }
                }
            }
            guard !found.isEmpty else { return nil }
            return SayWhen(kind: .clock, readings: found.prefix(2).map { d in
                let d = ahead ? d : min(d, said)
                return .init(at: d, from: d, to: d)
            }, loose: loose)
        }

        if let part {
            func reading(_ n: Int) -> SayWhen.Reading {
                let from = time(part.hours.from, 0, on: day(n)), to = time(part.hours.to, 0, on: day(n))
                let usual = time(part.usual, 0, on: day(n))
                if ahead {
                    let at = usual > said ? usual : min(max(said.addingTimeInterval(3600), usual), to.addingTimeInterval(-60))
                    return .init(at: at, from: max(from, said), to: to)
                }
                return .init(at: min(usual, said), from: from, to: min(to, said))
            }
            if let offset {
                var all = [reading(offset)]
                if twoDays { all.append(reading(offset - 1)) }
                guard ahead ? all[0].to > said : all[0].from <= said else { return nil }
                return SayWhen(kind: .part, readings: all)
            }
            // "In the morning" said at ten is tomorrow's, "this morning" is not.
            let over = ahead && !sawThis && part != .night && time(part.usual, 0, on: today) <= said
            let tries = (ahead ? (over ? [1] : [0, 1]) : [0, -1]).map(reading)
            guard let r = tries.first(where: { ahead ? $0.at > said && $0.to > said : $0.from <= said }) else { return nil }
            return SayWhen(kind: .part, readings: [r])
        }

        if let offset {
            guard ahead ? offset >= 0 : offset <= 0 else { return nil }
            func reading(_ n: Int) -> SayWhen.Reading {
                let start = day(n), end = day(n + 1)
                if ahead { return .init(at: n == 0 ? said.addingTimeInterval(3600) : time(9, 0, on: start), from: start, to: end) }
                let last = end > said ? said : time(12, 0, on: start)
                return .init(at: last, from: start, to: min(end, said))
            }
            return SayWhen(kind: .day, readings: twoDays ? [reading(offset), reading(offset - 1)] : [reading(offset)])
        }
        return sawNow ? .moment(.now, said) : nil
    }

    private static func clock(_ w: String) -> (Int, Int)? {
        let parts = w.split(whereSeparator: { $0 == ":" || $0 == "." }).map(String.init)
        guard let h = parts.first.flatMap(Int.init), (0...23).contains(h) else { return nil }
        guard parts.count > 1 else { return (h, 0) }
        guard parts.count == 2, parts[1].count == 2, let m = Int(parts[1]), (0...59).contains(m) else { return nil }
        return (h, m)
    }

    private static func relative(_ t: [String], said: Date, ahead: Bool, calendar cal: Calendar) -> SayWhen? {
        var rest = t.filter { !["just", "about", "around", "only", "a", "an", "of", "karib", "lagbhag", "ek", "couple"].contains($0) || $0 == "couple" }
        var half = false
        if let i = rest.firstIndex(where: { ["half", "aadha", "aadhe", "adha"].contains($0) }) { half = true; rest.remove(at: i) }
        if rest.first == "couple" { rest[0] = "2" }
        if rest.first == "few" { rest[0] = "5" }
        // "in 20 minutes", "20 minutes ago", "2 ghante pehle", "ek ghante mein".
        var ago = false, later = false
        if let l = rest.last, agoWords.contains(l) { ago = true; rest.removeLast() }
        else if let l = rest.last, laterWords.contains(l) { later = true; rest.removeLast() }
        else if let f = rest.first, laterWords.contains(f) { later = true; rest.removeFirst() }
        guard ago != later, ahead == later, let unit = rest.last, rest.count <= 2 else { return nil }
        let n = rest.count == 2 ? Double(rest[0]) : 1
        guard var n, n > 0, n <= 600 else { return nil }
        if half { n = rest.count == 2 ? n + 0.5 : 0.5 }
        if dayWords.contains(unit), !half {
            let to = Int(n) * (ahead ? 1 : -1)
            guard let d = cal.date(byAdding: .day, value: to, to: cal.startOfDay(for: said)), let end = cal.date(byAdding: .day, value: 1, to: d) else { return nil }
            let hour = ahead ? 9 : 12
            return SayWhen(kind: .day, readings: [.init(at: cal.date(bySettingHour: hour, minute: 0, second: 0, of: d) ?? d, from: d, to: end)])
        }
        let seconds: Double
        if minuteWords.contains(unit) { seconds = n * 60 } else if hourWords.contains(unit) { seconds = n * 3600 } else { return nil }
        return .moment(.clock, said.addingTimeInterval(ahead ? seconds : -seconds))
    }

    /// The time of one entry. The words decide; where they can't be read, the server's own reading,
    /// marked as such. `ahead` things lie after `said`, the others before.
    static func of(_ e: SayEntry, sentence: String, said: Date, ahead: Bool, calendar cal: Calendar = .current) -> SayWhen {
        let server = e.at.flatMap { AskStamp.parse(time: $0) }.flatMap { d -> Date? in
            if ahead { return d > said ? d : nil }
            return d <= said.addingTimeInterval(300) && said.timeIntervalSince(d) < 31 * 86_400 ? min(d, said) : nil
        }
        // Words that were never said don't count.
        let all = Set(tokens(sentence)), words = e.time_words.map(tokens) ?? []
        let given = !words.isEmpty && words.allSatisfy(all.contains)
        if given, let read = parse(words.joined(separator: " "), said: said, ahead: ahead, calendar: cal) {
            // Of two readings, the one the server took from the rest of the sentence comes first.
            if let server, read.readings.count > 1, let i = read.readings.firstIndex(where: { abs($0.at.timeIntervalSince(server)) < 600 }), i > 0 {
                var r = read
                r.readings.insert(r.readings.remove(at: i), at: 0)
                return r
            }
            return read
        }
        // Without any words for it, a time in the past is the server's invention.
        if let server, ahead || !words.isEmpty { return .moment(.clock, server, loose: true) }
        return .moment(.now, said, loose: !words.isEmpty || server.map { abs($0.timeIntervalSince(said)) > 1800 } ?? false)
    }
}
