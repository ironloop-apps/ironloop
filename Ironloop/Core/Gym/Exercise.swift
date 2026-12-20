import Foundation

/// One exercise: a guided one (full form guide, bundled photos), one from the open exercise
/// database (instructions, photos fetched on demand), or one you added yourself.
struct Exercise: Codable, Identifiable, Hashable {
    enum Category: String, Codable, CaseIterable, Identifiable {
        case chest, back, shoulders, arms, legs, core, cardio, mobility, other

        var id: String { rawValue }

        var title: String {
            switch self {
            case .chest: "Chest"
            case .back: "Back"
            case .shoulders: "Shoulders"
            case .arms: "Arms"
            case .legs: "Legs"
            case .core: "Core"
            case .cardio: "Cardio"
            case .mobility: "Stretching"
            case .other: "Other"
            }
        }

        var symbol: String {
            switch self {
            case .legs: "figure.strengthtraining.functional"
            case .chest, .shoulders: "figure.strengthtraining.traditional"
            case .back: "figure.rower"
            case .arms: "dumbbell.fill"
            case .core: "figure.core.training"
            case .cardio: "figure.run"
            case .mobility: "figure.flexibility"
            case .other: "figure.mixed.cardio"
            }
        }
    }

    enum Measure: String, Codable, CaseIterable, Identifiable {
        /// Logged as weight x reps.
        case weightReps
        /// Logged as reps only (bodyweight).
        case reps
        /// Logged as seconds held.
        case seconds
        /// Logged as minutes (cardio).
        case minutes

        var id: String { rawValue }

        var title: String {
            switch self {
            case .weightReps: "Weight × reps"
            case .reps: "Reps only"
            case .seconds: "Time (seconds)"
            case .minutes: "Time (minutes)"
            }
        }

        var unit: String {
            switch self {
            case .weightReps, .reps: "reps"
            case .seconds: "sec"
            case .minutes: "min"
            }
        }

        /// How much one tap on the reps/time stepper changes.
        var step: Double { self == .seconds ? 5 : 1 }

        /// A sensible starting prescription when an exercise is added without one.
        var defaultPrescription: Prescription {
            switch self {
            case .weightReps, .reps: Prescription(sets: 3, low: 8, high: 12)
            case .seconds: Prescription(sets: 3, low: 30, high: 45)
            case .minutes: Prescription(sets: 1, low: 10, high: 20)
            }
        }
    }

    enum Source: Equatable { case guided, database, custom }

    var id: String
    var name: String
    var category: Category
    var equipment: String
    var measure: Measure
    var primaryMuscles: [String]
    var secondaryMuscles: [String]
    var setup: [String]
    var cues: [String]
    var mistakes: [String]
    var safety: String?
    var easier: String?
    var harder: String?
    /// Plain step-by-step text for database exercises, or your notes for your own.
    var instructions: [String]
    /// Photo names: bundled image names for guided exercises, paths under `photoBase` for database ones.
    var images: [String]
    var level: String?
    /// Default smallest weight jump in kg. You can change it per exercise.
    var increment: Double
    /// Other names to find it by ("pec deck" for the Butterfly machine).
    var aliases: [String] = []

    /// Guided means it has a full form guide; guided exercises promoted from the database keep
    /// their "db." id so plans and history that already used them carry over.
    var source: Source {
        if id.hasPrefix(ExerciseLibrary.customPrefix) { return .custom }
        if !cues.isEmpty { return .guided }
        if id.hasPrefix(ExerciseLibrary.databasePrefix) { return .database }
        return .guided
    }

    var hasGuide: Bool { !cues.isEmpty }

    init(id: String, name: String, category: Category, equipment: String, measure: Measure,
         primaryMuscles: [String] = [], secondaryMuscles: [String] = [], instructions: [String] = [], increment: Double = 2.5) {
        self.id = id
        self.name = name
        self.category = category
        self.equipment = equipment
        self.measure = measure
        self.primaryMuscles = primaryMuscles
        self.secondaryMuscles = secondaryMuscles
        self.setup = []
        self.cues = []
        self.mistakes = []
        self.instructions = instructions
        self.images = []
        self.increment = increment
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, category, equipment, measure, primaryMuscles, secondaryMuscles, setup, cues, mistakes
        case safety, easier, harder, instructions, images, level, increment, aliases
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        category = (try? c.decode(Category.self, forKey: .category)) ?? .other
        equipment = try c.decodeIfPresent(String.self, forKey: .equipment) ?? ""
        measure = (try? c.decode(Measure.self, forKey: .measure)) ?? .weightReps
        primaryMuscles = try c.decodeIfPresent([String].self, forKey: .primaryMuscles) ?? []
        secondaryMuscles = try c.decodeIfPresent([String].self, forKey: .secondaryMuscles) ?? []
        setup = try c.decodeIfPresent([String].self, forKey: .setup) ?? []
        cues = try c.decodeIfPresent([String].self, forKey: .cues) ?? []
        mistakes = try c.decodeIfPresent([String].self, forKey: .mistakes) ?? []
        safety = try c.decodeIfPresent(String.self, forKey: .safety)
        easier = try c.decodeIfPresent(String.self, forKey: .easier)
        harder = try c.decodeIfPresent(String.self, forKey: .harder)
        instructions = try c.decodeIfPresent([String].self, forKey: .instructions) ?? []
        images = try c.decodeIfPresent([String].self, forKey: .images) ?? []
        level = try c.decodeIfPresent(String.self, forKey: .level)
        increment = try c.decodeIfPresent(Double.self, forKey: .increment) ?? 2.5
        aliases = try c.decodeIfPresent([String].self, forKey: .aliases) ?? []
    }
}

/// Every exercise the app knows about. Guided and database exercises are bundled; your own
/// exercises and per-exercise weight steps live in SwiftData and are mirrored here by
/// `GymRegistry` so plain lookups by id work everywhere.
enum ExerciseLibrary {
    static let databasePrefix = "db."
    static let customPrefix = "custom."

    /// The exercises with full form guides and bundled photos.
    static let guided: [Exercise] = loadGuided()
    /// The open exercise database (public domain), minus the ones already guided.
    static let database: [Exercise] = loadDatabase().list
    static let photoBase: URL? = loadDatabase().base

    /// Your own exercises, by id. Updated on the main thread by `GymRegistry`.
    nonisolated(unsafe) static var custom: [String: Exercise] = [:]
    /// Photos of your own exercises, by id. Updated on the main thread by `GymRegistry`.
    nonisolated(unsafe) static var customPhotos: [String: Data] = [:]
    /// Your weight steps, by exercise id. Updated on the main thread by `GymRegistry`.
    nonisolated(unsafe) static var incrementOverrides: [String: Double] = [:]

    /// Guided first, then your own, then the database.
    static var all: [Exercise] {
        guided + custom.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } + database
    }

    static func exercise(_ id: String) -> Exercise? {
        if let ex = custom[id] { return ex }
        return builtIn[id]
    }

    /// The weight step to use: yours if set, otherwise the exercise's default.
    /// In kg, for storing and progression; in lb mode it is a whole number of pounds.
    static func increment(for id: String) -> Double {
        let unit = WeightUnit.current
        if unit == .lb {
            // Steps saved in kg from before become the nearest 2.5 lb.
            let own = incrementOverrides[id].map { max(2.5, (unit.value($0) / 2.5).rounded() * 2.5) }
            return unit.kg(own ?? unit.defaultStep)
        }
        if let own = incrementOverrides[id], own > 0 { return own }
        let base = exercise(id)?.increment ?? 2.5
        return base > 0 ? base : 2.5
    }

    private static let builtIn: [String: Exercise] = Dictionary((guided + database).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

    /// Where the exercise JSON and bundled photos live: the app bundle, or the package's
    /// resource bundle when the logic tests run with `swift test` on Linux.
    static var resourceBundle: Bundle {
        #if SWIFT_PACKAGE
        Bundle.module
        #else
        Bundle.main
        #endif
    }

    private static func url(_ name: String) -> URL? {
        resourceBundle.url(forResource: name, withExtension: "json") ?? Bundle(for: Token.self).url(forResource: name, withExtension: "json")
    }

    private static func loadGuided() -> [Exercise] {
        guard let url = url("exercises"), let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([Exercise].self, from: data) else { return [] }
        return list
    }

    private struct DatabaseFile: Decodable {
        let photoBase: String
        let exercises: [Exercise]
    }

    private static let databaseFile: DatabaseFile? = {
        guard let url = url("exercise-db"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(DatabaseFile.self, from: data)
    }()

    private static func loadDatabase() -> (list: [Exercise], base: URL?) {
        (GymNames.adjusted(databaseFile?.exercises ?? []), databaseFile.flatMap { URL(string: $0.photoBase) })
    }

    private final class Token {}
}
