import Foundation
import SwiftData

/// One gym visit.
@Model
final class WorkoutSession {
    var id: UUID = UUID()
    var startedAt: Date = Date()
    var finishedAt: Date?
    /// Plan day id, or `GymPlan.freeDayID` for a workout started without one.
    var dayID: String = "A"
    /// Day name when the workout started, so history reads right after the plan changes.
    var title: String = ""
    /// Exercise ids in the order shown; exercises can be added or removed mid-workout.
    var order: [String] = []
    @Relationship(deleteRule: .cascade, inverse: \LoggedSet.session)
    var sets: [LoggedSet] = []

    init(dayID: String, startedAt: Date = .now) {
        self.dayID = dayID
        self.startedAt = startedAt
    }

    var isFinished: Bool { finishedAt != nil }

    func sets(for exerciseID: String) -> [LoggedSet] {
        sets.filter { $0.exerciseID == exerciseID }.sorted { $0.index < $1.index }
    }

    /// Exercises in workout order: the saved order, then any others that have sets.
    var exerciseIDs: [String] {
        var ids = order
        for set in sets.sorted(by: { $0.index < $1.index }) where !ids.contains(set.exerciseID) {
            ids.append(set.exerciseID)
        }
        return ids
    }
}

/// One set inside a session.
@Model
final class LoggedSet {
    var id: UUID = UUID()
    var exerciseID: String = ""
    var index: Int = 0
    var weight: Double = 0
    /// Reps, or seconds for timed exercises.
    var reps: Int = 0
    var done: Bool = false
    var loggedAt: Date?
    var session: WorkoutSession?

    init(exerciseID: String, index: Int, weight: Double, reps: Int) {
        self.exerciseID = exerciseID
        self.index = index
        self.weight = weight
        self.reps = reps
    }

    var result: SetResult { SetResult(weight: weight, reps: reps) }
}

/// Queries over finished sessions used by planning and progress screens.
struct GymHistory {
    /// Finished sessions, newest first.
    let sessions: [WorkoutSession]

    init(_ sessions: [WorkoutSession]) {
        self.sessions = sessions.filter(\.isFinished).sorted { $0.startedAt > $1.startedAt }
    }

    /// The last plan day done; workouts started without a day don't move the rotation.
    var lastDayID: String? { sessions.first { $0.dayID != GymPlan.freeDayID }?.dayID }

    /// Completed sets of an exercise from each finished session, newest session first.
    func history(of exerciseID: String) -> [(date: Date, sets: [SetResult])] {
        sessions.compactMap { s in
            let done = s.sets(for: exerciseID).filter(\.done).map(\.result)
            return done.isEmpty ? nil : (s.startedAt, done)
        }
    }

    func target(for slot: ProgramDay.Slot) -> Target {
        let h = history(of: slot.exerciseID)
        let increment = ExerciseLibrary.increment(for: slot.exerciseID)
        let previousMissed = h.count > 1 && Progression.missed(h[1].sets, slot.prescription)
        return Progression.next(for: slot.prescription, increment: increment, last: h.first?.sets ?? [], previousMissed: previousMissed)
    }

    /// Best estimated 1RM per session date, oldest first, for charts.
    func oneRepMaxSeries(of exerciseID: String) -> [(date: Date, value: Double)] {
        history(of: exerciseID).reversed().compactMap { entry in
            let best = entry.sets.compactMap { Progression.estimatedOneRepMax(weight: $0.weight, reps: $0.reps) }.max()
            return best.map { (entry.date, $0) }
        }
    }

    /// Heaviest weight ever completed for an exercise.
    func bestWeight(of exerciseID: String) -> Double? {
        history(of: exerciseID).flatMap(\.sets).map(\.weight).max()
    }
}

/// A day in your plan. The order of days is the rotation.
@Model
final class WorkoutDay {
    var id: String = UUID().uuidString
    var name: String = ""
    var order: Int = 0
    @Relationship(deleteRule: .cascade, inverse: \DaySlot.day)
    var slots: [DaySlot] = []

    init(id: String = UUID().uuidString, name: String, order: Int) {
        self.id = id
        self.name = name
        self.order = order
    }

    var sortedSlots: [DaySlot] { slots.sorted { $0.order < $1.order } }

    var program: ProgramDay {
        ProgramDay(id: id, title: name, slots: sortedSlots.map(\.programSlot))
    }
}

/// One exercise in a plan day, with its sets, rep range and rest.
@Model
final class DaySlot {
    var exerciseID: String = ""
    var order: Int = 0
    var sets: Int = 3
    var low: Int = 8
    var high: Int = 12
    var restSeconds: Int = 90
    var day: WorkoutDay?

    init(exerciseID: String, order: Int, prescription: Prescription, restSeconds: Int) {
        self.exerciseID = exerciseID
        self.order = order
        self.sets = prescription.sets
        self.low = prescription.low
        self.high = prescription.high
        self.restSeconds = restSeconds
    }

    var prescription: Prescription { Prescription(sets: max(1, sets), low: min(low, high), high: max(low, high)) }

    var programSlot: ProgramDay.Slot {
        ProgramDay.Slot(exerciseID: exerciseID, prescription: prescription, restSeconds: restSeconds)
    }
}

/// An exercise you added yourself.
@Model
final class CustomExercise {
    var id: String = ExerciseLibrary.customPrefix + UUID().uuidString
    var name: String = ""
    var categoryRaw: String = Exercise.Category.other.rawValue
    var measureRaw: String = Exercise.Measure.weightReps.rawValue
    var equipment: String = ""
    var notes: String = ""
    @Attribute(.externalStorage) var photo: Data?
    var createdAt: Date = Date()

    init(name: String) {
        self.name = name
    }

    var category: Exercise.Category {
        get { Exercise.Category(rawValue: categoryRaw) ?? .other }
        set { categoryRaw = newValue.rawValue }
    }

    var measure: Exercise.Measure {
        get { Exercise.Measure(rawValue: measureRaw) ?? .weightReps }
        set { measureRaw = newValue.rawValue }
    }

    var exercise: Exercise {
        let lines = notes.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return Exercise(id: id, name: name.isEmpty ? "Untitled" : name, category: category, equipment: equipment,
                        measure: measure, instructions: lines)
    }
}

/// Your settings for any exercise (for now, the weight step).
@Model
final class ExercisePreference {
    var exerciseID: String = ""
    var increment: Double = 0

    init(exerciseID: String, increment: Double) {
        self.exerciseID = exerciseID
        self.increment = increment
    }
}

enum GymSeed {
    private static let flag = "gym.planSeeded"

    /// Writes the beginner plan once, so the first launch has a plan you can then change.
    /// Deleting every day later doesn't bring it back.
    @MainActor
    static func seedPlanIfNeeded(_ context: ModelContext, force: Bool = false) {
        if !force, UserDefaults.standard.bool(forKey: flag) { return }
        let existing = (try? context.fetchCount(FetchDescriptor<WorkoutDay>())) ?? 0
        if existing == 0 { addBeginnerPlan(context) }
        if !force { UserDefaults.standard.set(true, forKey: flag) }
    }

    @MainActor
    static func addBeginnerPlan(_ context: ModelContext) {
        let start = ((try? context.fetch(FetchDescriptor<WorkoutDay>()))?.map(\.order).max() ?? -1) + 1
        let taken = Set(((try? context.fetch(FetchDescriptor<WorkoutDay>())) ?? []).map(\.id))
        for (i, template) in BeginnerProgram.days.enumerated() {
            // Keep ids "A"/"B" the first time so earlier workouts still line up with their day.
            let day = WorkoutDay(id: taken.contains(template.id) ? UUID().uuidString : template.id, name: template.title, order: start + i)
            context.insert(day)
            for (j, slot) in template.slots.enumerated() {
                day.slots.append(DaySlot(exerciseID: slot.exerciseID, order: j, prescription: slot.prescription, restSeconds: slot.restSeconds))
            }
        }
        try? context.save()
    }
}

/// Workouts left open by mistake close themselves, so the Gym screen never stays stuck "in progress".
enum StaleWorkout: Equatable {
    case keep
    /// Save it as finished at the last ticked set.
    case finish(at: Date)
    /// Nothing was ticked: drop it.
    case discard

    static let idle: TimeInterval = 4 * 3600

    static func decide(startedAt: Date, doneAt: [Date], now: Date) -> StaleWorkout {
        let last = doneAt.max()
        guard now.timeIntervalSince(last ?? startedAt) > idle else { return .keep }
        guard let last else { return .discard }
        return .finish(at: last)
    }

    @MainActor
    static func tidy(context: ModelContext, now: Date = .now) {
        let open = (try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.finishedAt == nil }))) ?? []
        var changed = false
        for session in open {
            let done = session.sets.filter(\.done)
            switch decide(startedAt: session.startedAt, doneAt: done.map { $0.loggedAt ?? session.startedAt }, now: now) {
            case .keep: continue
            case .discard: context.delete(session)
            case .finish(let at):
                for set in session.sets where !set.done { context.delete(set) }
                session.finishedAt = at
            }
            changed = true
        }
        if changed { try? context.save() }
    }
}

/// Changing one set's weight or reps carries to the sets after it that still had the old
/// value and aren't done yet, the way set 1 at 52.5 kg usually means sets 2 and 3 too.
enum SetCarry {
    struct Row: Equatable {
        let index: Int
        let done: Bool
        let value: Double
    }

    /// Indices of the rows that should take the new value.
    static func followers(after index: Int, old: Double, in rows: [Row]) -> [Int] {
        rows.filter { $0.index > index && !$0.done && $0.value == old }.map(\.index)
    }
}
