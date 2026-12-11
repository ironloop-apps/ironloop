import Foundation
import SwiftData

/// One lab report: when the sample was taken, which lab, and the scanned pages.
@Model
final class LabReport {
    var id: UUID = UUID()
    var date: Date = Date()
    var lab: String = ""
    var createdAt: Date = Date()
    /// JPEG pages, binary-plist encoded so they live in the database (and so in the backup).
    var pagesData: Data = Data()

    init(date: Date, lab: String) {
        self.date = date
        self.lab = lab
    }

    var pages: [Data] {
        get { (try? PropertyListDecoder().decode([Data].self, from: pagesData)) ?? [] }
        set { pagesData = (try? PropertyListEncoder().encode(newValue)) ?? Data() }
    }
}

/// One test result from a report. `key` matches the same test across labs.
@Model
final class LabResult {
    var id: UUID = UUID()
    var reportID: UUID = UUID()
    var date: Date = Date()
    var key: String = ""
    var name: String = ""
    var value: Double?
    var text: String = ""
    var unit: String = ""
    var low: Double?
    var high: Double?
    var flagRaw: String = ""
    var section: String = ""

    init(reportID: UUID, date: Date, key: String, name: String) {
        self.reportID = reportID
        self.date = date
        self.key = key
        self.name = name
    }

    var flag: LabFlag { LabLogic.flag(value: value, low: low, high: high, printed: flagRaw) }
}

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
        if v == v.rounded() { return String(Int(v)) }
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

/// A reading from a scale, BP monitor, glucose meter and the like.
@Model
final class BodyReading {
    var id: UUID = UUID()
    var date: Date = Date()
    var kindRaw: String = BodyKind.weight.rawValue
    var value: Double = 0
    /// Diastolic, for blood pressure.
    var value2: Double?
    var note: String = ""

    init(kind: BodyKind, value: Double, value2: Double? = nil, date: Date = .now) {
        self.kindRaw = kind.rawValue
        self.value = value
        self.value2 = value2
        self.date = date
    }

    var kind: BodyKind { BodyKind(rawValue: kindRaw) ?? .weight }
}

enum BodyKind: String, CaseIterable, Identifiable {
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
        if kind == .bloodPressure, let d = value2 { return "\(Int(value))/\(Int(d))" }
        return LabLogic.format(kind == .weight || kind == .temperature ? (value * 10).rounded() / 10 : value.rounded())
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
