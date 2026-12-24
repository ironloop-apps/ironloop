import Foundation

/// Simple on-device sorting until the server has answered. Never guesses on sensitive text.
enum CaptureRules {
    /// Card-like digit runs (13–19 digits, spaces or dashes allowed) — refuse to file these.
    static func looksLikeCardNumber(_ s: String) -> Bool {
        s.range(of: #"(?<!\d)(?:\d[ -]?){12,18}\d(?!\d)"#, options: .regularExpression) != nil
    }

    static func guess(_ text: String) -> CaptureBucket {
        let t = text.lowercased()
        let starts = { (words: [String]) in words.contains { t.hasPrefix($0 + " ") || t == $0 } }
        if starts(["buy", "get", "order", "pick up"]) { return .shopping }
        if starts(["remind", "remember"]) || t.contains(" tomorrow") || t.contains(" tonight") { return .reminder }
        if starts(["idea", "maybe", "what if"]) || t.hasPrefix("idea:") { return .idea }
        if starts(["call", "pay", "book", "email", "fix", "send", "renew", "clean", "finish"]) { return .todo }
        return looksLikeShopping(t) ? .shopping : .inbox
    }

    /// A time mentioned in the text ("tomorrow at 6pm", "on Friday"), found on the phone so reminders
    /// work even when the server can't be reached. Only future times within a year count; a day with
    /// no time means 9 in the morning.
    static func remindDate(_ text: String, now: Date = .now, calendar: Calendar = .current) -> Date? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let found = detector.firstMatch(in: text, range: range)?.date else { return nil }
        var date = found
        let parts = calendar.dateComponents([.hour, .minute, .second], from: found)
        let saysNoon = text.lowercased().contains("noon") || text.contains("12")
        // The detector puts date-only mentions at midday.
        if parts.hour == 12, parts.minute == 0, parts.second == 0, !saysNoon {
            date = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: found) ?? found
        }
        guard date > now, date < now.addingTimeInterval(366 * 86400) else { return nil }
        return date
    }

    /// The note without the time phrase the reminder was taken from, so "call the bank
    /// tomorrow at 11am" reads "call the bank" under a "Tomorrow 11:00 AM" reminder. Small
    /// joining words left at the cut ("on", "at", "by") go too. Unchanged if nothing is left.
    static func withoutDate(_ text: String) -> String {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
              let match = detector.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(match.range, in: text) else { return text }
        let joiners: Set<String> = ["on", "at", "by", "for", "this", "next", "before", "around", "@"]
        func trimmed(_ part: Substring, fromEnd: Bool) -> String {
            var words = part.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            while let w = fromEnd ? words.last : words.first,
                  joiners.contains(w.lowercased().trimmingCharacters(in: .punctuationCharacters)) {
                if fromEnd { words.removeLast() } else { words.removeFirst() }
            }
            return words.joined(separator: " ")
        }
        let before = trimmed(text[..<r.lowerBound], fromEnd: true)
        let after = trimmed(text[r.upperBound...], fromEnd: false)
        let joined = [before, after].filter { !$0.isEmpty }.joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-–—").union(.whitespaces))
        return joined.isEmpty ? text : joined
    }

    /// ISO 8601 with a timezone, or without one (then it is the phone's local time).
    static func parseRemindAt(_ s: String) -> Date? {
        if let d = try? Date(s, strategy: .iso8601) { return d }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm"] {
            f.dateFormat = format
            if let d = f.date(from: s) { return d }
        }
        return nil
    }

    /// Everyday things to buy, so "milk" goes to Shopping even with no server.
    static let groceries: Set<String> = [
        "milk", "egg", "bread", "butter", "cheese", "paneer", "curd", "yogurt", "yoghurt", "ghee", "oil", "rice", "atta", "flour",
        "dal", "sugar", "salt", "tea", "coffee", "oats", "honey", "jam", "pasta", "noodle", "maggi", "biscuit", "chip", "chocolate",
        "onion", "potato", "tomato", "garlic", "ginger", "chilli", "coriander", "spinach", "carrot", "cucumber", "lemon", "capsicum",
        "banana", "apple", "mango", "orange", "grape", "fruit", "vegetable", "chicken", "mutton", "fish", "prawn", "tofu", "whey",
        "soap", "shampoo", "conditioner", "toothpaste", "toothbrush", "detergent", "tissue", "handwash", "deodorant", "sunscreen",
        "razor", "battery", "bulb", "sponge", "foil", "groceries",
    ]

    /// A short note that names something from the shop and isn't about doing something else.
    static func looksLikeShopping(_ text: String) -> Bool {
        let words = text.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
        guard (1...6).contains(words.count) else { return false }
        return words.contains { w in
            groceries.contains(w) || (w.hasSuffix("s") && groceries.contains(String(w.dropLast())))
                || (w.hasSuffix("es") && groceries.contains(String(w.dropLast(2))))
                || (w.hasSuffix("ies") && groceries.contains(w.dropLast(3) + "y"))
        }
    }

    /// The guess as a list key, falling back to Inbox when that list was deleted.
    static func guessKey(_ text: String, available keys: [String]) -> String {
        let g = guess(text).rawValue
        return keys.contains(g) ? g : CaptureBucket.inbox.rawValue
    }
}

/// Quick reminder times offered on a long press.
struct RemindChoice {
    let title: String
    let date: Date

    static func options(now: Date, calendar: Calendar = .current) -> [RemindChoice] {
        var list = [RemindChoice(title: "In an hour", date: now.addingTimeInterval(3600))]
        if let evening = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: now), evening > now.addingTimeInterval(3600) {
            list.append(RemindChoice(title: "This evening, 6 pm", date: evening))
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) {
            list.append(RemindChoice(title: "Tomorrow, 9 am", date: morning))
        }
        if let weekend = calendar.nextDate(after: now, matching: DateComponents(hour: 10, weekday: 7), matchingPolicy: .nextTime),
           weekend.timeIntervalSince(now) > 36 * 3600 {
            list.append(RemindChoice(title: "Saturday, 10 am", date: weekend))
        }
        return list
    }

    /// "Today 6:00 PM", "Tomorrow 9:00 AM", "Sat 14 Dec, 10:00 AM".
    static func label(_ d: Date, calendar: Calendar = .current) -> String {
        let time = d.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(d) { return "Today \(time)" }
        if calendar.isDateInTomorrow(d) { return "Tomorrow \(time)" }
        return d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + ", " + time
    }

    /// For Siri's reply: "at 6:00 PM", "tomorrow at 11:00 AM", "on Sat 14 Dec at 10:00 AM".
    static func spoken(_ d: Date, calendar: Calendar = .current) -> String {
        let time = d.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(d) { return "at \(time)" }
        if calendar.isDateInTomorrow(d) { return "tomorrow at \(time)" }
        return "on " + d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + " at " + time
    }
}
