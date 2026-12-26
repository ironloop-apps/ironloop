import Foundation
import SwiftData

/// A tile's one-line status. Urgent ones (late, overdue, expired, running low) are tinted so they stand out at a glance.
struct TileStatus: ExpressibleByStringInterpolation, Equatable {
    var text: String
    var urgent = false

    init(stringLiteral value: String) { text = value }
    init(stringInterpolation: DefaultStringInterpolation) { text = String(stringInterpolation: stringInterpolation) }
    private init(text: String, urgent: Bool) { self.text = text; self.urgent = urgent }
    static func urgent(_ text: String) -> TileStatus { TileStatus(text: text, urgent: true) }
}

/// What the Home tiles read. Only what their one line needs: Home stays open under every screen, so
/// whatever it reads is read again after each tick in the gym.
enum HomeReads {
    /// The first of these that is newest: enough to know there are any, or what the last one was.
    static func newest<T: PersistentModel>(_ sort: SortDescriptor<T>, where predicate: Predicate<T>? = nil) -> FetchDescriptor<T> {
        var d = FetchDescriptor<T>(predicate: predicate, sortBy: [sort])
        d.fetchLimit = 1
        return d
    }

    // MARK: Gym

    /// A muscle not worked for `GymCoach.staleCap` days waits no longer than one never worked, so
    /// older workouts don't change what is next. A few days more, for other time zones.
    static func gymFrom(_ now: Date) -> Date {
        let cal = Calendar.current
        return cal.date(byAdding: .day, value: -(GymCoach.staleCap + 5), to: cal.startOfDay(for: now)) ?? .distantPast
    }

    static func workouts(from: Date) -> FetchDescriptor<WorkoutSession> {
        FetchDescriptor(predicate: #Predicate<WorkoutSession> { $0.startedAt >= from }, sortBy: [SortDescriptor(\WorkoutSession.startedAt, order: .reverse)])
    }

    static var openWorkout: FetchDescriptor<WorkoutSession> {
        newest(SortDescriptor(\WorkoutSession.startedAt, order: .reverse), where: #Predicate<WorkoutSession> { $0.finishedAt == nil && $0.putAwayAt == nil })
    }

    static var lastWorkout: FetchDescriptor<WorkoutSession> {
        newest(SortDescriptor(\WorkoutSession.startedAt, order: .reverse), where: #Predicate<WorkoutSession> { $0.finishedAt != nil })
    }

    /// However long ago: the plan goes on after it.
    static var lastPlannedWorkout: FetchDescriptor<WorkoutSession> {
        let free = GymPlan.freeDayID
        return newest(SortDescriptor(\WorkoutSession.startedAt, order: .reverse), where: #Predicate<WorkoutSession> { $0.finishedAt != nil && $0.dayID != free })
    }

    // MARK: Medicines and habits

    /// Last night's late dose can still be open just after midnight.
    static func dosesFrom(_ now: Date) -> Date {
        let cal = Calendar.current
        return cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now)) ?? .distantPast
    }

    /// A few more: which of them are from then on depends on where they were logged, see `DoseLog.slot`.
    static func doses(from: Date) -> FetchDescriptor<DoseLog> {
        let from = from.addingTimeInterval(-DoseLog.zones)
        return FetchDescriptor(predicate: #Predicate<DoseLog> { $0.scheduledFor >= from })
    }
    static func doseUndos(from: Date) -> FetchDescriptor<DoseUndo> {
        let from = from.addingTimeInterval(-DoseLog.zones)
        return FetchDescriptor(predicate: #Predicate<DoseUndo> { $0.scheduledFor >= from })
    }

    static func checks(on day: Date) -> FetchDescriptor<HabitCheck> { FetchDescriptor(predicate: #Predicate<HabitCheck> { $0.day == day }) }
    static func habitUndos(on day: Date) -> FetchDescriptor<HabitUndo> { FetchDescriptor(predicate: #Predicate<HabitUndo> { $0.day == day }) }

    // MARK: Meals and readings

    static func meals(on day: Date) -> FetchDescriptor<Meal> {
        let next = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? .distantFuture
        return FetchDescriptor(predicate: #Predicate<Meal> { $0.date >= day && $0.date < next }, sortBy: [SortDescriptor(\Meal.date, order: .reverse)])
    }

    static var lastMeal: FetchDescriptor<Meal> { newest(SortDescriptor(\Meal.date, order: .reverse)) }
    static var lastReading: FetchDescriptor<BodyReading> { newest(SortDescriptor(\BodyReading.date, order: .reverse)) }

    // MARK: Goals

    /// Whether a goal is reached can hang on something from long ago: the heaviest set ever, a streak,
    /// every workout since. So these go by what the open goals are about, not by date.
    struct Goals {
        /// Exercises, and the least weight that reaches one of the targets.
        var lifts: [String] = []
        var weight = Double.greatestFiniteMagnitude
        var workoutsFrom = Date.distantFuture
        var habits: [UUID] = []
        var bodyKind = ""

        init(_ goals: [Goal]) {
            for g in goals where g.completedAt == nil {
                switch g.kind {
                case .lift:
                    lifts.append(g.ref)
                    weight = min(weight, g.target)
                case .workouts: workoutsFrom = min(workoutsFrom, g.createdAt)
                case .streak: if let id = UUID(uuidString: g.ref) { habits.append(id) }
                case .weight: bodyKind = BodyKind.weight.rawValue
                case .manual: break
                }
            }
        }

        var sets: FetchDescriptor<LoggedSet> {
            let ids = lifts, least = weight
            return FetchDescriptor(predicate: #Predicate<LoggedSet> { $0.done && $0.weight >= least && ids.contains($0.exerciseID) })
        }
        var sessions: FetchDescriptor<WorkoutSession> { HomeReads.workouts(from: workoutsFrom) }
        var checks: FetchDescriptor<HabitCheck> {
            let ids = habits
            return FetchDescriptor(predicate: #Predicate<HabitCheck> { ids.contains($0.habitID) })
        }
        var undos: FetchDescriptor<HabitUndo> {
            let ids = habits
            return FetchDescriptor(predicate: #Predicate<HabitUndo> { ids.contains($0.habitID) })
        }
        var body: FetchDescriptor<BodyReading> {
            let kind = bodyKind
            return FetchDescriptor(predicate: #Predicate<BodyReading> { $0.kindRaw == kind })
        }
    }
}

/// What the tiles say about it.
@MainActor
enum HomeStatus {
    static func gym(open: Bool, history: GymHistory, plan: [ProgramDay], now: Date = .now) -> TileStatus {
        if open { return .urgent("Workout in progress") }
        guard let next = history.pickDay(plan, now: now)?.day else { return "Set up your plan" }
        return "Next: \(next.title)"
    }

    static func meds(_ meds: [Medication], logs: [DoseLog], undos: [DoseUndo], now: Date = .now) -> TileStatus {
        let active = meds.filter(\.isActive)
        if active.isEmpty { return "Add your medicines" }
        let listed = active.flatMap { m in
            MedLogic.listed(m.schedule, addedAt: m.createdAt, now: now).map { (m.id, $0) }
        }
        let doses = listed.filter { Calendar.current.isDate($0.1, inSameDayAs: now) }
        let times = Set(listed.map { $0.1 })
        let logs = DoseLog.standing(logs.filter { times.contains($0.slot) }, undos)
        let taken = doses.filter { id, t in logs.contains { $0.medicationID == id && $0.slot == t && $0.takenAt != nil } }.count
        // The same words and times as on the Meds screen: due now from half an hour before until
        // two hours after, then missed.
        let open = listed.filter { id, t in
            !logs.contains { $0.medicationID == id && $0.slot == t && ($0.takenAt != nil || $0.skipped) }
        }
        let missed = open.filter { DoseWindow.isMissed($0.1, at: now) }.count
        let due = open.filter { DoseWindow.isDue($0.1, at: now) }.count
        if due > 0 { return .urgent(missed > 0 ? "\(due) due now · \(missed) missed" : "\(due) dose\(due == 1 ? "" : "s") due now") }
        if missed > 0 { return .urgent("\(missed) dose\(missed == 1 ? "" : "s") missed") }
        if doses.isEmpty { return "Nothing due today" }
        return "\(taken) of \(doses.count) taken today"
    }

    static func habits(_ habits: [Habit], checks: [HabitCheck], undos: [HabitUndo], now: Date = .now) -> TileStatus {
        let today = Calendar.current.startOfDay(for: now)
        let due = habits.filter { !$0.archived && HabitLogic.isScheduled($0.weekdays, on: today) }
        if habits.isEmpty { return "Start a habit" }
        if due.isEmpty { return "Nothing due today" }
        let ticks = HabitCheck.standing(checks.filter { $0.day == today }, undos)
        let done = due.filter { h in ticks.contains { $0.habitID == h.id && $0.day == today } }.count
        return done == due.count ? "All done today" : "\(done) of \(due.count) done today"
    }

    static func goals(_ goals: [Goal], progress p: GoalProgress) -> TileStatus {
        if goals.isEmpty { return "Set your first goal" }
        let done = goals.filter { $0.completedAt != nil || p.fraction($0) >= 1 }.count
        return TileStatus(stringLiteral: "\(goals.count - done) in progress" + (done > 0 ? " · \(done) done" : ""))
    }

    static func body(_ last: BodyReading?) -> TileStatus {
        guard let last else { return "Weight, BP, sugar" }
        return "\(last.kind.title) \(BodyLogic.display(last.kind, value: last.value, value2: last.value2)) \(last.kind.unit)"
    }

    /// `last`: the newest there is, when today has none.
    static func meals(today: [Meal], last: Meal?, now: Date = .now) -> TileStatus {
        TileStatus(stringLiteral: MealLogic.tile((today.isEmpty ? last.map { [$0] } ?? [] : today).map(\.facts), now: now))
    }
}

extension GoalProgress {
    /// Enough to tell which goals are reached. `sets`: those heavy enough for one of the lifts.
    init(sets: [LoggedSet], sessions: [WorkoutSession], habits: [Habit], checks: [HabitCheck], body: [BodyReading]) {
        var all = sessions, seen = Set(sessions.map(\.id))
        for s in sets.compactMap(\.session) where seen.insert(s.id).inserted { all.append(s) }
        self.init(sessions: all, habits: habits, checks: checks, body: body)
    }
}

extension GymHistory {
    /// For what is next: the last weeks, and the last workout of the plan if that was before.
    static func recent(_ sessions: [WorkoutSession], planned: [WorkoutSession], effect: WeekEffect) -> GymHistory {
        GymHistory(sessions + planned.filter { p in !sessions.contains { $0.id == p.id } }, effect: effect)
    }

    /// Today's plan day, read from the store.
    @MainActor
    static func today(_ plan: [ProgramDay], effect: WeekEffect, context: ModelContext, now: Date = .now) -> GymCoach.DayPick? {
        func fetch(_ d: FetchDescriptor<WorkoutSession>) -> [WorkoutSession] { (try? context.fetch(d)) ?? [] }
        let pick = recent(fetch(HomeReads.workouts(from: HomeReads.gymFrom(now))), planned: fetch(HomeReads.lastPlannedWorkout), effect: effect)
            .pickDay(plan, now: now)
        // Never, or only not in these weeks: all of them can tell. Rare, so it is worth reading them.
        guard pick?.reason?.hasSuffix(GymCoach.neverWorked) == true else { return pick }
        return GymHistory(fetch(FetchDescriptor()), effect: effect).pickDay(plan, now: now)
    }
}
