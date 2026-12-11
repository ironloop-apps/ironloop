import Foundation

/// A workout day as plain values, used by planning logic and the workout screen.
struct ProgramDay: Identifiable, Hashable {
    struct Slot: Identifiable, Hashable {
        let exerciseID: String
        let prescription: Prescription
        var restSeconds: Int = GymPlan.defaultRest
        var id: String { exerciseID }
    }

    let id: String
    let title: String
    let slots: [Slot]
}

/// The starting plan offered on first launch: three days a week, alternating A and B.
/// After that it is yours to change.
enum BeginnerProgram {
    static let name = "Beginner full body"

    static let dayA = ProgramDay(id: "A", title: "Full body A", slots: [
        .init(exerciseID: "goblet-squat", prescription: .init(sets: 3, low: 8, high: 12), restSeconds: 120),
        .init(exerciseID: "db-bench-press", prescription: .init(sets: 3, low: 8, high: 12), restSeconds: 120),
        .init(exerciseID: "lat-pulldown", prescription: .init(sets: 3, low: 10, high: 12)),
        .init(exerciseID: "db-romanian-deadlift", prescription: .init(sets: 3, low: 8, high: 12), restSeconds: 120),
        .init(exerciseID: "plank", prescription: .init(sets: 3, low: 30, high: 45), restSeconds: 60),
    ])

    static let dayB = ProgramDay(id: "B", title: "Full body B", slots: [
        .init(exerciseID: "leg-press", prescription: .init(sets: 3, low: 10, high: 12), restSeconds: 120),
        .init(exerciseID: "seated-cable-row", prescription: .init(sets: 3, low: 10, high: 12)),
        .init(exerciseID: "db-shoulder-press", prescription: .init(sets: 3, low: 8, high: 12)),
        .init(exerciseID: "glute-bridge", prescription: .init(sets: 3, low: 10, high: 15)),
        .init(exerciseID: "dead-bug", prescription: .init(sets: 3, low: 8, high: 12), restSeconds: 60),
    ])

    static let days = [dayA, dayB]
}

enum GymPlan {
    static let defaultRest = 90
    /// Day id used for workouts started without a plan day.
    static let freeDayID = "free"

    /// The day after the last one done, wrapping around. First day when nothing matches.
    static func nextDay(_ days: [ProgramDay], afterLast lastID: String?) -> ProgramDay? {
        guard !days.isEmpty else { return nil }
        guard let lastID, let i = days.firstIndex(where: { $0.id == lastID }) else { return days[0] }
        return days[(i + 1) % days.count]
    }

    /// Rough length: about 40 s per set plus the rest after it, plus 5 minutes to set up.
    static func estimatedMinutes(_ day: ProgramDay) -> Int {
        let seconds = day.slots.reduce(300) { $0 + $1.prescription.sets * (40 + $1.restSeconds) }
        return max(10, Int((Double(seconds) / 60 / 5).rounded()) * 5)
    }
}
