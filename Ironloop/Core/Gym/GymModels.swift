import Foundation
import SwiftData

/// One gym visit.
@Model
final class WorkoutSession {
    var id: UUID = UUID()
    var startedAt: Date = Date()
    var finishedAt: Date?
    /// ProgramDay id ("A"/"B").
    var dayID: String = "A"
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

    var lastDayID: String? { sessions.first?.dayID }

    /// Completed sets of an exercise from each finished session, newest session first.
    func history(of exerciseID: String) -> [(date: Date, sets: [SetResult])] {
        sessions.compactMap { s in
            let done = s.sets(for: exerciseID).filter(\.done).map(\.result)
            return done.isEmpty ? nil : (s.startedAt, done)
        }
    }

    func target(for slot: ProgramDay.Slot) -> Target {
        let h = history(of: slot.exerciseID)
        let increment = ExerciseLibrary.exercise(slot.exerciseID)?.increment ?? 2.5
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
