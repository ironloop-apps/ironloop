import Foundation

/// What one record says about a dose, kept free of SwiftData so it can be unit tested.
struct DoseMark: Hashable {
    var takenAt: Date?
    var skipped = false
    /// When it was logged. Nil, or not the time it was taken, when an older version of the app wrote it.
    var loggedAt: Date?

    var isLogged: Bool { takenAt != nil || skipped }
    var saidAt: Date? { takenAt ?? loggedAt }

    /// An older version takes a dose off the stock without noting which one, so that is never done again.
    var notesStock: Bool {
        guard let takenAt, let loggedAt else { return false }
        return abs(takenAt.timeIntervalSince(loggedAt)) < 1
    }

    /// An undo covers everything logged before it, also a copy that arrives from another device
    /// later. What was logged after it stands.
    func stands(undone: Date?) -> Bool {
        guard let undone else { return true }
        // Skipped in an older version, which keeps no time: undoing would have deleted it, so the undo
        // wasn't about this one.
        guard let saidAt else { return skipped }
        return saidAt >= undone
    }
}

/// Every record of one dose, from all your devices. Each tap adds a record of its own instead of
/// changing one that is there, so two devices never write to the same record.
struct DoseRecords: Hashable {
    enum Action { case take, skip, undo }

    var marks: [DoseMark] = []
    /// When it was undone. Kept as a record: a deleted one can't tell a late copy that it is void.
    var undos: [Date] = []

    /// What counts now: taken wins over skipped, nothing from before the last undo.
    var current: DoseMark? {
        let undone = undos.max()
        guard let m = SyncLogic.dose(marks.filter { $0.stands(undone: undone) }, taken: { $0.takenAt != nil }, skipped: \.skipped),
              m.isLogged else { return nil }
        return m
    }

    var isTaken: Bool { current?.takenAt != nil }

    /// The records after a tap at `when`; nil when it changes nothing. A widget's tap can be handled
    /// much later (`now`), and whatever was logged or undone since then stays.
    func after(_ action: Action, when: Date, now: Date) -> DoseRecords? {
        let last = (undos + marks.compactMap(\.saidAt)).max()
        if let last, last > when, last <= now { return nil }
        // The other device's clock may be ahead: this is still the later one.
        let at = max(when, last?.addingTimeInterval(1) ?? when)
        switch action {
        case .take:
            // Nothing from before matters once it is taken.
            return isTaken ? nil : DoseRecords(marks: [DoseMark(takenAt: at, loggedAt: at)])
        case .skip:
            if let current, current.takenAt == nil { return nil }
            return DoseRecords(marks: [DoseMark(skipped: true, loggedAt: at)], undos: isTaken ? [at] : undos)
        case .undo:
            return current == nil ? nil : DoseRecords(undos: [at])
        }
    }

    /// Without what an undo covers, and without undos that no longer matter. The same on every
    /// device, so all of them may do it: the last word is never what goes.
    func tidied() -> DoseRecords {
        let undone = undos.max()
        return DoseRecords(marks: marks.filter { $0.stands(undone: undone) }, undos: isTaken ? [] : undos.filter { $0 == undone })
    }
}

/// A medicine's stock with the doses already taken off it. They are saved together, so whichever
/// device's number survives a sync, it is known what it is missing.
struct DoseStock: Equatable {
    var left: Int?
    /// By scheduled time. Nil when never noted: then the number is right as it is.
    var counted: Set<Int>?

    init(left: Int?, counted: Set<Int>? = nil) {
        self.left = left
        self.counted = counted
    }

    init(left: Int?, saved: String?) {
        self.init(left: left, counted: saved.map { Set($0.split(separator: ",").compactMap { Int($0) }) })
    }

    var saved: String? { counted.map { $0.sorted().map(String.init).joined(separator: ",") } }

    static func slot(_ time: Date) -> Int { Int(time.timeIntervalSince1970.rounded()) }

    /// Takes off every dose taken and not yet counted, and gives back every one undone, each once.
    /// Doses before `since` stay as they are.
    func settled(_ doses: [Date: DoseRecords], units: Int, since: Date) -> DoseStock {
        guard var left else { return DoseStock(left: nil) }
        var done = counted ?? []
        for (time, dose) in doses where time >= since {
            let slot = Self.slot(time)
            if dose.isTaken {
                guard done.insert(slot).inserted, counted != nil else { continue }
                // Also taken in an older version somewhere: that one took it off.
                let undone = dose.undos.max()
                if dose.marks.allSatisfy({ $0.takenAt == nil || $0.notesStock || !$0.stands(undone: undone) }) {
                    left = max(0, left - units)
                }
            } else if !dose.undos.isEmpty, done.remove(slot) != nil {
                left += units
            }
            // Counted, but nothing logged and no undo: its record hasn't arrived yet, or an older
            // version undid it and gave it back itself.
        }
        // A day longer than doses are looked at, so none is forgotten here and still counted elsewhere.
        let oldest = Self.slot(since) - 86_400
        return DoseStock(left: left, counted: done.filter { $0 >= oldest })
    }

    /// The stock after a tap turned `before` into `after`, for the dose at `time`.
    func moved(at time: Date, from before: DoseRecords, to after: DoseRecords, others: [Date: DoseRecords], units: Int, since: Date) -> DoseStock {
        var doses = others
        let from = min(since, time)
        doses[time] = before
        var s = settled(doses, units: units, since: from)
        // Undone in an older version, which gave it back already.
        if !before.isTaken { s.counted?.remove(Self.slot(time)) }
        doses[time] = after
        s = s.settled(doses, units: units, since: from)
        return s
    }
}
