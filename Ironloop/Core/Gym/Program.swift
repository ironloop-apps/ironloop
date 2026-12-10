import Foundation

/// A fixed workout day inside a program.
struct ProgramDay: Identifiable, Hashable {
    struct Slot: Identifiable, Hashable {
        let exerciseID: String
        let prescription: Prescription
        var id: String { exerciseID }
    }

    let id: String
    let title: String
    let slots: [Slot]
}

/// Beginner full-body program, three days a week, alternating A and B.
enum BeginnerProgram {
    static let name = "Beginner full body"
    static let restSeconds = 90

    static let dayA = ProgramDay(id: "A", title: "Full body A", slots: [
        .init(exerciseID: "goblet-squat", prescription: .init(sets: 3, low: 8, high: 12)),
        .init(exerciseID: "db-bench-press", prescription: .init(sets: 3, low: 8, high: 12)),
        .init(exerciseID: "lat-pulldown", prescription: .init(sets: 3, low: 10, high: 12)),
        .init(exerciseID: "db-romanian-deadlift", prescription: .init(sets: 3, low: 8, high: 12)),
        .init(exerciseID: "plank", prescription: .init(sets: 3, low: 30, high: 45)),
    ])

    static let dayB = ProgramDay(id: "B", title: "Full body B", slots: [
        .init(exerciseID: "leg-press", prescription: .init(sets: 3, low: 10, high: 12)),
        .init(exerciseID: "seated-cable-row", prescription: .init(sets: 3, low: 10, high: 12)),
        .init(exerciseID: "db-shoulder-press", prescription: .init(sets: 3, low: 8, high: 12)),
        .init(exerciseID: "glute-bridge", prescription: .init(sets: 3, low: 10, high: 15)),
        .init(exerciseID: "dead-bug", prescription: .init(sets: 3, low: 8, high: 12)),
    ])

    static let days = [dayA, dayB]

    /// The day after the last completed one; A when nothing has been done.
    static func nextDay(afterLast lastID: String?) -> ProgramDay {
        lastID == "A" ? dayB : dayA
    }
}
