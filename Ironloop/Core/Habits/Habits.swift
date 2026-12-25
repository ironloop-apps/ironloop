import Foundation
import SwiftData

@Model
final class Habit {
    var id: UUID = UUID()
    var name: String = ""
    var symbol: String = "checkmark"
    /// 1 = Sunday ... 7 = Saturday. Empty means every day.
    var weekdays: [Int] = []
    /// Minutes after midnight for a daily nudge; nil for none.
    var reminder: Int?
    var archived: Bool = false
    var createdAt: Date = Date()

    init(name: String, symbol: String = "checkmark") {
        self.name = name
        self.symbol = symbol
    }
}

/// One day a habit was done. `day` is the start of that day. One that was unticked since may still
/// be here: read them through `standing`.
@Model
final class HabitCheck {
    var id: UUID = UUID()
    var habitID: UUID = UUID()
    var day: Date = Date()
    /// When it was ticked, see `HabitTicks`. Optional: records from older versions have none.
    var tickedAt: Date?

    init(habitID: UUID, day: Date, tickedAt: Date? = nil) {
        self.habitID = habitID
        self.day = day
        self.tickedAt = tickedAt
    }

    /// The ticks that no later untick covers. A copy of one that was unticked can still come in from
    /// another device, and is there until `HabitSync.settle` clears it.
    static func standing(_ checks: [HabitCheck], _ undos: [HabitUndo]) -> [HabitCheck] {
        guard !undos.isEmpty else { return checks }
        let undone = Dictionary(undos.map { (HabitSlot(habit: $0.habitID, day: $0.day), $0.at) }, uniquingKeysWith: max)
        return checks.filter { check in
            guard let at = undone[HabitSlot(habit: check.habitID, day: check.day)] else { return true }
            return HabitTicks.stands(check.tickedAt, undone: at)
        }
    }

    /// The standing ticks from `from` on.
    @MainActor
    static func standing(from: Date = .distantPast, context: ModelContext) -> [HabitCheck] {
        standing((try? context.fetch(FetchDescriptor<HabitCheck>(predicate: #Predicate { $0.day >= from }))) ?? [],
                 (try? context.fetch(FetchDescriptor<HabitUndo>())) ?? [])
    }
}

/// A habit that was ticked and then unticked. A record of its own, like `DoseUndo`.
@Model
final class HabitUndo {
    var id: UUID = UUID()
    var habitID: UUID = UUID()
    var day: Date = Date()
    var at: Date = Date()

    init(habitID: UUID, day: Date, at: Date) {
        self.habitID = habitID
        self.day = day
        self.at = at
    }
}

/// Which habit and day a record is about.
struct HabitSlot: Hashable {
    let habit: UUID
    let day: Date
}

/// Puts `HabitTicks` to work on the stored records. It only adds and deletes ticks and unticks: the
/// habit itself is never saved here, so an old copy of it can't go over a newer one.
@MainActor
enum HabitSync {
    /// Ticks or unticks a day, on every screen and from every button. `when` is the tap itself; a
    /// widget's can be handled later. `wholeDay`: a tick made in another time zone, which starts at
    /// another hour, is this day's too; the widget shows it so. False when it couldn't be saved.
    @discardableResult
    static func set(_ habit: UUID, day: Date, wholeDay: Bool = false, done: Bool, when: Date = .now, context: ModelContext) -> Bool {
        let cal = Calendar.current, now = Date()
        let day = cal.startOfDay(for: day), next = cal.date(byAdding: .day, value: 1, to: day) ?? day
        // Several for a moment, when both devices ticked it offline: a tap is about all of them.
        let checks = ((try? context.fetch(FetchDescriptor<HabitCheck>(predicate: #Predicate { $0.habitID == habit && $0.day >= day && $0.day < next }))) ?? [])
            .filter { wholeDay || $0.day == day }
        let undos = ((try? context.fetch(FetchDescriptor<HabitUndo>(predicate: #Predicate { $0.habitID == habit && $0.day >= day && $0.day < next }))) ?? [])
            .filter { wholeDay || $0.day == day }
        if done, !HabitCheck.standing(checks, undos).isEmpty { return true }
        var changed = false
        for start in done ? [day] : Set(checks.map(\.day)) {
            let c = checks.filter { $0.day == start }, u = undos.filter { $0.day == start }
            guard let new = HabitTicks(ticks: c.map(\.tickedAt), undos: u.map(\.at)).after(done: done, when: min(when, now), now: now) else { continue }
            if replace(c, u, with: new, slot: HabitSlot(habit: habit, day: start), context: context) { changed = true }
        }
        guard changed else { return true }
        do { try context.save() } catch { return false }
        return true
    }

    /// Clears what an untick covers. Runs on every device, after every sync and whenever the app
    /// comes forward.
    static func settle(context: ModelContext, now: Date = .now) {
        let all = (try? context.fetch(FetchDescriptor<HabitUndo>())) ?? []
        guard !all.isEmpty else { return }
        var changed = false
        // By now every device has long heard of it.
        let old = now.addingTimeInterval(-90 * 86_400)
        for u in all where u.day < old {
            context.delete(u)
            changed = true
        }
        let undos = Dictionary(grouping: all.filter { $0.day >= old }) { HabitSlot(habit: $0.habitID, day: $0.day) }
        let checks = Dictionary(grouping: (try? context.fetch(FetchDescriptor<HabitCheck>(predicate: #Predicate { $0.day >= old }))) ?? []) {
            HabitSlot(habit: $0.habitID, day: $0.day)
        }
        for (slot, u) in undos {
            let c = checks[slot] ?? []
            let new = HabitTicks(ticks: c.map(\.tickedAt), undos: u.map(\.at)).tidied()
            if replace(c, u, with: new, slot: slot, context: context) { changed = true }
        }
        if changed { try? context.save() }
    }

    /// Writes only the difference. Returns whether there was one.
    @discardableResult
    private static func replace(_ checks: [HabitCheck], _ undos: [HabitUndo], with new: HabitTicks, slot: HabitSlot, context: ModelContext) -> Bool {
        let ticks = SyncLogic.difference(checks, \.tickedAt, to: new.ticks), times = SyncLogic.difference(undos, \.at, to: new.undos)
        for c in ticks.drop { context.delete(c) }
        for u in times.drop { context.delete(u) }
        for at in ticks.add { context.insert(HabitCheck(habitID: slot.habit, day: slot.day, tickedAt: at)) }
        for at in times.add { context.insert(HabitUndo(habitID: slot.habit, day: slot.day, at: at)) }
        return !(ticks.drop.isEmpty && ticks.add.isEmpty && times.drop.isEmpty && times.add.isEmpty)
    }
}
