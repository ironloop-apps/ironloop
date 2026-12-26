import SwiftData
import XCTest
@testable import Ironloop

/// Home reads only a little of each module. Every tile has to say the same as if it had read it all.
/// Needs the real models, so it runs in the iOS test target only.
@MainActor
final class HomeStatusTests: XCTestCase {
    private var keep: ModelContainer?
    private let cal = Calendar.current
    private let now = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: .now)!

    private func makeContext() throws -> ModelContext {
        let schema = Schema(AppStore.models)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        keep = container
        return container.mainContext
    }

    private func ago(_ days: Int, _ hour: Int = 9) -> Date {
        cal.date(bySettingHour: hour, minute: 0, second: 0, of: cal.date(byAdding: .day, value: -days, to: now)!)!
    }

    private let plan = [
        ProgramDay(id: "A", title: "Legs", slots: [.init(exerciseID: "goblet-squat", prescription: .init(sets: 3, low: 8, high: 12), restSeconds: 90)]),
        ProgramDay(id: "B", title: "Push", slots: [.init(exerciseID: "db-bench-press", prescription: .init(sets: 3, low: 8, high: 12), restSeconds: 90)]),
        ProgramDay(id: "C", title: "Pull", slots: [.init(exerciseID: "lat-pulldown", prescription: .init(sets: 3, low: 8, high: 12), restSeconds: 90)]),
    ]

    @discardableResult
    private func workout(_ day: String, _ days: Int, _ exercise: String?, _ kg: Double = 10, finished: Bool = true, in c: ModelContext) -> WorkoutSession {
        let s = WorkoutSession(dayID: day, startedAt: ago(days))
        if finished { s.finishedAt = ago(days, 10) }
        c.insert(s)
        if let exercise {
            let set = LoggedSet(exerciseID: exercise, index: 0, weight: kg, reps: 10)
            set.done = true
            c.insert(set)
            set.session = s
            if !s.sets.contains(where: { $0.id == set.id }) { s.sets.append(set) }
        }
        return s
    }

    private func all<T: PersistentModel>(_ c: ModelContext, _ d: FetchDescriptor<T> = FetchDescriptor()) throws -> [T] { try c.fetch(d) }

    private func gym(_ c: ModelContext) throws -> (home: TileStatus, full: TileStatus, pick: GymCoach.DayPick?, fullPick: GymCoach.DayPick?) {
        try c.save()
        let sessions: [WorkoutSession] = try all(c)
        let recent = GymHistory.recent(try all(c, HomeReads.workouts(from: HomeReads.gymFrom(now))), planned: try all(c, HomeReads.lastPlannedWorkout), effect: WeekEffect())
        let full = GymHistory(sessions)
        return (HomeStatus.gym(open: try !all(c, HomeReads.openWorkout).isEmpty, history: recent, plan: plan, now: now),
                HomeStatus.gym(open: sessions.contains { !$0.isFinished }, history: full, plan: plan, now: now),
                GymHistory.today(plan, effect: WeekEffect(), context: c, now: now), full.pickDay(plan, now: now))
    }

    func testTheGymTileAfterLongAndShortBreaks() throws {
        for (name, log) in [
            ("nothing yet", []),
            ("a year ago", [("A", 400, "goblet-squat"), ("B", 380, "db-bench-press")]),
            ("only a free one since", [("B", 200, "db-bench-press"), ("free", 60, "goblet-squat"), ("free", 3, "goblet-squat")]),
            ("one muscle stale", [("C", 90, "lat-pulldown"), ("A", 4, "goblet-squat"), ("B", 2, "db-bench-press")]),
            ("one never done", [("A", 4, "goblet-squat"), ("B", 2, "db-bench-press")]),
            ("at the edge", [("C", 30, "lat-pulldown"), ("A", 31, "goblet-squat"), ("B", 36, "db-bench-press")]),
        ] as [(String, [(String, Int, String)])] {
            let c = try makeContext()
            for (day, days, exercise) in log { workout(day == "free" ? GymPlan.freeDayID : day, days, exercise, in: c) }
            let r = try gym(c)
            XCTAssertEqual(r.home, r.full, name)
            XCTAssertEqual(r.pick, r.fullPick, "the widget, with its reason: \(name)")
        }
        let c = try makeContext()
        workout("A", 50, "goblet-squat", finished: false, in: c)
        XCTAssertEqual(try gym(c).home, .urgent("Workout in progress"), "left open for weeks")
    }

    func testMedsAndHabits() throws {
        let c = try makeContext()
        let med = Medication(name: "A", times: [9 * 60, 11 * 60 + 45])
        med.startDate = ago(100)
        med.createdAt = med.startDate
        c.insert(med)
        let habit = Habit(name: "Walk")
        habit.createdAt = ago(100)
        c.insert(habit)
        let today = cal.startOfDay(for: now)
        for n in 1..<60 {
            c.insert(DoseLog(medicationID: med.id, scheduledFor: ago(n), takenAt: ago(n)))
            c.insert(HabitCheck(habitID: habit.id, day: cal.startOfDay(for: ago(n))))
        }
        func same(_ expected: TileStatus, _ habits: TileStatus, _ line: UInt = #line) throws {
            try c.save()
            let from = HomeReads.dosesFrom(now)
            XCTAssertEqual(HomeStatus.meds([med], logs: try all(c, HomeReads.doses(from: from)), undos: try all(c, HomeReads.doseUndos(from: from)), now: now), expected, line: line)
            XCTAssertEqual(HomeStatus.meds([med], logs: try all(c), undos: try all(c), now: now), expected, line: line)
            XCTAssertEqual(HomeStatus.habits([habit], checks: try all(c, HomeReads.checks(on: today)), undos: try all(c, HomeReads.habitUndos(on: today)), now: now), habits, line: line)
            XCTAssertEqual(HomeStatus.habits([habit], checks: try all(c), undos: try all(c), now: now), habits, line: line)
        }
        try same(.urgent("1 due now · 1 missed"), "0 of 1 done today")
        for t in med.schedule.doses(on: now) { c.insert(DoseLog(medicationID: med.id, scheduledFor: t, takenAt: t, loggedAt: t)) }
        c.insert(HabitCheck(habitID: habit.id, day: today, tickedAt: ago(0)))
        try same("2 of 2 taken today", "All done today")
        // Undone since: the undo has to be read as well.
        c.insert(DoseUndo(medicationID: med.id, scheduledFor: med.schedule.doses(on: now)[1], at: now))
        c.insert(HabitUndo(habitID: habit.id, day: today, at: now))
        try same(.urgent("1 dose due now"), "0 of 1 done today")
    }

    func testGoalsHangOnOldThings() throws {
        let c = try makeContext()
        func goal(_ kind: GoalKind, _ target: Double, _ ref: String = "", days: Int = 300) -> Goal {
            let g = Goal(title: kind.rawValue, kind: kind, target: target)
            g.ref = ref
            g.createdAt = ago(days)
            c.insert(g)
            return g
        }
        let habit = Habit(name: "Walk")
        habit.createdAt = ago(300)
        c.insert(habit)
        let other = Habit(name: "Read")
        c.insert(other)
        for n in 0..<120 {
            c.insert(HabitCheck(habitID: habit.id, day: cal.startOfDay(for: ago(n))))
            c.insert(HabitCheck(habitID: other.id, day: cal.startOfDay(for: ago(n))))
        }
        workout("A", 250, "goblet-squat", 40, in: c)
        workout("A", 2, "goblet-squat", 20, in: c)
        workout("B", 1, "db-bench-press", 20, in: c)
        workout("B", 1, "lat-pulldown", 90, finished: false, in: c)
        c.insert(BodyReading(kind: .weight, value: 80, date: ago(200)))
        c.insert(BodyReading(kind: .weight, value: 74, date: ago(100)))
        c.insert(BodyReading(kind: .pulse, value: 60, date: ago(1)))

        func same(_ goals: [Goal], done: Int, _ line: UInt = #line) throws {
            try c.save()
            let r = HomeReads.Goals(goals), habits: [Habit] = try all(c)
            let few = GoalProgress(sets: try all(c, r.sets), sessions: try all(c, r.sessions), habits: habits,
                                   checks: HabitCheck.standing(try all(c, r.checks), try all(c, r.undos)), body: try all(c, r.body))
            let full = GoalProgress(sessions: try all(c), habits: habits, checks: HabitCheck.standing(try all(c), try all(c)), body: try all(c))
            XCTAssertEqual(HomeStatus.goals(goals, progress: few), HomeStatus.goals(goals, progress: full), line: line)
            XCTAssertEqual(goals.filter { few.fraction($0) >= 1 }.count, done, line: line)
        }
        let heavy = goal(.lift, 40, "goblet-squat"), light = goal(.lift, 25, "db-bench-press")
        try same([heavy], done: 1)
        try same([light], done: 0)
        try same([goal(.lift, 80, "lat-pulldown")], done: 0)
        try same([goal(.workouts, 3)], done: 1)
        try same([goal(.workouts, 3, days: 30), heavy], done: 1)
        try same([goal(.streak, 120, habit.id.uuidString), goal(.streak, 121, habit.id.uuidString)], done: 1)
        try same([goal(.weight, 74)], done: 1)
        try same([goal(.weight, 70), goal(.manual, 5), heavy, light], done: 1)
        try same([], done: 0)
    }

    func testMealsAndReadings() throws {
        let c = try makeContext()
        func meals() throws -> TileStatus {
            try c.save()
            let day = cal.startOfDay(for: now), every: [Meal] = try all(c, FetchDescriptor(sortBy: [SortDescriptor(\Meal.date, order: .reverse)]))
            let few = HomeStatus.meals(today: try all(c, HomeReads.meals(on: day)), last: try all(c, HomeReads.lastMeal).first, now: now)
            XCTAssertEqual(few, HomeStatus.meals(today: every.filter { cal.isDate($0.date, inSameDayAs: now) }, last: every.first, now: now))
            return few
        }
        XCTAssertEqual(try meals(), "Log what you eat")
        XCTAssertEqual(HomeStatus.body(try all(c, HomeReads.lastReading).first), "Weight, BP, sugar")
        c.insert(Meal(title: "Dal", slot: .lunch, date: ago(200, 13)))
        XCTAssertEqual(try meals(), "Nothing logged today")
        c.insert(Meal(title: "Pasta", slot: .dinner, date: ago(-1, 20), eaten: false))
        XCTAssertEqual(try meals(), "Nothing logged today")
        c.insert(Meal(title: "Poha", slot: .breakfast, date: ago(0, 8)))
        XCTAssertEqual(try meals(), "1 meal today")
        c.insert(BodyReading(kind: .weight, value: 74, date: ago(100)))
        c.insert(BodyReading(kind: .weight, value: 80, date: ago(200)))
        XCTAssertTrue(HomeStatus.body(try all(c, HomeReads.lastReading).first).text.contains("74"))
    }
}
