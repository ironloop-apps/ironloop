import Foundation

/// Numbers from outside: the server, a label, a receipt. `Int(1e30)` ends the app, and once such a
/// number is saved it would do so on every start.
enum SafeNumber {
    /// A whole number in its sensible range, or nothing.
    static func whole(_ v: Double?, in range: ClosedRange<Int>) -> Int? {
        guard let v, v.isFinite, abs(v) < 1e15 else { return nil }
        let n = Int(v.rounded())
        return range.contains(n) ? n : nil
    }

    static func sane(_ v: Double?, in range: ClosedRange<Double>) -> Double? {
        guard let v, v.isFinite, range.contains(v) else { return nil }
        return v
    }
}

extension Int {
    /// For showing: as `Int(v)`, but a number too big for it stops at the edge instead of trapping.
    init(safe v: Double) { self = v.isFinite ? Int(Swift.min(Swift.max(v, -1e15), 1e15)) : 0 }
}
