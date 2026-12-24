import Foundation

/// What a doctor asks for first, gathered from what's already logged.
struct DoctorSummary: Equatable {
    struct Row: Equatable, Hashable {
        var name: String
        var detail: String
        /// Outside the printed or usual range.
        var flagged = false
    }

    struct Section: Equatable, Identifiable {
        var title: String
        var rows: [Row]
        var id: String { title }
    }

    var name = ""
    var made = Date.now
    var sections: [Section] = []
}

enum DoctorSummaryLogic {
    struct Reading {
        var kind: BodyKind
        var date: Date
        var value: Double
        var value2: Double?
    }

    struct Lab {
        var key: String
        var name: String
        var date: Date
        var value: Double?
        var text: String
        var unit: String
        var low: Double?
        var high: Double?
        var flag: LabFlag
    }

    /// "Taken 26 of 30 doses in the last 30 days", or nil when nothing was due yet
    /// or no dose was ever ticked: that means it isn't tracked here, not that it was missed.
    static func taken(_ doses: [(scheduled: Date, taken: Bool)], days: Int, now: Date = .now) -> String? {
        let past = doses.filter { $0.scheduled.addingTimeInterval(MedLogic.grace) <= now }
        guard past.contains(where: \.taken) else { return nil }
        return "marked taken \(past.filter(\.taken).count) of \(past.count) doses in \(days) days"
    }

    /// Latest reading of each kind, with the spread over the period when there's more than one.
    static func body(_ readings: [Reading], days: Int, now: Date = .now) -> [DoctorSummary.Row] {
        let since = now.addingTimeInterval(-Double(days) * 86400)
        return BodyKind.allCases.compactMap { kind in
            let mine = readings.filter { $0.kind == kind && $0.date >= since }.sorted { $0.date < $1.date }
            guard let last = mine.last else { return nil }
            var t = "\(BodyLogic.display(kind, value: last.value, value2: last.value2)) \(kind.unit) on \(day(last.date))"
            if mine.count > 1 {
                func span(_ v: [Double]) -> String {
                    let lo = BodyLogic.display(kind, value: v.min() ?? 0, value2: nil), hi = BodyLogic.display(kind, value: v.max() ?? 0, value2: nil)
                    return lo == hi ? lo : "\(lo)–\(hi)"
                }
                let lower = mine.compactMap(\.value2)
                let range = kind == .bloodPressure && !lower.isEmpty ? "\(span(mine.map(\.value))) / \(span(lower))" : span(mine.map(\.value))
                t += "; range \(range) over \(mine.count) readings"
            }
            return .init(name: kind.title, detail: t, flagged: [.high, .low].contains(BodyLogic.status(kind, value: last.value, value2: last.value2)))
        }
    }

    /// Latest result of every test, out-of-range ones first, with the one before for comparison.
    static func labs(_ labs: [Lab], limit: Int = 300) -> [DoctorSummary.Row] {
        let groups = Dictionary(grouping: labs) { $0.key.lowercased() }
        let rows = groups.values.compactMap { g -> (Lab, DoctorSummary.Row)? in
            let s = g.sorted { $0.date < $1.date }
            guard let last = s.last else { return nil }
            var t = shown(last)
            let range = LabLogic.range(low: last.low, high: last.high)
            if !range.isEmpty { t += " (range \(range))" }
            t += " on \(day(last.date))"
            if s.count > 1 { t += "; before: \(shown(s[s.count - 2])) on \(day(s[s.count - 2].date))" }
            return (last, .init(name: last.name, detail: t, flagged: last.flag == .high || last.flag == .low))
        }
        return rows.sorted { a, b in
            a.1.flagged != b.1.flagged ? a.1.flagged : a.0.name.localizedCaseInsensitiveCompare(b.0.name) == .orderedAscending
        }.prefix(limit).map(\.1)
    }

    private static func shown(_ l: Lab) -> String {
        guard let v = l.value else { return l.text }
        return (l.unit.isEmpty ? LabLogic.format(v) : "\(LabLogic.format(v)) \(l.unit)") + (l.text.isEmpty ? "" : ", \(l.text)")
    }

    static func day(_ d: Date) -> String { d.formatted(.dateTime.day().month(.abbreviated).year()) }
}
