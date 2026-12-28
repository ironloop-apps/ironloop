import Foundation

/// What the server's reading of a note may change about it.
enum CaptureSorting {
    static let reminders = "reminder"

    /// A note put straight into a list stays there. It is read once more only in Reminders, when the
    /// phone found no time in it: "parso shaam ko" is a time only the server knows.
    static func readsAgain(in list: String?, remindAt: Date?) -> Bool { list == nil || (list == reminders && remindAt == nil) }

    /// The list it goes to. What is in Reminders stays: you put it there, or its words did.
    static func list(now: String, read: String, available: Set<String>) -> String {
        now == reminders || !available.contains(read) ? now : read
    }

    /// What stands before the words of a note the server held back as a secret: it belongs in the Vault. Whoever
    /// takes it away by editing takes the mark away.
    static let vaultPrefix = "For the Vault: "

    static func isForVault(_ text: String) -> Bool { text.hasPrefix(vaultPrefix) }

    /// What shows outside the app (widgets, lock screen): not the words of a secret.
    static func outside(_ text: String) -> String { isForVault(text) ? "For the Vault" : text }

    /// The server's short title, only when it may stand in for the note: the note is one short line, the title leaves
    /// out no good part of it (the server's own rule: longer than max(60, 1.5 x title) keeps the original) nor a
    /// number of four digits or more in it. Otherwise nil: the note stays.
    /// `reminded`: a reminder says the time, so the title may leave "10:30" out.
    /// A note the server marked for the Vault comes back as it is, whatever its length: with its prefix, also when an
    /// older server only says "Sensitive note".
    static func title(_ title: String, for original: String, reminded: Bool = false) -> String? {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let o = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if isForVault(o) { return nil }
        if isForVault(t) || t.lowercased().hasPrefix("sensitive note") { return vaultPrefix + o }
        guard !o.contains(where: \.isNewline) else { return nil }
        let (n, m) = (o.unicodeScalars.count, t.unicodeScalars.count)
        guard Double(n) <= max(60, 1.5 * Double(m)) else { return nil }
        // "Call Dr Rao 98450 12345 about the scan" stays whole: a title that drops the number is no title.
        let kept = Set(numbers(in: t))
        for number in numbers(in: o, times: !reminded) where number.count >= 4 && !kept.contains(number) { return nil }
        return t
    }

    /// The numbers in a text as digits only: "1,500", "₹1,50,000" and "10:30" are one number each, and 1,500 is
    /// 1500 however it is written. `times`: whether "10:30" is told too.
    static func numbers(in text: String, times: Bool = true) -> [String] {
        var out: [String] = [], run = "", isTime = false
        let chars = Array(text)
        for (i, c) in chars.enumerated() {
            if c.isNumber {
                run.append(c)
            } else if [",", ".", ":"].contains(c), !run.isEmpty, i + 1 < chars.count, chars[i + 1].isNumber {
                if c == ":" { isTime = true }
            } else if !run.isEmpty {
                if times || !isTime { out.append(run) }
                (run, isTime) = ("", false)
            }
        }
        if !run.isEmpty, times || !isTime { out.append(run) }
        return out
    }

    /// Shown under a reminder that will never ring.
    static func lacksTime(list: String, remindAt: Date?) -> Bool { list == reminders && remindAt == nil }
}

/// Splits a list into open and checked-off items so done items can stay folded at the bottom.
enum CaptureListPartition {
    static let keptDays = 30

    /// Only what was checked off lately, the last first. Older ones, and those from before the date was
    /// kept, stay out of sight as they always were.
    static func split<T>(_ items: [T], isDone: (T) -> Bool, doneAt: (T) -> Date?, now: Date) -> (open: [T], done: [T]) {
        let since = now.addingTimeInterval(-Double(keptDays) * 86400)
        var open: [T] = []
        var done: [(item: T, at: Date)] = []
        for item in items {
            guard isDone(item) else { open.append(item); continue }
            if let at = doneAt(item), at > since { done.append((item, at)) }
        }
        return (open, done.sorted { $0.at > $1.at }.map(\.item))
    }

    static func emptyMessage(isInbox: Bool, sayOn: Bool, hasDone: Bool) -> String {
        if hasDone { return "All done." }
        if isInbox {
            return sayOn
                ? "Inbox zero. Say several things at once, like \u{201C}Had poha and coffee, took my vitamin D, buy eggs\u{201D}, and each goes where it belongs."
                : "Inbox zero."
        }
        return "Nothing here."
    }
}
