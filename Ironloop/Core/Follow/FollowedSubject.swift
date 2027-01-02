import Foundation

/// A subject the server looks after: what changed, where it stands and how it got there.
struct FollowedSubject: Codable, Identifiable, Equatable {
    struct Source: Codable, Equatable {
        var title: String
        var url: String
        var published: String?
    }

    /// One fact, and the words of the page it stands on.
    struct Line: Codable, Equatable {
        var text: String
        var when: String?
        var quote: String
        var source: Source
        /// The same fact in a list that changed.
        var key: String { text + "\n" + quote }
    }

    struct Update: Codable, Equatable {
        /// As the server wrote it: it is sent back to say how far was read, to the last digit.
        var at: String
        var lines: [Line]
    }

    var id: String
    var name: String
    var added: String
    var checked: String?
    var read: String?
    var checking: Bool
    var error: String?
    var gist: String?
    var updates: [Update]?
    var story: [Line]?
    var disputed: [Line]?
    var watch: [Line]?

    /// The first look takes some minutes.
    var starting: Bool { checked == nil && (error ?? "").isEmpty }

    /// What came since it was last read, newest first.
    var fresh: [Update] {
        let all = updates ?? []
        guard let read = FollowTime.date(read) else { return all }
        return all.filter { (FollowTime.date($0.at) ?? .distantPast) > read }
    }

    var older: [Update] { Array((updates ?? []).dropFirst(fresh.count)) }

    /// Lines that don't stand above already, among what is new.
    func rest(_ lines: [Line]?) -> [Line] {
        let told = Set(fresh.flatMap { $0.lines.map(\.quote) })
        return (lines ?? []).filter { !told.contains($0.quote) }
    }
}

enum FollowTime {
    /// The server writes as many digits after the second as it has; a phone reads three.
    static func date(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let short = raw.replacing(#/\.\d+/#, with: "")
        guard let whole = try? Date(short, strategy: .iso8601) else { return nil }
        guard let part = raw.firstMatch(of: #/\.\d+/#), let more = Double("0" + part.0) else { return whole }
        return whole.addingTimeInterval(more)
    }

    static func day(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: y) { return "Yesterday" }
        return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? .dateTime.day().month(.wide) : .dateTime.day().month(.wide).year())
    }

    /// The same inside a sentence: "today", but a month keeps its capital.
    static func dayWithin(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let d = day(date, now: now, calendar: calendar)
        return d == "Today" || d == "Yesterday" ? d.lowercased() : d
    }

    static func host(_ url: String) -> String {
        let h = URL(string: url)?.host() ?? ""
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }
}

enum FollowLogic {
    /// What changed comes first, then what was looked at last stays as it was added.
    static func sorted(_ all: [FollowedSubject]) -> [FollowedSubject] {
        let (new, quiet) = (all.filter { !$0.fresh.isEmpty }, all.filter { $0.fresh.isEmpty })
        return new.sorted { (FollowTime.date($0.fresh.first?.at) ?? .distantPast) > (FollowTime.date($1.fresh.first?.at) ?? .distantPast) } + quiet
    }

    /// Home's one line.
    static func status(_ all: [FollowedSubject]) -> String {
        let new = all.filter { !$0.fresh.isEmpty }
        if new.count == 1 { return "New: \(new[0].name)" }
        if new.count > 1 { return "\(new.count) subjects have news" }
        return all.isEmpty ? "Name a subject to follow" : "Nothing new"
    }

    /// The line under a subject's name in the list.
    static func line(_ s: FollowedSubject, now: Date = .now) -> String {
        if let first = s.fresh.first?.lines.first { return first.text }
        if s.starting { return "Being looked into. It takes a few minutes." }
        if let e = s.error, !e.isEmpty, s.checked == nil { return e }
        guard let last = s.updates?.first.flatMap({ FollowTime.date($0.at) }) else { return "Nothing new so far" }
        // "Nothing new since today" says nothing to the one who just read it.
        if Calendar.current.isDate(last, inSameDayAs: now) { return "You're up to date" }
        return "Nothing new since " + FollowTime.dayWithin(last, now: now)
    }

    /// Read here while the server didn't know yet.
    static func merge(_ server: [FollowedSubject], read: [String: String]) -> [FollowedSubject] {
        server.map { s in
            guard let mine = read[s.id], (FollowTime.date(mine) ?? .distantPast) > (FollowTime.date(s.read) ?? .distantPast) else { return s }
            var s = s
            s.read = mine
            return s
        }
    }
}
