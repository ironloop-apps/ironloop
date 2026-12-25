import Foundation

enum LabFlag: String { case low, high, normal, none }

/// Pure helpers, testable without a database.
enum LabLogic {
    /// Trusts the printed range over the printed flag; falls back to the flag when there's no range.
    static func flag(value: Double?, low: Double?, high: Double?, printed: String) -> LabFlag {
        if let value, low != nil || high != nil {
            if let low, value < low { return .low }
            if let high, value > high { return .high }
            return .normal
        }
        return LabFlag(rawValue: printed) ?? .none
    }

    /// Tests are matched across reports by a normalised key, so "HbA1c" and "hba1c " are one series.
    static func normalisedKey(_ key: String, name: String) -> String {
        let k = key.trimmingCharacters(in: .whitespaces)
        return (k.isEmpty ? name.trimmingCharacters(in: .whitespaces) : k)
    }

    static func sameKey(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    struct Point: Equatable {
        let date: Date
        let value: Double
    }

    /// Change from the previous reading, as a short phrase ("up 0.4 since Mar 2026").
    static func change(_ points: [Point], unit: String) -> String? {
        let sorted = points.sorted { $0.date < $1.date }
        guard sorted.count >= 2 else { return nil }
        let last = sorted[sorted.count - 1], prev = sorted[sorted.count - 2]
        let diff = last.value - prev.value
        let when = prev.date.formatted(.dateTime.month(.abbreviated).year())
        if abs(diff) < 0.0001 { return "Same as \(when)" }
        return "\(diff > 0 ? "Up" : "Down") \(format(abs(diff)))\(unit.isEmpty ? "" : " " + unit) since \(when)"
    }

    static func format(_ v: Double) -> String {
        if v == v.rounded() { return String(Int(safe: v)) }
        return v.formatted(.number.precision(.fractionLength(0...2)))
    }

    static func range(low: Double?, high: Double?) -> String {
        switch (low, high) {
        case let (l?, h?): "\(format(l))–\(format(h))"
        case let (nil, h?): "under \(format(h))"
        case let (l?, nil): "over \(format(l))"
        default: ""
        }
    }

    /// Pages in one report, and how many are read at a time: a dense part takes the server up to a minute.
    static let maxPages = 30
    static let pagesPerPart = 4

    static func parts<T>(_ pages: [T]) -> [[T]] {
        stride(from: 0, to: pages.count, by: pagesPerPart).map { Array(pages[$0..<min($0 + pagesPerPart, pages.count)]) }
    }

    /// One report from its parts. Nil when no part had anything in it.
    static func joined(_ scans: [ServerAPI.LabScan]) -> ServerAPI.LabScan? {
        let good = scans.filter { !$0.unreadable }
        var tests: [ServerAPI.LabScan.Test] = []
        for t in good.flatMap(\.tests) where t.value != nil || !t.text.isEmpty {
            // Summary pages repeat results: keep one, with the range if either has it.
            let key = normalisedKey(t.key, name: t.name)
            if let i = tests.firstIndex(where: {
                sameKey(normalisedKey($0.key, name: $0.name), key) && $0.value == t.value && sameKey($0.text, t.text) && sameKey($0.unit, t.unit)
            }) {
                if tests[i].low == nil, tests[i].high == nil, t.low != nil || t.high != nil { tests[i] = t }
            } else {
                tests.append(t)
            }
        }
        var remarks: [String] = []
        for r in good.compactMap({ $0.remarks?.trimmingCharacters(in: .whitespacesAndNewlines) }) where !r.isEmpty && !remarks.contains(r) {
            remarks.append(r)
        }
        guard !tests.isEmpty || !remarks.isEmpty else { return nil }
        return .init(lab: good.map(\.lab).first { !$0.isEmpty } ?? "", date: good.compactMap(\.date).first,
                     tests: tests, remarks: remarks.joined(separator: "\n\n"), unreadable: false)
    }

    /// The shaded "in range" band for a chart. One-sided ranges run to the edge of the data.
    static func band(low: Double?, high: Double?, values: [Double]) -> ClosedRange<Double>? {
        let lo = values.min() ?? 0, hi = values.max() ?? 0
        switch (low, high) {
        case let (l?, h?) where l <= h: return l...h
        case let (nil, h?): return min(0, lo)...h
        case let (l?, nil): return l...max(l, hi) * 1.1
        default: return nil
        }
    }

    /// Parses "YYYY-MM-DD" from the scan.
    static func date(_ s: String?) -> Date? {
        guard let s, s.count == 10 else { return nil }
        return try? Date(s + "T12:00:00Z", strategy: .iso8601)
    }
}

enum BodyKind: String, Codable, CaseIterable, Identifiable {
    case weight, bloodPressure, glucose, pulse, spo2, temperature

    var id: String { rawValue }

    var title: String {
        switch self {
        case .weight: "Weight"
        case .bloodPressure: "Blood pressure"
        case .glucose: "Blood sugar"
        case .pulse: "Pulse"
        case .spo2: "Oxygen"
        case .temperature: "Temperature"
        }
    }

    var unit: String {
        switch self {
        case .weight: "kg"
        case .bloodPressure: "mmHg"
        case .glucose: "mg/dL"
        case .pulse: "bpm"
        case .spo2: "%"
        case .temperature: "°C"
        }
    }

    var symbol: String {
        switch self {
        case .weight: "scalemass.fill"
        case .bloodPressure: "heart.text.square.fill"
        case .glucose: "drop.fill"
        case .pulse: "waveform.path.ecg"
        case .spo2: "lungs.fill"
        case .temperature: "thermometer.medium"
        }
    }

    /// Step for the quick-entry stepper and its starting value when there's no history.
    var step: Double { self == .weight || self == .temperature ? 0.1 : 1 }
    var start: Double {
        switch self {
        case .weight: 70
        case .bloodPressure: 120
        case .glucose: 100
        case .pulse: 72
        case .spo2: 98
        case .temperature: 36.8
        }
    }
}

enum BodyLogic {
    /// Common adult reference bands, used only to colour a reading. Not advice.
    static func status(_ kind: BodyKind, value: Double, value2: Double? = nil) -> LabFlag {
        switch kind {
        case .bloodPressure:
            if value >= 140 || (value2 ?? 0) >= 90 { return .high }
            if value < 90 || (value2 ?? 70) < 60 { return .low }
            return .normal
        case .glucose: return value >= 140 ? .high : value < 70 ? .low : .normal
        case .pulse: return value > 100 ? .high : value < 50 ? .low : .normal
        case .spo2: return value < 94 ? .low : .normal
        case .temperature: return value >= 37.8 ? .high : value < 35.5 ? .low : .normal
        case .weight: return .none
        }
    }

    static func display(_ kind: BodyKind, value: Double, value2: Double?) -> String {
        if kind == .bloodPressure, let d = value2 { return "\(Int(safe: value))/\(Int(safe: d))" }
        return LabLogic.format(kind == .weight || kind == .temperature ? (value * 10).rounded() / 10 : value.rounded())
    }

    /// Quick-nudge amounts for a body reading in its display unit.
    static func nudges(for kind: BodyKind) -> [Double] {
        kind.step < 1 ? [-0.5, -0.1, 0.1, 0.5] : [-5, -1, 1, 5]
    }

    /// Applies a quick nudge without floating-point drift or negative values.
    static func nudged(_ value: Double, by delta: Double, kind: BodyKind) -> Double {
        let next = max(0, value + delta)
        return kind.step < 1 ? (next * 10).rounded() / 10 : next.rounded()
    }

    /// Readings from one scan of a device display, as (kind, value, value2).
    static func readings(weight: Double?, systolic: Int?, diastolic: Int?, pulse: Int?, glucose: Double?, spo2: Int?, temperature: Double?) -> [(BodyKind, Double, Double?)] {
        var out: [(BodyKind, Double, Double?)] = []
        if let w = weight, w > 0 { out.append((.weight, w, nil)) }
        if let s = systolic, let d = diastolic, s > 0, d > 0 { out.append((.bloodPressure, Double(s), Double(d))) }
        if let p = pulse, p > 0 { out.append((.pulse, Double(p), nil)) }
        if let g = glucose, g > 0 { out.append((.glucose, g, nil)) }
        if let o = spo2, o > 0 { out.append((.spo2, Double(o), nil)) }
        if let t = temperature, t > 0 { out.append((.temperature, t, nil)) }
        return out
    }
}

/// A body weight as Apple Health and Body both know it.
struct WeightFact: Equatable {
    var id: String
    var date: Date
    var kg: Double
    /// Came from Health, so it's never sent back.
    var fromHealth = false
}

extension BodyLogic {
    /// Stored in a reading's note when it came from Apple Health.
    static let healthNote = "From Apple Health"

    /// Weights in Health that Body should add: not brought in before (so one you delete here
    /// stays deleted), and not already here, say typed into both or synced from another device.
    static func weightsToAdd(_ found: [WeightFact], existing: [WeightFact], seen: Set<String>) -> [WeightFact] {
        var have = existing
        var out: [WeightFact] = []
        for w in found.sorted(by: { $0.date < $1.date }) where w.kg > 0 && !seen.contains(w.id) {
            if have.contains(where: { abs($0.date.timeIntervalSince(w.date)) < 60 && abs($0.kg - w.kg) < 0.06 }) { continue }
            have.append(w)
            out.append(w)
        }
        return out
    }

    /// Weights from Body to write to Health, and ids to take out because they were deleted here.
    static func weightsToSend(_ readings: [WeightFact], sent: Set<String>) -> (save: [WeightFact], remove: [String]) {
        let own = readings.filter { !$0.fromHealth && $0.kg > 0 }
        let ids = Set(own.map(\.id))
        return (own.filter { !sent.contains($0.id) }, sent.subtracting(ids).sorted())
    }
}
