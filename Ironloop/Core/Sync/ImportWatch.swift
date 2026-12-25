import Foundation

/// Whether this device has what your other devices changed. What the app changes by itself waits for
/// that: the last device to save a record wins all of it, so a day-old copy would take back what you
/// did elsewhere. Kept free of CloudKit so it can be unit tested.
struct ImportWatch {
    /// An import this fresh counts, also one that came in while the app was away.
    static let fresh: TimeInterval = 30
    /// iCloud doesn't promise to report an import that brought nothing. In front and online for this
    /// long without one even starting: there was nothing.
    static let quiet: TimeInterval = 60

    /// False when iCloud is off or couldn't open the store. Nothing comes in then.
    var mirrors = false
    /// Since when the app is in front; nil while it is away.
    private(set) var inFront: Date?
    private(set) var online: Date?
    private(set) var imported: Date?
    /// An import has started, or failed, and none has succeeded since.
    private var waiting = false

    mutating func cameToFront(_ now: Date) {
        guard inFront == nil else { return }
        inFront = now
        // What happened to an earlier import says nothing about now.
        waiting = false
    }

    mutating func left() { inFront = nil }

    mutating func network(up: Bool, _ now: Date) {
        if !up { online = nil } else if online == nil { online = now }
    }

    mutating func importStarted() { waiting = true }

    mutating func importEnded(_ ok: Bool, _ now: Date) {
        waiting = !ok
        if ok { imported = now }
    }

    /// Never on age alone: a device that couldn't import for days is the one with old data.
    func caughtUp(_ now: Date) -> Bool {
        guard mirrors else { return true }
        // Another one is on its way, or didn't make it.
        if waiting { return false }
        if let imported, now.timeIntervalSince(imported) < Self.fresh { return true }
        guard let inFront else { return false }
        if let imported, imported >= inFront { return true }
        guard let online else { return false }
        return now.timeIntervalSince(max(inFront, online)) >= Self.quiet
    }
}
