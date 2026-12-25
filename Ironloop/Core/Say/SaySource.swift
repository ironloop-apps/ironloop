import Foundation
import SwiftData

/// Your own things as `SayPlan` needs them, and the few names the server gets.
@MainActor
enum SaySource {
    private static func all<T: PersistentModel>(_ d: FetchDescriptor<T>, _ context: ModelContext) -> [T] { (try? context.fetch(d)) ?? [] }

    /// Siri may have started the app without a screen: your own exercises are read into the library
    /// by one.
    private static func loadCustomExercises(_ context: ModelContext) {
        guard ExerciseLibrary.custom.isEmpty else { return }
        ExerciseLibrary.custom = Dictionary(all(FetchDescriptor<CustomExercise>(), context).map { ($0.id, $0.exercise) }, uniquingKeysWith: { a, _ in a })
    }

    /// Exercises in your plan or your log, the ones you do most first.
    private static func yourExercises(_ context: ModelContext) -> [String] {
        var count: [String: Int] = [:]
        for s in all(FetchDescriptor<DaySlot>(), context) { count[s.exerciseID, default: 0] += 1 }
        for s in all(FetchDescriptor<LoggedSet>(predicate: #Predicate { $0.done }), context) { count[s.exerciseID, default: 0] += 1 }
        for id in ExerciseLibrary.custom.keys { count[id, default: 0] += 1 }
        return count.keys.sorted { (count[$0] ?? 0, $1) > (count[$1] ?? 0, $0) }
    }

    /// Only names. Nothing about when, how much or how often, and never anything from the Vault.
    static func names(_ context: ModelContext) -> ServerAPI.SayNames {
        loadCustomExercises(context)
        return ServerAPI.SayNames(
            medicines: all(FetchDescriptor<Medication>(sortBy: [SortDescriptor(\.name)]), context).filter(\.isActive).map(\.name),
            habits: all(FetchDescriptor<Habit>(sortBy: [SortDescriptor(\.createdAt)]), context).filter { !$0.archived }.map(\.name),
            bills: all(FetchDescriptor<DueItem>(sortBy: [SortDescriptor(\.name)]), context).filter { $0.kind != .warranty }.map(\.name),
            exercises: yourExercises(context).compactMap { ExerciseLibrary.exercise($0)?.name },
            lists: all(FetchDescriptor<CaptureList>(sortBy: [SortDescriptor(\.order)]), context).prefix(30)
                .map { ServerAPI.ListInfo(key: $0.key, name: $0.sortingName) })
    }

    static func facts(_ s: Saying, context: ModelContext, now: Date = .now) -> SayFacts {
        loadCustomExercises(context)
        CaptureLists.seedIfNeeded(context)
        let cal = Calendar.current
        var f = SayFacts(said: s.at, now: now, sentence: s.text, calendar: cal)

        // As far back as words like "last Saturday" can reach.
        let logs = Dictionary(grouping: DoseLog.standing(from: s.at.addingTimeInterval(-40 * 86_400), context: context), by: \.medicationID)
        f.meds = all(FetchDescriptor<Medication>(sortBy: [SortDescriptor(\.name)]), context).filter(\.isActive).map { m -> SayFacts.Med in
            var marks: [Date: SayFacts.Mark] = [:]
            for (time, copies) in Dictionary(grouping: logs[m.id] ?? [], by: \.scheduledFor) {
                guard let log = DoseLog.counting(copies) else { continue }
                if let at = log.takenAt { marks[time] = .taken(at) } else if log.skipped { marks[time] = .skipped }
            }
            let last = UserDefaults.standard.integer(forKey: MedActions.lastRefillKey(m))
            return .init(id: m.id, name: m.name, dose: m.dose, schedule: m.schedule, addedAt: m.createdAt, units: m.unitsPerDose,
                         stock: m.stock, lastRefill: last > 0 ? last : nil, marks: marks)
        }

        let ticks = Dictionary(grouping: HabitCheck.standing(from: s.at.addingTimeInterval(-40 * 86_400), context: context), by: \.habitID)
        f.habits = all(FetchDescriptor<Habit>(sortBy: [SortDescriptor(\.createdAt)]), context).filter { !$0.archived }.map { h -> SayFacts.Habit in
            SayFacts.Habit(id: h.id, name: h.name, weekdays: h.weekdays, done: Set((ticks[h.id] ?? []).map { cal.startOfDay(for: $0.day) }))
        }
        f.bills = all(FetchDescriptor<DueItem>(sortBy: [SortDescriptor(\.name)]), context).filter { $0.kind != .warranty }.map { d -> SayFacts.Bill in
            let (due, status) = d.current(now: s.at)
            return .init(id: d.id, name: d.name, due: due, status: status, autoPays: d.autoPays)
        }

        let yours = Set(yourExercises(context))
        let sessions = all(FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)]), context)
        f.workoutOpen = sessions.contains { !$0.isFinished }
        var last: [String: SetResult] = [:]
        for session in sessions.prefix(60) where session.isFinished {
            for set in session.sets.sorted(by: { $0.index > $1.index }) where set.done && last[set.exerciseID] == nil { last[set.exerciseID] = set.result }
        }
        f.exercises = ExerciseLibrary.all.map { x -> SayFacts.Exercise in
            SayFacts.Exercise(id: x.id, name: x.name, aliases: x.aliases, measure: x.measure, machine: CardioMachine.of(x) != nil, yours: yours.contains(x.id),
                  lastReps: last[x.id]?.reps, lastWeight: last[x.id]?.weight)
        }
        f.gymUnit = .current
        f.items = all(FetchDescriptor<CabinetItem>(sortBy: [SortDescriptor(\.name)]), context).map {
            .init(id: $0.id, name: $0.name, medical: $0.kind == .medical, quantity: $0.quantity, unit: $0.unit)
        }
        f.countdowns = all(FetchDescriptor<Countdown>(), context).map { .init(id: $0.id, name: $0.title, date: $0.date, since: $0.since) }

        let from = cal.startOfDay(for: s.at).addingTimeInterval(-86_400), to = s.at.addingTimeInterval(2 * 86_400)
        let meals = all(FetchDescriptor<Meal>(predicate: #Predicate { $0.date >= from && $0.date < to }), context)
        f.eaten = meals.filter(\.eaten).map { .init(id: $0.id, name: $0.title, date: $0.date) }
        f.planned = meals.filter { !$0.eaten }.map { .init(id: $0.id, name: $0.title, date: $0.date) }

        f.shopping = all(FetchDescriptor<CaptureItem>(predicate: #Predicate { !$0.done }), context)
            .filter { ShoppingLogic.isShopping($0.text, onShoppingList: $0.bucketRaw == Shopping.listKey) }
            .map { .init(id: $0.id, name: $0.text, date: $0.createdAt) }
        f.lists = all(FetchDescriptor<CaptureList>(sortBy: [SortDescriptor(\.order)]), context).map { .init(key: $0.key, name: $0.name) }

        let kind = BodyKind.weight.rawValue
        var weight = FetchDescriptor<BodyReading>(predicate: #Predicate { $0.kindRaw == kind }, sortBy: [SortDescriptor(\.date, order: .reverse)])
        weight.fetchLimit = 1
        f.lastWeight = all(weight, context).first?.value
        return f
    }
}
