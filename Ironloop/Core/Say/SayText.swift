import Foundation

/// Days and times in a card's words. A question can stay open for days, so they are kept as the moment
/// they mean and put into words when they are drawn: "9:00 AM" on the day itself, "yesterday, 9:00 AM"
/// the day after.
enum SayText {
    enum Form: Character, CaseIterable {
        /// "9:00 AM", or with its day once that isn't today.
        case moment = "m"
        /// The same with a capital, to begin with.
        case Moment = "M"
        /// "today", "yesterday", "Mon 14 Dec".
        case day = "d"
        case Day = "D"
        /// "9:00 AM dose", "9:00 AM dose from yesterday".
        case dose = "x"
        /// Always with its day: "today, 6:00 PM".
        case full = "f"
        /// Nothing today; afterwards the moment. For what was logged as it happened.
        case later = "l"
        /// Nothing today, otherwise ", tomorrow".
        case comma = "c"
    }

    static func mark(_ d: Date, _ form: Form) -> String { "⟨\(form.rawValue)\(Int(safe: d.timeIntervalSince1970.rounded()))⟩" }

    /// With the times of doses changed by `to`, on a card about a bill also its days, and every other moment as it is.
    static func moved(_ text: String, bill: Bool = false, _ to: (Date) -> Date) -> String {
        var out = "", rest = Substring(text)
        while let open = rest.firstIndex(of: "⟨"), let close = rest[open...].firstIndex(of: "⟩") {
            let inside = rest[rest.index(after: open)..<close], after = rest.index(after: close)
            if let form = inside.first.flatMap(Form.init(rawValue:)), let t = Double(inside.dropFirst()), form == .dose || bill && [.day, .Day].contains(form) {
                out += rest[..<open] + mark(to(Date(timeIntervalSince1970: t)), form)
            } else { out += rest[..<after] }
            rest = rest[after...]
        }
        return out + rest
    }

    static func shown(_ text: String, now: Date = .now, calendar cal: Calendar = .current) -> String {
        guard text.contains("⟨") else { return text }
        var out = "", rest = Substring(text)
        while let open = rest.firstIndex(of: "⟨"), let close = rest[open...].firstIndex(of: "⟩") {
            let inside = rest[rest.index(after: open)..<close]
            guard let form = inside.first.flatMap(Form.init(rawValue:)), let t = Double(inside.dropFirst()) else {
                out += rest[...close]
                rest = rest[rest.index(after: close)...]
                continue
            }
            out += rest[..<open] + words(Date(timeIntervalSince1970: t), form, now: now, calendar: cal)
            rest = rest[rest.index(after: close)...]
        }
        // A time that has nothing to say today leaves no separator behind.
        return (out + rest).components(separatedBy: " · ").filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private static func words(_ d: Date, _ form: Form, now: Date, calendar: Calendar) -> String {
        let clock = d.formatted(date: .omitted, time: .shortened), day = day(d, now: now, calendar: calendar)
        let moment = day == nil ? clock : "\(day ?? ""), \(clock)"
        func upper(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
        switch form {
        case .moment: return moment
        case .Moment: return upper(moment)
        case .day: return day ?? "today"
        case .Day: return upper(day ?? "today")
        case .dose: return "\(clock) dose" + (day.map { " from \($0)" } ?? "")
        case .full: return "\(day ?? "today"), \(clock)"
        case .later: return day == nil ? "" : moment
        case .comma: return day.map { ", \($0)" } ?? ""
        }
    }

    /// Nil for today.
    static func day(_ d: Date, now: Date, calendar: Calendar = .current) -> String? {
        switch calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: d)).day ?? 0 {
        case 0: nil
        case -1: "yesterday"
        case 1: "tomorrow"
        default: d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        }
    }

    /// Above a card that isn't about just now. Nil when it is.
    static func said(_ s: Saying, now: Date = .now, calendar: Calendar = .current) -> String? {
        guard s.late || s.phase == .waiting || day(s.at, now: now, calendar: calendar) != nil else { return nil }
        return "Said " + shown(mark(s.at, .full), now: now, calendar: calendar)
    }
}
