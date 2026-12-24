import Foundation

/// Numbers typed into a form, read as you type.
enum NumberText {
    /// "72.5", "72,5" and "1,00,000" all read as you'd expect; nil for nothing or not a number.
    static func parse(_ text: String) -> Double? {
        var t = text.filter { !$0.isWhitespace }
        guard !t.isEmpty else { return nil }
        let groups = t.split(separator: ",", omittingEmptySubsequences: false)
        if groups.count > 1 {
            // Commas are thousands (or lakhs) when three digits follow the last one, or when
            // there is a point too; a single one otherwise is a decimal comma.
            let last = groups.last?.split(separator: ".", omittingEmptySubsequences: false).first?.count
            let whole = groups[0].drop { $0 == "-" || $0 == "+" }
            let thousands = t.contains(".") || groups.count > 2 || (last == 3 && !whole.allSatisfy { $0 == "0" })
            t = t.replacingOccurrences(of: ",", with: thousands ? "" : ".")
        }
        guard let v = Double(t), v.isFinite else { return nil }
        return v
    }

    /// Up to `decimals` places, without trailing zeros or separators, so it can be edited as it stands.
    static func field(_ value: Double?, decimals: Int = 2) -> String {
        guard let value, value.isFinite, abs(value) < 1e12 else { return "" }
        var s = String(format: "%.\(max(0, decimals))f", value)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s == "-0" ? "0" : s
    }
}
