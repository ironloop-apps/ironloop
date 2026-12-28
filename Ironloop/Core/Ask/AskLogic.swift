import Foundation

/// One thing you logged, as Ask sends it. The id leads back to the module it came from.
struct AskEntry: Equatable, Identifiable {
    var id: String
    /// A module's raw value, or "lists".
    var area: String
    var date: Date?
    var text: String
}

extension AskLogic {
    /// An entry's id: the area and the start (12 characters) of its record's own id. It stays with the record, so a reopened
    /// answer still finds what it cited after more has been logged. Short, as every id is sent to Claude.
    static func id(_ area: String, _ record: UUID) -> String { area + "-" + String(record.uuidString.lowercased().filter { $0 != "-" }.prefix(12)) }
}

/// Dates as Claude reads them: local time, no zone.
enum AskStamp {
    static func time(_ d: Date) -> String { format("yyyy-MM-dd'T'HH:mm", d) }
    static func day(_ d: Date) -> String { format("yyyy-MM-dd", d) }

    static func parse(day s: String) -> Date? {
        let f = formatter("yyyy-MM-dd")
        return f.date(from: s)
    }

    static func parse(time s: String) -> Date? { formatter("yyyy-MM-dd'T'HH:mm").date(from: s) }

    private static func format(_ pattern: String, _ d: Date) -> String { formatter(pattern).string(from: d) }

    private static func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .current
        f.dateFormat = pattern
        return f
    }
}

enum AskLogic {
    /// Never sent, whatever else changes.
    static let blocked: Set<String> = ["vault"]
    /// The server takes 160 kB; leave room for the question and the wrapping.
    static let maxBytes = 110_000

    /// Entries that fit, newest first within each area, sharing the room fairly: an area with a
    /// long history can't push out the others. Undated entries (what's set up now) always go first.
    static func fit(_ entries: [AskEntry], maxBytes: Int = maxBytes, now: Date = .now) -> [AskEntry] {
        var queues = Dictionary(grouping: entries.filter { !blocked.contains($0.area.lowercased()) }, by: \.area)
            .mapValues { $0.sorted { distance($0.date, now) < distance($1.date, now) } }
        let areas = queues.keys.sorted()
        var out: [AskEntry] = []
        var used = 0
        while !queues.isEmpty {
            for a in areas {
                guard var q = queues[a] else { continue }
                let e = q.removeFirst()
                queues[a] = q.isEmpty ? nil : q
                let size = e.text.utf8.count + 90
                // An area stops at its first entry that doesn't fit, so its coverage has no holes.
                guard used + size <= maxBytes else { queues[a] = nil; continue }
                used += size
                out.append(e)
            }
        }
        return out
    }

    /// An entry's text for the screen: Claude reads "2026-12-25", people read "25 Dec 2026".
    static func shown(_ text: String, locale: Locale = .current) -> String {
        var out = text
        while let r = out.range(of: #"\b\d{4}-\d{2}-\d{2}(T\d{2}:\d{2})?\b"#, options: .regularExpression) {
            let raw = String(out[r])
            guard let day = AskStamp.parse(day: String(raw.prefix(10))) else { break }
            let time = raw.count > 10 ? ", \(raw.suffix(5))" : ""
            out.replaceSubrange(r, with: day.formatted(Date.FormatStyle(locale: locale).day().month(.abbreviated).year()) + time)
        }
        // Grouped only for reading: a search for 18450 has to find it.
        while let r = out.range(of: #"₹\d{4,12}\b"#, options: .regularExpression), let amount = Double(out[r].dropFirst()) {
            out.replaceSubrange(r, with: WeekLogic.rupees(amount))
        }
        return out
    }

    /// Entries containing every word you typed, on the phone and without the server. Words match
    /// from their start ("vit" finds Vitamin D). What's set up now comes first, then newest.
    static func search(_ query: String, in entries: [AskEntry], limit: Int = 40) -> [AskEntry] {
        let words = tokens(query).filter { !fillers.contains($0) }
        guard words.contains(where: { $0.count >= 2 }) else { return [] }
        return entries.filter { e in
            guard !blocked.contains(e.area.lowercased()) else { return false }
            let have = tokens(e.text)
            return words.allSatisfy { w in have.contains { $0.hasPrefix(w) } }
        }
        .sorted { a, b in
            switch (a.date, b.date) {
            case let (x?, y?): x > y
            case (nil, _?): true
            default: false
            }
        }
        .prefix(limit).map { $0 }
    }

    private static let fillers: Set<String> = ["the", "a", "an", "my", "did", "do", "i", "is", "was", "when", "what", "how", "last", "of", "to", "in", "on", "for"]

    private static func tokens(_ s: String) -> [String] {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            // "What's" is "what", not "what" and "s".
            .replacingOccurrences(of: #"['’](s|t|re|ve|ll|m|d)\b"#, with: "", options: .regularExpression)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func distance(_ d: Date?, _ now: Date) -> TimeInterval { d.map { abs($0.timeIntervalSince(now)) } ?? -1 }

    /// How far back each area goes, so "nothing logged" and "not sent" aren't confused.
    static func coverage(all: [AskEntry], sent: [AskEntry], areas: [String], stamp: (Date) -> String) -> [String: String] {
        let ids = Set(sent.map(\.id))
        var out: [String: String] = [:]
        for a in areas where !blocked.contains(a.lowercased()) {
            let mine = all.filter { $0.area == a }
            if mine.isEmpty { out[a] = "nothing logged"; continue }
            let kept = mine.filter { ids.contains($0.id) }
            if kept.count == mine.count { out[a] = "everything logged"; continue }
            out[a] = kept.compactMap(\.date).min().map { "only since \(stamp($0)); older entries exist but were not sent" } ?? "partly sent"
        }
        return out
    }
}
