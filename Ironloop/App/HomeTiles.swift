import SwiftData
import SwiftUI

/// One tile with its status. Each reads for itself, so ticking a set only looks at the gym again.
struct HomeTile: View {
    struct Look {
        let module: Module
        let wide: Bool

        @MainActor
        func callAsFunction(_ status: TileStatus) -> ModuleTile { ModuleTile(module: module, status: status, wide: wide) }
    }

    let look: Look
    /// When Home was last drawn. A tile says how things are now, also when nothing it reads changed.
    let seen: Date

    var body: some View {
        switch look.module {
        case .gym: GymTile(look: look, seen: seen)
        case .meds: MedsTile(look: look, seen: seen)
        case .medCabinet: CabinetTile(look: look, seen: seen, kind: .medical)
        case .homeCabinet: CabinetTile(look: look, seen: seen, kind: .home)
        case .dues: DuesTile(look: look, seen: seen)
        case .habits: HabitsTile(look: look, seen: seen)
        case .countdowns: CountdownsTile(look: look, seen: seen)
        case .emergency: EmergencyTile(look: look)
        case .goals: GoalsTile(look: look, seen: seen)
        case .air: look(air)
        case .vault: look("Encrypted · Face ID")
        case .health: HealthTile(look: look)
        case .body: BodyTile(look: look)
        case .meals: MealsTile(look: look, seen: seen)
        case .week: WeekTile(look: look, seen: seen)
        case .magazine: MagazineTile(look: look, seen: seen)
        case .follow: FollowTile(look: look, seen: seen)
        case .recipes: RecipesTile(look: look)
        }
    }

    private var air: TileStatus {
        guard let r = AirService.cached() else { return "Air quality & weather" }
        let aqi = r.aqi.map { "AQI \($0)" } ?? "AQI —"
        // Old numbers say so instead of passing for the air outside now.
        if Date.now.timeIntervalSince(r.fetchedAt) > 6 * 3600 {
            return "\(aqi), \(r.fetchedAt.formatted(.relative(presentation: .numeric, unitsStyle: .narrow)))"
        }
        return "\(aqi) · \(Int(safe: r.temperature.rounded()))°"
    }
}

private struct GymTile: View {
    let look: HomeTile.Look
    let seen: Date
    @Query private var recent: [WorkoutSession]
    @Query(HomeReads.openWorkout) private var open: [WorkoutSession]
    @Query(HomeReads.lastPlannedWorkout) private var planned: [WorkoutSession]
    @Query(sort: \WorkoutDay.order) private var days: [WorkoutDay]
    @Query private var weeks: [GymWeekRecord]

    init(look: HomeTile.Look, seen: Date) {
        self.look = look
        self.seen = seen
        _recent = Query(HomeReads.workouts(from: HomeReads.gymFrom(seen)))
    }

    var body: some View {
        look(HomeStatus.gym(open: open.contains(where: \.isOpen), history: .recent(recent, planned: planned, effect: .of(weeks)), plan: days.map(\.program)))
    }
}

private struct MedsTile: View {
    let look: HomeTile.Look
    let seen: Date
    @Query private var meds: [Medication]
    @Query private var logs: [DoseLog]
    @Query private var undos: [DoseUndo]

    init(look: HomeTile.Look, seen: Date) {
        self.look = look
        self.seen = seen
        let from = HomeReads.dosesFrom(seen)
        _logs = Query(HomeReads.doses(from: from))
        _undos = Query(HomeReads.doseUndos(from: from))
    }

    var body: some View { look(HomeStatus.meds(meds, logs: logs, undos: undos)) }
}

private struct CabinetTile: View {
    let look: HomeTile.Look
    let seen: Date
    @Query private var items: [CabinetItem]

    init(look: HomeTile.Look, seen: Date, kind: CabinetKind) {
        self.look = look
        self.seen = seen
        let raw = kind.rawValue
        _items = Query(filter: #Predicate<CabinetItem> { $0.kindRaw == raw })
    }

    var body: some View { look(status) }

    private var status: TileStatus {
        if items.isEmpty { return "Nothing added yet" }
        let expired = items.filter { ExpiryStatus.of($0.expiry) == .expired }.count
        let low = items.filter { CabinetLogic.isLow(quantity: $0.quantity, lowAt: $0.lowAt) }.count
        if expired > 0 { return .urgent("\(expired) expired") }
        if low > 0 { return .urgent("\(low) running low") }
        return "\(items.count) item\(items.count == 1 ? "" : "s")"
    }
}

private struct DuesTile: View {
    let look: HomeTile.Look
    let seen: Date
    @Query private var dues: [DueItem]

    var body: some View { look(status) }

    private var status: TileStatus {
        if dues.isEmpty { return "Add card bills & renewals" }
        // What pays itself needs nothing from you, so it doesn't call for attention here.
        let statuses = dues.filter { $0.kind != .warranty && !$0.autoPays }.map { $0.current().status }
        let overdue = statuses.filter { if case .overdue = $0 { return true }; return false }.count
        let soon = statuses.filter { if case .dueSoon = $0 { return true }; return $0 == .dueToday }.count
        if overdue > 0 { return .urgent("\(overdue) overdue") }
        if soon > 0 { return .urgent("\(soon) due this week") }
        let renewing = dues.filter { $0.autoPays && $0.kind != .warranty }.filter {
            switch $0.current().status { case .dueToday, .dueSoon: true; default: false }
        }.count
        if renewing > 0 { return "\(renewing) renew\(renewing == 1 ? "s" : "") this week" }
        return "All clear this week"
    }
}

private struct HabitsTile: View {
    let look: HomeTile.Look
    let seen: Date
    @Query private var habits: [Habit]
    @Query private var checks: [HabitCheck]
    @Query private var undos: [HabitUndo]

    init(look: HomeTile.Look, seen: Date) {
        self.look = look
        self.seen = seen
        let today = Calendar.current.startOfDay(for: seen)
        _checks = Query(HomeReads.checks(on: today))
        _undos = Query(HomeReads.habitUndos(on: today))
    }

    var body: some View { look(HomeStatus.habits(habits, checks: checks, undos: undos)) }
}

private struct CountdownsTile: View {
    let look: HomeTile.Look
    let seen: Date
    @Query(sort: \Countdown.date) private var countdowns: [Countdown]

    var body: some View { look(status) }

    private var status: TileStatus {
        if let next = countdowns.first(where: { !$0.since && CountdownLogic.days(to: $0.day) >= 0 }) {
            let d = CountdownLogic.days(to: next.day)
            return d == 0 ? "\(next.title) is today" : "\(next.title) in \(d) day\(d == 1 ? "" : "s")"
        }
        return countdowns.isEmpty ? "Add something to look forward to" : "\(countdowns.count) tracked"
    }
}

private struct MagazineTile: View {
    let look: HomeTile.Look
    let seen: Date
    @ObservedObject private var store = MagazineStore.shared

    var body: some View {
        look(TileStatus(stringLiteral: MagazineShelf.status(store.issues, now: seen)))
            .task(id: seen) { await store.refreshIfOld() }
    }
}

private struct FollowTile: View {
    let look: HomeTile.Look
    let seen: Date
    @ObservedObject private var store = FollowStore.shared

    var body: some View {
        look(TileStatus(stringLiteral: FollowLogic.status(store.subjects)))
            .task(id: seen) { await store.refreshIfOld() }
    }
}

private struct EmergencyTile: View {
    let look: HomeTile.Look
    @Query private var cards: [EmergencyInfo]

    var body: some View { look(status) }

    private var status: TileStatus {
        guard let e = EmergencyInfo.merged(cards), !e.isEmpty else { return "Set up your card" }
        return e.bloodGroup.isEmpty ? "Ready to show" : "Blood group \(e.bloodGroup)"
    }
}

private struct GoalsTile: View {
    let look: HomeTile.Look
    let seen: Date
    @Query private var goals: [Goal]

    var body: some View { Reached(look: look, seen: seen, goals: goals) }

    private struct Reached: View {
        let look: HomeTile.Look
        let seen: Date
        let goals: [Goal]
        @Query private var sets: [LoggedSet]
        @Query private var sessions: [WorkoutSession]
        @Query private var habits: [Habit]
        @Query private var checks: [HabitCheck]
        @Query private var undos: [HabitUndo]
        @Query private var readings: [BodyReading]

        init(look: HomeTile.Look, seen: Date, goals: [Goal]) {
            self.look = look
            self.seen = seen
            self.goals = goals
            let reads = HomeReads.Goals(goals)
            _sets = Query(reads.sets)
            _sessions = Query(reads.sessions)
            _checks = Query(reads.checks)
            _undos = Query(reads.undos)
            _readings = Query(reads.body)
        }

        var body: some View {
            look(HomeStatus.goals(goals, progress: GoalProgress(sets: sets, sessions: sessions, habits: habits, checks: HabitCheck.standing(checks, undos), body: readings)))
        }
    }
}

private struct HealthTile: View {
    let look: HomeTile.Look
    /// All of them: a test's latest result can be from years ago.
    @Query(sort: \LabResult.date, order: .reverse) private var results: [LabResult]

    var body: some View { look(status) }

    private var status: TileStatus {
        guard let last = results.first else { return "Scan a lab report" }
        let latestByKey = Dictionary(results.map { ($0.key.lowercased(), $0) }, uniquingKeysWith: { a, b in a.date >= b.date ? a : b })
        let out = latestByKey.values.filter { $0.flag == .high || $0.flag == .low }.count
        let when = last.date.formatted(.dateTime.month(.abbreviated).year())
        return out > 0 ? "\(out) outside range · \(when)" : "All in range · \(when)"
    }
}

private struct BodyTile: View {
    let look: HomeTile.Look
    @Query(HomeReads.lastReading) private var last: [BodyReading]

    var body: some View { look(HomeStatus.body(last.first)) }
}

private struct MealsTile: View {
    let look: HomeTile.Look
    let seen: Date
    @Query private var today: [Meal]
    @Query(HomeReads.lastMeal) private var last: [Meal]

    init(look: HomeTile.Look, seen: Date) {
        self.look = look
        self.seen = seen
        _today = Query(HomeReads.meals(on: Calendar.current.startOfDay(for: seen)))
    }

    var body: some View { look(HomeStatus.meals(today: today, last: last.first)) }
}

private struct WeekTile: View {
    let look: HomeTile.Look
    let seen: Date
    @Query(HomeReads.newest(SortDescriptor(\WorkoutSession.startedAt))) private var sessions: [WorkoutSession]
    @Query(HomeReads.lastMeal) private var meals: [Meal]
    @Query(HomeReads.lastReading) private var readings: [BodyReading]
    @Query(HomeReads.newest(SortDescriptor(\Medication.createdAt))) private var meds: [Medication]
    @Query(HomeReads.newest(SortDescriptor(\Habit.createdAt))) private var habits: [Habit]

    var body: some View { look(status) }

    private var status: TileStatus {
        if sessions.isEmpty, meals.isEmpty, readings.isEmpty, meds.isEmpty, habits.isEmpty { return "Once a week, on Sunday" }
        let last = WeekLogic.reported(.now)
        return WeekNotifier.seen == WeekClock.key(last) ? "Seen: \(WeekLogic.span(last))" : "Your week is ready"
    }
}

private struct RecipesTile: View {
    let look: HomeTile.Look
    @Query private var recipes: [Recipe]

    var body: some View {
        look(recipes.isEmpty ? "Save from a link or photo" : "\(recipes.count) recipe\(recipes.count == 1 ? "" : "s")")
    }
}
