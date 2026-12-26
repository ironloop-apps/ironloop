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
    static func split<T>(_ items: [T], isDone: (T) -> Bool) -> (open: [T], done: [T]) {
        var open: [T] = []
        var done: [T] = []
        for item in items {
            if isDone(item) { done.append(item) } else { open.append(item) }
        }
        return (open, done)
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
