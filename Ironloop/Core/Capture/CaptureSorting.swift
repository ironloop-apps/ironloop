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
