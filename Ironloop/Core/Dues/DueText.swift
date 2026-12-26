import Foundation

/// How far away a due date is, in the unit you'd say out loud: days up to two months,
/// then months, then years ("in 1096 days" reads as "in 3 years").
enum DueText {
    static func span(days d: Int) -> String {
        let n = abs(d)
        if n <= 60 { return "\(n) day\(n == 1 ? "" : "s")" }
        let months = Int((Double(n) / 30.44).rounded())
        if n < 335 { return "\(months) month\(months == 1 ? "" : "s")" }
        let years = Double(n) / 365.25
        let whole = Int(years.rounded())
        if abs(years - Double(whole)) < 0.15 { return "\(whole) year\(whole == 1 ? "" : "s")" }
        // 1.5 years and the like: years and months, months rounded.
        let y = Int(years), m = Int(((years - Double(y)) * 12).rounded())
        if m == 0 { return "\(y) year\(y == 1 ? "" : "s")" }
        if m == 12 { return "\(y + 1) years" }
        return "\(y) year\(y == 1 ? "" : "s") \(m) month\(m == 1 ? "" : "s")"
    }

    /// "tomorrow", "in 5 days", "in 7 months", "in 3 years".
    static func ahead(days d: Int) -> String {
        d == 1 ? "tomorrow" : "in \(span(days: d))"
    }

    /// "2 days overdue", "3 months overdue".
    static func overdue(days d: Int) -> String {
        "\(span(days: d)) overdue"
    }

    /// "3 Dec", with the year when it isn't this one.
    static func day(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? style : style.year())
    }

    /// An amount for the edit field: "1250", "1250.5", "1250.75"; never rounds the paise away.
    static func field(_ amount: Double) -> String {
        let cents = (amount * 100).rounded() / 100
        if cents == cents.rounded() { return String(Int(safe: cents)) }
        var text = String(format: "%.2f", cents)
        if text.hasSuffix("0") { text.removeLast() }
        return text
    }

    /// Reads an amount typed or pasted in rupees, accepting "₹1,250", "1,250.50" and spaces.
    static func amount(_ text: String) -> Double? {
        var t = text.filter { !$0.isWhitespace }
        if t.hasPrefix("₹") { t.removeFirst() }
        guard let value = NumberText.parse(t), value > 0 else { return nil }
        return value
    }
}
