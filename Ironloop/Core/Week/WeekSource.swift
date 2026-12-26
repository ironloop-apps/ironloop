import Foundation
import SwiftData

/// Collects what the check-in counts. Only reads: a past week is counted anew each time, so what is
/// corrected later is right there too.
@MainActor
enum WeekSource {
    static func look(_ monday: Date, context: ModelContext, now: Date = .now) -> WeekLook {
        func all<T: PersistentModel>(_ d: FetchDescriptor<T>) -> [T] { (try? context.fetch(d)) ?? [] }
        let cal = Calendar.current, end = WeekClock.after(monday), before = WeekClock.after(monday, weeks: -1)
        var look = WeekLook(monday: monday)

        let year = monday.addingTimeInterval(-365 * 86400)
        look.workouts = all(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.finishedAt != nil && $0.startedAt >= year && $0.startedAt < end })).map { workout($0) }

        let weight = BodyKind.weight.rawValue, quarter = monday.addingTimeInterval(-90 * 86400)
        look.weights = all(FetchDescriptor<BodyReading>(predicate: #Predicate { $0.kindRaw == weight && $0.date >= quarter && $0.date < end }))
            .map { .init(date: $0.date, kg: $0.value) }

        look.meals = all(FetchDescriptor<Meal>(predicate: #Predicate { $0.date >= before && $0.date < end })).map(\.facts)
        look.proteinTarget = all(FetchDescriptor<MealProfile>()).first?.proteinTarget
        let days = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: monday) }
        look.doses = doses(days, from: monday, to: end, context: context)
        look.habits = habits(from: monday, to: end, context: context)
        if monday == WeekLogic.reported(now) {
            look.bills = bills(all(FetchDescriptor<DueItem>()), until: WeekClock.after(end), now: now)
            look.ahead = ahead(context, until: WeekClock.after(end), now: now)
        }
        return look
    }

    /// The Monday of the first week with anything in it.
    static func first(_ context: ModelContext) -> Date? {
        var workouts = FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startedAt)])
        workouts.fetchLimit = 1
        var meals = FetchDescriptor<Meal>(sortBy: [SortDescriptor(\.date)])
        meals.fetchLimit = 1
        var readings = FetchDescriptor<BodyReading>(sortBy: [SortDescriptor(\.date)])
        readings.fetchLimit = 1
        var logs = FetchDescriptor<DoseLog>(sortBy: [SortDescriptor(\.scheduledFor)])
        logs.fetchLimit = 1
        let dates: [Date?] = [(try? context.fetch(workouts))?.first?.startedAt, (try? context.fetch(meals))?.first?.date,
                              (try? context.fetch(readings))?.first?.date, (try? context.fetch(logs))?.first?.scheduledFor]
        return dates.compactMap { $0 }.min().map { WeekClock.monday(of: $0) }
    }

    private static func workout(_ s: WorkoutSession) -> WeekLook.Workout {
        let done = s.sets.filter(\.done)
        var tops: [String: Double] = [:]
        for set in done where set.weight > 0 {
            guard let ex = ExerciseLibrary.exercise(set.exerciseID), ex.measure == .weightReps else { continue }
            tops[ex.name] = max(tops[ex.name] ?? 0, set.weight)
        }
        return .init(date: s.startedAt, minutes: (s.finishedAt ?? s.startedAt).timeIntervalSince(s.startedAt) / 60, sets: done.count, km: s.distanceKm, tops: tops)
    }

    /// Doses due by the schedule as it is, and any others that were logged: a medicine stopped or moved
    /// since keeps what was taken of it.
    private static func doses(_ days: [Date], from: Date, to: Date, context: ModelContext) -> [WeekLook.Dose] {
        let logs = DoseLog.standing(from: from, context: context).filter { $0.scheduledFor < to }
        var slots: [DoseSlot: WeekLook.Dose] = [:]
        let marked = Dictionary(grouping: logs.filter { $0.takenAt != nil || $0.skipped }, by: \.medicationID).mapValues { $0.map(\.scheduledFor) }
        for m in (try? context.fetch(FetchDescriptor<Medication>())) ?? [] where m.isActive {
            for t in WeekLogic.due(days.map { m.schedule.doses(on: $0) }, marked: marked[m.id] ?? []) where t >= m.createdAt.addingTimeInterval(-60) {
                slots[DoseSlot(med: m.id, time: t)] = .init(at: t, taken: false)
            }
        }
        for (slot, same) in Dictionary(grouping: logs, by: { DoseSlot(med: $0.medicationID, time: $0.scheduledFor) }) {
            guard let log = DoseLog.counting(same), log.takenAt != nil || log.skipped else { continue }
            slots[slot] = .init(at: slot.time, taken: log.takenAt != nil, skipped: log.skipped)
        }
        return Array(slots.values)
    }

    private static func habits(from: Date, to: Date, context: ModelContext) -> [WeekLook.Habit] {
        let checks = HabitCheck.standing(from: from, context: context).filter { $0.day < to }
        let all = (try? context.fetch(FetchDescriptor<Habit>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        return all.filter { !$0.archived }.map { h in
            .init(name: h.name, weekdays: h.weekdays, created: h.createdAt, done: Set(checks.filter { $0.habitID == h.id }.map { Calendar.current.startOfDay(for: $0.day) }))
        }
    }

    private static func bills(_ items: [DueItem], until: Date, now: Date) -> [WeekLook.Bill] {
        items.filter { $0.kind != .warranty }.compactMap { item in
            let (due, status) = item.current(now: now)
            guard status != .paid, due < until else { return nil }
            var overdue = false
            if case .overdue = status { overdue = true }
            return .init(name: item.name, due: due, amount: item.amount, autoPays: item.autoPays, overdue: overdue)
        }
    }

    private static func ahead(_ context: ModelContext, until: Date, now: Date) -> WeekAhead {
        func all<T: PersistentModel>(_ d: FetchDescriptor<T>) -> [T] { (try? context.fetch(d)) ?? [] }
        var out = WeekAhead()
        let gym = GymWeekDoer.review(all(FetchDescriptor<GymWeekRecord>()), sessions: all(FetchDescriptor<WorkoutSession>()),
                                     days: all(FetchDescriptor<WorkoutDay>(sortBy: [SortDescriptor(\.order)])), now: now)
        if let gym, !gym.answered { out.gymChanges = gym.review.changes.count }
        out.medsLow = all(FetchDescriptor<Medication>()).filter { m in
            m.isActive && (MedLogic.daysLeft(stock: m.stock, unitsPerDose: m.unitsPerDose, dosesPerDay: m.schedule.dosesPerDay).map { $0 <= 7 } ?? false)
        }.count
        let today = Calendar.current.startOfDay(for: now), soon = today.addingTimeInterval(7 * 86400)
        out.expiring = all(FetchDescriptor<CabinetItem>()).filter { i in
            i.kind == .home && i.quantity > 0 && (i.expiry.map { $0 >= today && $0 < soon } ?? false)
        }.count
        let lately = now.addingTimeInterval(-21 * 86400)
        let meals = all(FetchDescriptor<Meal>(predicate: #Predicate { $0.date >= lately }))
        out.plannedMeals = meals.filter { !$0.eaten && $0.date > now && $0.date < until }.count
        // Put in well ahead of its time: that was a plan, also when it is eaten by now.
        out.plansMeals = meals.contains { $0.date < now && $0.date.timeIntervalSince($0.createdAt) > 6 * 3600 }
        return out
    }
}

/// The assistant's sentences for a week, kept on this device so a past week still has them. They go
/// with the numbers they were written for.
@MainActor
enum WeekWords {
    private struct Kept: Codable {
        var facts: String
        var text: String
    }

    private static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Week/words.json")
    }

    private static var kept: [String: Kept] = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Kept].self, from: $0) } ?? [:]

    private static func mark(_ page: WeekPage) -> String {
        AnswerLogic.requestSignature(path: "week", body: Data(page.facts.joined(separator: "\n").utf8))
    }

    static func known(_ page: WeekPage) -> String? {
        guard let k = kept[WeekClock.key(page.monday)], k.facts == mark(page) else { return nil }
        return k.text
    }

    /// Nil without an assistant: the numbers stand by themselves.
    static func write(_ page: WeekPage) async -> String? {
        if let known = known(page) { return known }
        guard !page.isEmpty, ServerConfig.isConfigured || SayEngine.isTesting,
              let text = try? await ServerAPI.weekWords(page.facts) else { return nil }
        guard !SayEngine.isTesting else { return text }
        kept[WeekClock.key(page.monday)] = Kept(facts: mark(page), text: text)
        for old in kept.keys.sorted().dropLast(26) { kept[old] = nil }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(kept) { try? data.write(to: file, options: [.atomic, .completeFileProtection]) }
        return text
    }
}
