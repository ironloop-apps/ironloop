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

/// The unit gym weights are shown and typed in. Weights are always stored in kg, so switching
/// changes only what you see; nothing is converted in your log.
enum WeightUnit: String, CaseIterable, Identifiable {
    case kg, lb

    static let key = "gym.weightUnit"
    static let kgPerLb = 0.45359237

    var id: String { rawValue }
    var label: String { rawValue }

    /// lb unless you picked kg: most gym machines and dumbbells here are marked in lb.
    static var current: WeightUnit {
        get { WeightUnit(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .lb }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    /// A stored kg weight in this unit, for showing and stepping.
    func value(_ kg: Double) -> Double { self == .kg ? kg : kg / Self.kgPerLb }
    /// A weight typed in this unit, back in kg for storing.
    func kg(_ value: Double) -> Double { self == .kg ? value : value * Self.kgPerLb }

    /// For display: lb to the nearest half pound, so 14 kg logged before shows as 31 lb, not 30.86.
    func shown(_ kg: Double) -> Double {
        let v = value(kg)
        return self == .kg ? v : (v * 2).rounded() / 2
    }

    /// "20 kg", "45 lb".
    func format(_ kg: Double) -> String { "\(WeightFormat.short(shown(kg))) \(label)" }

    /// The weight step when nothing is set for an exercise: stacks and dumbbells go up 10 lb.
    var defaultStep: Double { self == .kg ? 2.5 : 10 }

    /// The next value up or down a step, landing on a whole step: 31 lb up a 10 lb step is 40.
    static func stepped(_ value: Double, by step: Double, up: Bool) -> Double {
        guard step > 0 else { return value }
        let n = value / step
        let next = up ? (n + 1e-6).rounded(.down) + 1 : (n - 1e-6).rounded(.up) - 1
        return max(0, next * step)
    }
}
