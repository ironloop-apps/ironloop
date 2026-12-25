import Foundation

/// Which habit and day a record is about.
struct HabitSlot: Hashable {
    let habit: UUID
    let day: Date
}

/// Every record of one habit on one day, from all your devices: the habit side of `DoseRecords`.
struct HabitTicks: Hashable {
    /// When it was ticked. Nil from an older version of the app, which keeps no time.
    var ticks: [Date?] = []
    /// When it was unticked. Kept as a record: a deleted tick can't tell a late copy that it is void.
    var undos: [Date] = []

    /// An untick covers every tick before it, also a copy that arrives from another device later.
    /// One without a time stands: unticking would have deleted it, so it wasn't about this one.
    static func stands(_ tick: Date?, undone: Date?) -> Bool {
        guard let tick, let undone else { return true }
        return tick >= undone
    }

    var isDone: Bool {
        let undone = undos.max()
        return ticks.contains { Self.stands($0, undone: undone) }
    }

    /// The records after a tap at `when`, handled at `now`; nil when it changes nothing.
    func after(done: Bool, when: Date, now: Date) -> HabitTicks? {
        guard done != isDone, let at = SyncLogic.tapTime(when, now: now, last: (undos + ticks.compactMap { $0 }).max()) else { return nil }
        return done ? HabitTicks(ticks: [at]) : HabitTicks(undos: [at])
    }

    /// Without what an untick covers, and without unticks that no longer matter. The same on every
    /// device, so all of them may do it.
    func tidied() -> HabitTicks {
        let undone = undos.max()
        return HabitTicks(ticks: ticks.filter { Self.stands($0, undone: undone) }, undos: isDone ? [] : undos.filter { $0 == undone })
    }
}
