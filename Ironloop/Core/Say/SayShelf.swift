import Foundation

/// The cards: which are shown, what "cancel that" is about, and what Siri says.
enum SayShelf {
    /// A finished card is there to be checked at a glance, not to pile up.
    static let shown: TimeInterval = 30 * 60
    /// A question nobody answered in that time won't be.
    static let kept: TimeInterval = 3 * 86_400
    static let most = 2

    /// Newest first. One that waits, or asks, stays until it's settled.
    static func visible(_ all: [Saying], now: Date = .now) -> [Saying] {
        var settled = 0
        return all.sorted { $0.at > $1.at }.filter { s in
            guard s.phase == .done, !s.asks else { return true }
            settled += 1
            return settled <= most && now.timeIntervalSince(s.doneAt ?? s.at) < shown
        }
    }

    /// Those worth keeping on file. What hasn't been read yet is never dropped.
    static func kept(_ all: [Saying], now: Date = .now) -> [Saying] {
        all.filter { $0.phase != .done || now.timeIntervalSince($0.doneAt ?? $0.at) < ($0.asks ? kept : 86_400) }
    }

    static func questions(_ all: [Saying]) -> Int { all.reduce(0) { $0 + $1.rows.filter { $0.state == .asking }.count } }

    // MARK: "Cancel that"

    private static let cancels: Set<String> = [
        "cancel", "cancel that", "cancel it", "cancel this", "undo", "undo that", "undo it", "undo this", "undo last", "scratch that", "delete that", "remove that", "never mind", "nevermind", "forget it", "forget that",
        "no cancel that", "cancel karo", "cancel kar do", "cancel kardo", "rehne do", "rehne de", "hata do", "wapas lo", "undo karo",
    ]

    /// Only the whole sentence: "took vitamin D, no wait, cancel that" is for the server to read.
    static func isCancel(_ text: String) -> Bool {
        var words = SayMatch.tokens(text)
        if words.last == "please" { words.removeLast() }
        return cancels.contains(words.joined(separator: " "))
    }

    /// What it takes back: the last thing said, if that was just now and there is something to undo.
    static func cancelled(_ all: [Saying], now: Date = .now) -> Saying? {
        guard let last = all.max(by: { $0.at < $1.at }), now.timeIntervalSince(last.doneAt ?? last.at) < 900 || last.phase != .done else { return nil }
        return last.phase != .done || last.rows.contains { $0.state == .logged || $0.state == .asking } ? last : nil
    }

    // MARK: Siri

    private static func list(_ parts: [String]) -> String {
        parts.count < 2 ? parts.joined() : parts.dropLast().joined(separator: ", ") + " and " + parts[parts.count - 1]
    }

    /// What a row is called outside the app: a held-back note is never read aloud or shown.
    private static func said(_ r: SayRow) -> String { r.area == "lists" ? CaptureSorting.outside(r.title) : r.title }

    /// One sentence: what is logged, what was already so, and what is left to settle.
    static func spoken(_ all: [SayRow], now: Date = .now) -> String {
        let rows = all.map { $0.shown(now: now) }
        let logged = rows.filter { $0.state == .logged }.map { r in
            // A medicine is always said with its dose, a reminder with its time: so a wrong one is heard.
            ["meds", "body", "gym", "countdowns"].contains(r.area) || r.detail.hasPrefix("Reminder ") ? "\(said(r)) (\(r.detail.replacingOccurrences(of: " · ", with: ", ").lowercasedFirst))" : said(r)
        }
        let nothing = rows.filter { $0.state == .nothing }.map { "\(said($0)): \($0.detail.lowercasedFirst)" }
        let asks = rows.filter { $0.state == .asking }
        var parts: [String] = []
        if !logged.isEmpty { parts.append("Logged \(list(logged))") }
        if !nothing.isEmpty { parts.append(nothing.joined(separator: "; ")) }
        if rows.contains(where: { $0.state == .failed }) { parts.append("something couldn't be saved") }
        if asks.count == 1 {
            parts.append("\(logged.isEmpty ? "Not" : "not") logged yet: \(said(asks[0])), open Ironloop to settle it")
        } else if asks.count > 1 {
            parts.append("\(logged.isEmpty ? "Not" : "not") logged yet: \(list(asks.map(said))), open Ironloop to settle them")
        }
        return parts.isEmpty ? "Nothing to log in that." : parts.joined(separator: "; ") + "."
    }

    /// For the notification when the app isn't open. Nil when nothing is asked.
    static func notice(_ all: [SayRow], now: Date = .now) -> (title: String, body: String)? {
        let rows = all.map { $0.shown(now: now) }
        let asks = rows.filter { $0.state == .asking }
        guard let first = asks.first else { return nil }
        if asks.count == 1 { return ("Not logged yet", "\(said(first)): \(first.question)") }
        return ("Not logged yet", "\(list(asks.map(said))) need an answer.")
    }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
