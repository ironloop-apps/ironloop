import Foundation

/// One exercise in the bundled library, including its form guide.
struct Exercise: Codable, Identifiable, Hashable {
    enum Category: String, Codable, CaseIterable {
        case legs, push, pull, core

        var title: String {
            switch self {
            case .legs: "Legs"
            case .push: "Push"
            case .pull: "Pull"
            case .core: "Core"
            }
        }
    }

    enum Measure: String, Codable {
        /// Logged as weight x reps.
        case weightReps
        /// Logged as reps only (bodyweight).
        case reps
        /// Logged as seconds held.
        case seconds
    }

    let id: String
    let name: String
    let category: Category
    let equipment: String
    let measure: Measure
    let primaryMuscles: [String]
    let secondaryMuscles: [String]
    let setup: [String]
    let cues: [String]
    let mistakes: [String]
    let safety: String?
    let easier: String?
    let harder: String?
    /// Smallest sensible weight jump in kg for this exercise.
    let increment: Double
}

enum ExerciseLibrary {
    static let all: [Exercise] = load()

    static func exercise(_ id: String) -> Exercise? { byID[id] }

    private static let byID: [String: Exercise] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    private static func load() -> [Exercise] {
        guard let url = Bundle.main.url(forResource: "exercises", withExtension: "json") ?? Bundle(for: Token.self).url(forResource: "exercises", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([Exercise].self, from: data)
        else { return [] }
        return list
    }

    private final class Token {}
}
