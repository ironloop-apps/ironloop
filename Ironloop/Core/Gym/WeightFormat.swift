import Foundation

/// Weights and counts without trailing zeros: 20, 21.25, 7.5.
enum WeightFormat {
    static func short(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        if r == r.rounded() { return String(Int(r)) }
        var s = String(format: "%.2f", r)
        while s.hasSuffix("0") { s.removeLast() }
        return s
    }
}
