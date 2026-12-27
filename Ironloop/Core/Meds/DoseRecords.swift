import Foundation

/// Which dose a record is about.
struct DoseSlot: Hashable {
    let med: UUID
    let time: Date
}

/// What one record says about a dose, kept free of SwiftData so it can be unit tested.
struct DoseMark: Hashable {
    var takenAt: Date?
    var skipped = false
    /// When it was logged. Nil, or before the time it was taken, when an older version of the app wrote
    /// it. After it, when what came later was taken back: see `DoseRecords.takenAgain`.
    var loggedAt: Date?

    var isLogged: Bool { takenAt != nil || skipped }
    var saidAt: Date? { takenAt.map { max($0, loggedAt ?? $0) } ?? loggedAt }

    /// An older version takes a dose off the stock without noting which one, so that is never done again.
    var notesStock: Bool {
        guard let takenAt, let loggedAt else { return false }
        return takenAt.timeIntervalSince(loggedAt) < 1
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

    /// The records after a tap at `when`, handled at `now`; nil when it changes nothing. `takenAt`: the
    /// time you say you took it, when that was before the tap.
    func after(_ action: Action, when: Date, now: Date, takenAt said: Date? = nil) -> DoseRecords? {
        guard let at = SyncLogic.tapTime(when, now: now, last: (undos + marks.compactMap(\.saidAt)).max()) else { return nil }
        switch action {
        case .take:
            // Nothing from before matters once it is taken.
            let then = said.map { Date(timeIntervalSince1970: $0.timeIntervalSince1970.rounded(.down)) } ?? at
            return isTaken ? nil : DoseRecords(marks: [DoseMark(takenAt: min(then, at), loggedAt: at)])
        case .skip:
            if let current, current.takenAt == nil { return nil }
            return DoseRecords(marks: [DoseMark(skipped: true, loggedAt: at)], undos: isTaken ? [at] : undos)
        case .undo:
            return current == nil ? nil : DoseRecords(undos: [at])
        }
    }

    /// Taken at `at` again, after a later skip or undo was itself taken back. Logged as of now, so it is
    /// the last word wherever it arrives first: the other device may still have the undo, and would
    /// clear away what is older than that.
    func takenAgain(_ at: Date, now: Date) -> DoseRecords {
        let last = (undos + marks.compactMap(\.saidAt)).max()
        return DoseRecords(marks: [DoseMark(takenAt: at, loggedAt: SyncLogic.tapTime(now, now: now, last: last) ?? now)])
    }

    /// Without what an undo covers, and without undos that no longer matter. The same on every
    /// device, so all of them may do it: the last word is never what goes.
    func tidied() -> DoseRecords {
        let undone = undos.max()
        return DoseRecords(marks: marks.filter { $0.stands(undone: undone) }, undos: isTaken ? [] : undos.filter { $0 == undone })
    }
    /// One record where two devices each made one: the latest of those that count, so an undo in
    /// between that arrives later doesn't cover the one that is kept. A skip from after it is kept too: taken
    /// counts for now, but if its undo is still on its way, the skip is what is left. Runs on one device only.
    func oneCopy() -> DoseRecords {
        func rank(_ m: DoseMark) -> (Int, Date) {
            (SyncLogic.doseScore(taken: m.takenAt != nil, skipped: m.skipped), m.saidAt ?? .distantPast)
        }
        guard marks.count > 1, var kept = marks.max(by: { rank($0) < rank($1) }) else { return self }
        // An older version took one of them off the stock: that must stay known.
        if marks.contains(where: { $0.takenAt != nil && !$0.notesStock }) { kept.loggedAt = nil }
        let since = kept.saidAt ?? .distantFuture
        let skip = kept.takenAt == nil ? nil : marks.filter { $0.takenAt == nil && ($0.saidAt ?? .distantPast) > since }.max { $0.saidAt! < $1.saidAt! }
        return DoseRecords(marks: [kept] + (skip.map { [$0] } ?? []), undos: undos)
    }
}

/// A medicine's stock with the doses already taken off it. They are saved together, so whichever
/// device's number survives a sync, it is known what it is missing.
struct DoseStock: Equatable {
    var left: Int?
    /// What each dose took off, by scheduled time: nothing when there was none left. Nil when never
    /// noted: then the number is right as it is.
    var counted: [Int: Int]?

    init(left: Int?, counted: [Int: Int]? = nil) {
        self.left = left
        self.counted = counted
    }

    init(left: Int?, saved: String?) {
        self.init(left: left, counted: saved.map { text in
            Dictionary(text.split(separator: ",").compactMap { entry -> (Int, Int)? in
                let parts = entry.split(separator: ":").compactMap { Int($0) }
                return parts.count == 2 ? (parts[0], parts[1]) : nil
            }, uniquingKeysWith: { a, _ in a })
        })
    }

    var saved: String? {
        counted.map { $0.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",") }
    }

    // What is stored: "moment:used" for each dose, and entries older versions of the app skip: "o" and the moment for
    // those that are the moment a record without a zone has, and at the end "z" and the zone the others are written in.
    // Without that an older version wrote it, and each is the moment of its record.

    /// - Parameters:
    ///   - old: the doses whose records have no zone, by the moment in those. `all`: every dose, likewise.
    ///   - zone: the medicine's own, and when it was made.
    static func read(_ left: Int?, _ text: String?, old: [Int: Date], all: [Int: Date], zone: String?, made: Date?) -> DoseStock {
        guard let text else { return DoseStock(left: left) }
        let entries = text.split(separator: ","), mark = entries.last { $0.hasPrefix("z") }.map { String($0.dropFirst()) }
        let raw = Set(entries.filter { $0.hasPrefix("o") }.compactMap { Int($0.dropFirst()) })
        var rest = raw, counted: [Int: Int] = [:]
        for entry in entries {
            let parts = entry.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2 else { continue }
            let at = Date(timeIntervalSince1970: TimeInterval(parts[0])), slot: Date
            if mark == nil {
                slot = all[parts[0]] ?? DayZone.readNote(at, zone: zone, made: made)
            } else if rest.remove(parts[0]) != nil {
                slot = old[parts[0]] ?? DayZone.slot(at, zone: nil, made: made)
            } else {
                slot = DayZone.readNote(at, zone: mark, made: made)
            }
            counted[Self.slot(slot)] = max(counted[Self.slot(slot)] ?? 0, parts[1])
        }
        return DoseStock(left: left, counted: counted)
    }

    /// - Parameter old: the moments in the records that have no zone, by the time of the dose. Where they were made may
    ///   only be known later, and then they are at another time here. `own`: likewise for those written in `zone`. The
    ///   clock can skip the time of one here, and then its time here leads to another one there.
    func written(in zone: String, old: [Int: Int], own: [Int: Int] = [:]) -> String? {
        counted.map { all in
            // An old moment first: `read` takes it for that.
            let raw = all.compactMap { slot, used in old[slot].map { ($0, used) } }.sorted { $0.0 < $1.0 }
            let rest = all.filter { old[$0.key] == nil }.map { (own[$0] ?? Self.slot(DayZone.noted(Date(timeIntervalSince1970: TimeInterval($0)), in: zone)), $1) }.sorted { $0.0 < $1.0 }
            return ((raw + rest).map { "\($0.0):\($0.1)" } + raw.map { "o\($0.0)" } + ["z" + zone]).joined(separator: ",")
        }
    }

    /// With every dose under the time `name` gives it.
    func renamed(_ name: (Date) -> Date) -> DoseStock {
        DoseStock(left: left, counted: counted.map { all in
            Dictionary(all.map { (Self.slot(name(Date(timeIntervalSince1970: TimeInterval($0)))), $1) }, uniquingKeysWith: max)
        })
    }

    static func slot(_ time: Date) -> Int { Int(time.timeIntervalSince1970.rounded()) }

    /// Takes off every dose taken and not yet counted, and gives back every one undone, each once.
    /// Doses before `since` stay as they are.
    func settled(_ doses: [Date: DoseRecords], units: Int, since: Date) -> DoseStock {
        guard var left else { return DoseStock(left: nil) }
        var done = counted ?? [:]
        // Given back before anything is taken off, or a dose finds nothing left while one is coming back.
        for (time, dose) in doses.sorted(by: { ($0.value.isTaken ? 1 : 0, $0.key) < ($1.value.isTaken ? 1 : 0, $1.key) }) where time >= since {
            let slot = Self.slot(time)
            if dose.isTaken {
                guard done[slot] == nil else { continue }
                // Also taken in an older version somewhere: that one took it off.
                let undone = dose.undos.max()
                let noted = dose.marks.allSatisfy { $0.takenAt == nil || $0.notesStock || !$0.stands(undone: undone) }
                guard counted != nil, noted else { done[slot] = units; continue }
                let used = min(units, max(0, left))
                left -= used
                done[slot] = used
            } else if !dose.undos.isEmpty, let used = done.removeValue(forKey: slot) {
                left += used
            }
            // Counted, but nothing logged and no undo: its record hasn't arrived yet, or an older
            // version undid it and gave it back itself.
        }
        // Some days longer than doses are looked at, so none is forgotten here and still counted elsewhere: also not by a
        // device in another time zone.
        let oldest = Self.slot(since) - 3 * 86_400
        return DoseStock(left: left, counted: done.filter { $0.key >= oldest })
    }

    /// After doses were moved to another time: what each took off goes with it. `moved` gives the new time of one that was.
    /// The old time stays noted, with nothing: the other device can get this before the dose itself has moved there.
    func retimed(_ moved: (Date) -> Date?) -> DoseStock {
        DoseStock(left: left, counted: counted.map { all in
            Dictionary(all.flatMap { slot, used in
                moved(Date(timeIntervalSince1970: TimeInterval(slot))).map { [(Self.slot($0), used), (slot, 0)] } ?? [(slot, used)]
            }, uniquingKeysWith: +)
        })
    }

    /// `settled`, for what happens by itself after a sync: nil unless the number changes. Saving a
    /// medicine sends all of it, over what another device changed on it, so never for the notes alone. Unless one
    /// dose came back as another went off: with the old notes that would be done once more, by then maybe with
    /// another number of units.
    func corrected(_ doses: [Date: DoseRecords], units: Int, since: Date) -> DoseStock? {
        let new = settled(doses, units: units, since: since)
        let gaveBack = (counted ?? [:]).contains { $0.key >= Self.slot(since) && new.counted?[$0.key] == nil }
        return new.left == left && !gaveBack ? nil : new
    }

    /// The stock after a refill. The doses it is missing are noted with it. `added` below zero takes a
    /// refill back: never to less than nothing, and it doesn't start counting what isn't counted.
    func refilled(by added: Int, _ doses: [Date: DoseRecords], units: Int, since: Date) -> DoseStock {
        if added < 0, left == nil { return self }
        var s = DoseStock(left: left ?? 0, counted: counted).settled(doses, units: units, since: since)
        s.left = added < 0 ? max(0, (s.left ?? 0) + added) : min(99_999, (s.left ?? 0) + added)
        return s
    }

    /// The stock after a tap turned `before` into `after`, for the dose at `time`.
    func moved(at time: Date, from before: DoseRecords, to after: DoseRecords, others: [Date: DoseRecords], units: Int, since: Date) -> DoseStock {
        var doses = others
        let from = min(since, time)
        doses[time] = before
        var s = settled(doses, units: units, since: from)
        // Noted as counted, but open here: another device took it, and that is still on its way. (Or an older version
        // undid it and gave it back, which can't be told from that; then the number is one dose too high.)
        // Noted with nothing, it is a time whose dose was moved away, and this is another one.
        if before == DoseRecords(), s.counted?[Self.slot(time)] == 0 { s.counted?[Self.slot(time)] = nil }
        doses[time] = after
        return s.settled(doses, units: units, since: from)
    }
}
