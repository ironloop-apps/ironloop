import Foundation

/// A muscle area you can pick for today's workout.
enum FocusArea: String, CaseIterable, Identifiable {
    case chest, back, shoulders, arms, legs, core

    var id: String { rawValue }

    var title: String {
        switch self {
        case .chest: "Chest"
        case .back: "Back"
        case .shoulders: "Shoulders"
        case .arms: "Arms"
        case .legs: "Legs"
        case .core: "Core"
        }
    }

    var symbol: String { category.symbol }

    var category: Exercise.Category {
        switch self {
        case .chest: .chest
        case .back: .back
        case .shoulders: .shoulders
        case .arms: .arms
        case .legs: .legs
        case .core: .core
        }
    }

    /// Movement patterns for this area, most important first. A workout cycles through them,
    /// so two chest exercises are a press and a fly, not two presses.
    var buckets: [FocusBucket] {
        switch self {
        case .chest: [FocusBucket.chestPress, .inclinePress, .chestFly]
        case .back: [.verticalPull, .row, .lowerBack]
        case .shoulders: [.shoulderPress, .lateralRaise, .rearDelt]
        case .arms: [.biceps, .triceps]
        case .legs: [.squat, .hinge, .legIsolation, .singleLeg, .glutes, .calves]
        case .core: [.core]
        }
    }

}

/// One movement pattern and the guided exercises that train it, best default first.
struct FocusBucket: Hashable {
    let name: String
    let ids: [String]
    /// Big multi-joint lifts: lower reps, longer rest, done first.
    let compound: Bool
    /// Worth a second variant in a long session (a machine row after a cable row);
    /// a second Romanian deadlift or shoulder press is not.
    var repeatable = false

    static let chestPress = FocusBucket(name: "chest press", ids: ["db-bench-press", "db.Leverage_Chest_Press", "barbell-bench-press", "db.Smith_Machine_Bench_Press", "push-up", "db.Dips_-_Chest_Version"], compound: true, repeatable: true)
    static let inclinePress = FocusBucket(name: "incline press", ids: ["db.Incline_Dumbbell_Press"], compound: true)
    static let chestFly = FocusBucket(name: "chest fly", ids: ["db.Butterfly", "db.Cable_Crossover", "db.Dumbbell_Flyes"], compound: false, repeatable: true)
    static let verticalPull = FocusBucket(name: "pulldown", ids: ["lat-pulldown", "pull-up", "db.Chin-Up", "db.Straight-Arm_Pulldown"], compound: true, repeatable: true)
    static let row = FocusBucket(name: "row", ids: ["seated-cable-row", "db.Leverage_Iso_Row", "db.One-Arm_Dumbbell_Row", "db.Lying_T-Bar_Row", "barbell-row"], compound: true, repeatable: true)
    static let lowerBack = FocusBucket(name: "lower back", ids: ["db.Hyperextensions_Back_Extensions"], compound: false)
    static let shoulderPress = FocusBucket(name: "shoulder press", ids: ["db-shoulder-press", "db.Leverage_Shoulder_Press", "overhead-press"], compound: true)
    static let lateralRaise = FocusBucket(name: "lateral raise", ids: ["db.Side_Lateral_Raise", "db.Cable_Seated_Lateral_Raise"], compound: false, repeatable: true)
    static let rearDelt = FocusBucket(name: "rear shoulders", ids: ["db.Face_Pull", "db.Reverse_Machine_Flyes"], compound: false)
    static let biceps = FocusBucket(name: "biceps", ids: ["db-curl", "db.Hammer_Curls", "db.Preacher_Curl", "db.Standing_Biceps_Cable_Curl", "db.Machine_Bicep_Curl"], compound: false, repeatable: true)
    static let triceps = FocusBucket(name: "triceps", ids: ["triceps-pushdown", "db.Cable_Rope_Overhead_Triceps_Extension", "db.EZ-Bar_Skullcrusher", "db.Close-Grip_Barbell_Bench_Press"], compound: false, repeatable: true)
    static let squat = FocusBucket(name: "squat", ids: ["goblet-squat", "leg-press", "db.Hack_Squat", "db.Smith_Machine_Squat", "barbell-back-squat"], compound: true, repeatable: true)
    static let hinge = FocusBucket(name: "hinge", ids: ["db-romanian-deadlift", "db.Romanian_Deadlift"], compound: true)
    static let legIsolation = FocusBucket(name: "leg machine", ids: ["leg-curl", "leg-extension"], compound: false, repeatable: true)
    static let singleLeg = FocusBucket(name: "single leg", ids: ["walking-lunge", "db.Split_Squat_with_Dumbbells", "db.Dumbbell_Step_Ups"], compound: true)
    static let glutes = FocusBucket(name: "glutes", ids: ["glute-bridge", "db.Barbell_Hip_Thrust", "db.Thigh_Abductor"], compound: false, repeatable: true)
    static let calves = FocusBucket(name: "calves", ids: ["standing-calf-raise", "db.Seated_Calf_Raise"], compound: false)
    static let core = FocusBucket(name: "core", ids: ["plank", "dead-bug", "db.Cable_Crunch", "db.Hanging_Leg_Raise", "db.Ab_Crunch_Machine", "db.Pallof_Press"], compound: false, repeatable: true)
}

/// Small seeded generator, so a shuffle is repeatable in tests.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Builds a workout for the areas you pick and the time you have.
enum FocusWorkout {
    static let lengths = [30, 45, 60, 75, 90]
    static let maxExercises = 10

    /// "Chest + Arms", in the usual gym order whatever order you tapped them in.
    static func title(_ areas: Set<FocusArea>) -> String {
        let list = FocusArea.allCases.filter(areas.contains)
        return list.isEmpty ? "Workout" : list.map(\.title).joined(separator: " + ")
    }

    /// Sets, reps and rest that suit the movement.
    static func slot(_ id: String, compound: Bool) -> ProgramDay.Slot {
        switch ExerciseLibrary.exercise(id)?.measure ?? .weightReps {
        case .weightReps where compound: .init(exerciseID: id, prescription: .init(sets: 3, low: 6, high: 10), restSeconds: 120)
        case .weightReps: .init(exerciseID: id, prescription: .init(sets: 3, low: 10, high: 15), restSeconds: 75)
        case .reps: .init(exerciseID: id, prescription: .init(sets: 3, low: 6, high: 12), restSeconds: 90)
        case .seconds: .init(exerciseID: id, prescription: .init(sets: 3, low: 30, high: 45), restSeconds: 60)
        case .minutes: .init(exerciseID: id, prescription: .init(sets: 1, low: 10, high: 20), restSeconds: 60)
        }
    }

    /// The workout for these areas.
    /// - Parameters:
    ///   - familiar: how often you've done each exercise; those are picked more, so your weights carry on.
    ///   - seed: nil gives the default picks (familiar first, then the list order); a number shuffles.
    static func build(_ areas: Set<FocusArea>, minutes: Int, familiar: [String: Int] = [:], seed: UInt64? = nil, id: String = GymPlan.freeDayID) -> ProgramDay {
        let groups = FocusArea.allCases.filter(areas.contains).map { area in
            // Core is a finisher: one exercise unless it's all you picked.
            (area: area, buckets: area.buckets, cap: area == .core && areas.count > 1 ? 1 : maxExercises)
        }
        return build(groups.map { ($0.buckets, $0.cap) }, title: title(areas), minutes: minutes, familiar: familiar, seed: seed, id: id)
    }

    /// Shared by picked areas and plan templates: each group is a list of buckets taken in turn.
    static func build(_ groups: [(buckets: [FocusBucket], cap: Int)], title: String, minutes: Int,
                      familiar: [String: Int] = [:], seed: UInt64? = nil, id: String = GymPlan.freeDayID) -> ProgramDay {
        var rng = seed.map(SeededRandom.init(seed:))
        var used = Set<String>()
        var chosen: [[ProgramDay.Slot]] = Array(repeating: [], count: groups.count)
        var next = Array(repeating: 0, count: groups.count)
        let available = Set(ExerciseLibrary.all.map(\.id))

        func pick(_ bucket: FocusBucket) -> String? {
            let options = bucket.ids.filter { available.contains($0) && !used.contains($0) }
            guard !options.isEmpty else { return nil }
            guard var g = rng else {
                return options.max { (familiar[$0] ?? 0, -(options.firstIndex(of: $0) ?? 0)) < (familiar[$1] ?? 0, -(options.firstIndex(of: $1) ?? 0)) }
            }
            // Familiar exercises are three times as likely: your numbers carry on, with some variety.
            let weights = options.map { (familiar[$0] ?? 0) > 0 ? 3 : 1 }
            var roll = Int.random(in: 0..<weights.reduce(0, +), using: &g)
            rng = g
            for (o, w) in zip(options, weights) {
                if roll < w { return o }
                roll -= w
            }
            return options.last
        }

        func day() -> ProgramDay {
            ProgramDay(id: id, title: title, slots: chosen.flatMap { $0 })
        }

        var progressed = true
        while progressed {
            progressed = false
            for (g, group) in groups.enumerated() {
                // Next pattern for this area; on later passes only the ones worth a second variant.
                var bucket: FocusBucket?
                while bucket == nil, chosen[g].count < group.cap, next[g] < group.buckets.count * 3 {
                    let b = group.buckets[next[g] % group.buckets.count]
                    if next[g] < group.buckets.count || b.repeatable { bucket = b }
                    next[g] += 1
                }
                guard let bucket, let id = pick(bucket) else { continue }
                chosen[g].append(slot(id, compound: bucket.compound))
                used.insert(id)
                progressed = true
                let total = chosen.reduce(0) { $0 + $1.count }
                // Over time: drop it, unless the area would be left empty.
                if total > 1, GymPlan.estimatedMinutes(day()) > minutes, chosen[g].count > 1 {
                    chosen[g].removeLast()
                    return day()
                }
                if total >= maxExercises { return day() }
            }
        }
        return day()
    }
}

extension FocusWorkout {
    static let allBuckets: [FocusBucket] = FocusArea.allCases.flatMap(\.buckets)

    /// Another exercise for the same job: same movement pattern if there's a spare one,
    /// else anything guided for the same body part. Nil when there's nothing else.
    static func swap(_ day: ProgramDay, at i: Int, familiar: [String: Int] = [:], seed: UInt64) -> ProgramDay {
        guard day.slots.indices.contains(i) else { return day }
        let current = day.slots[i].exerciseID
        let used = Set(day.slots.map(\.exerciseID))
        let bucket = allBuckets.first { $0.ids.contains(current) }
        var options = (bucket?.ids ?? []).filter { !used.contains($0) && ExerciseLibrary.exercise($0) != nil }
        if options.isEmpty, let cat = ExerciseLibrary.exercise(current)?.category {
            options = ExerciseLibrary.guided.filter { $0.category == cat && !used.contains($0.id) }.map(\.id)
        }
        guard !options.isEmpty else { return day }
        var g = SeededRandom(seed: seed)
        let weights = options.map { (familiar[$0] ?? 0) > 0 ? 3 : 1 }
        var roll = Int.random(in: 0..<weights.reduce(0, +), using: &g)
        var pickID = options.last!
        for (o, w) in zip(options, weights) {
            if roll < w { pickID = o; break }
            roll -= w
        }
        var slots = day.slots
        slots[i] = slot(pickID, compound: bucket?.compound ?? (day.slots[i].restSeconds >= 120))
        return ProgramDay(id: day.id, title: day.title, slots: slots)
    }

    /// Times each exercise was done, from finished workouts' ticked sets.
    static func familiarity(_ doneIDs: [[String]]) -> [String: Int] {
        var out: [String: Int] = [:]
        for ids in doneIDs { for id in Set(ids) { out[id, default: 0] += 1 } }
        return out
    }
}

/// Ready-made splits for the plan, built from the same movement patterns.
enum PlanTemplate: String, CaseIterable, Identifiable {
    case fullBody, upperLower, pushPullLegs

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fullBody: "Full body A / B"
        case .upperLower: "Upper / Lower"
        case .pushPullLegs: "Push / Pull / Legs"
        }
    }

    var subtitle: String {
        switch self {
        case .fullBody: "2 days, everything each time. Best when you train 2–3 times a week."
        case .upperLower: "2 days: chest, back, shoulders, arms; then legs and core. Good for 4 days a week."
        case .pushPullLegs: "3 days: chest, shoulders, triceps; back, biceps; legs and core. Good for 3–6 days a week."
        }
    }

    func days(minutes: Int = 60, familiar: [String: Int] = [:]) -> [ProgramDay] {
        func one(_ b: [FocusBucket], cap: Int = FocusWorkout.maxExercises) -> (buckets: [FocusBucket], cap: Int) {
            (b, cap)
        }
        switch self {
        case .fullBody:
            return BeginnerProgram.days
        case .upperLower:
            return [
                FocusWorkout.build([one([.chestPress, .inclinePress, .chestFly]), one([.row, .verticalPull]), one([.shoulderPress, .lateralRaise]), one([.biceps, .triceps])],
                                   title: "Upper", minutes: minutes, familiar: familiar, id: "upper"),
                FocusWorkout.build([one([.squat, .hinge, .legIsolation, .singleLeg, .glutes, .calves]), one([.core], cap: 2)],
                                   title: "Lower", minutes: minutes, familiar: familiar, id: "lower"),
            ]
        case .pushPullLegs:
            return [
                FocusWorkout.build([one([.chestPress, .inclinePress, .chestFly]), one([.shoulderPress, .lateralRaise]), one([.triceps], cap: 2)],
                                   title: "Push", minutes: minutes, familiar: familiar, id: "push"),
                FocusWorkout.build([one([.verticalPull, .row, .lowerBack]), one([.rearDelt], cap: 1), one([.biceps], cap: 2)],
                                   title: "Pull", minutes: minutes, familiar: familiar, id: "pull"),
                FocusWorkout.build([one([.squat, .hinge, .legIsolation, .singleLeg, .glutes, .calves]), one([.core], cap: 1)],
                                   title: "Legs", minutes: minutes, familiar: familiar, id: "legs"),
            ]
        }
    }
}

// MARK: - Swapping during a workout

extension FocusWorkout {
    struct Alternatives: Equatable {
        /// Same movement pattern, e.g. another chest press.
        var sameMove: [String]
        /// Other guided exercises for the same body part.
        var sameMuscle: [String]
    }

    /// What to do instead when an exercise's machine is taken. Ones you've done before come
    /// first (most often first), then the usual order. Exercises already in the workout are left out.
    static func alternatives(for id: String, excluding used: Set<String>, familiar: [String: Int] = [:],
                             limit: Int = 12) -> Alternatives {
        let skip = used.union([id])
        func ranked(_ ids: [String]) -> [String] {
            let unique = ids.reduce(into: [String]()) { if !$0.contains($1) && !skip.contains($1) && ExerciseLibrary.exercise($1) != nil { $0.append($1) } }
            return unique.enumerated().sorted { a, b in
                let (fa, fb) = (familiar[a.element] ?? 0, familiar[b.element] ?? 0)
                return fa != fb ? fa > fb : a.offset < b.offset
            }.map(\.element)
        }
        let buckets = allBuckets.filter { $0.ids.contains(id) }
        let sameMove = ranked(buckets.flatMap(\.ids))
        guard let cat = ExerciseLibrary.exercise(id)?.category else { return Alternatives(sameMove: sameMove, sameMuscle: []) }
        // Bucket exercises of this body part first (they're the well-tested picks), then other guided ones.
        let area = FocusArea.allCases.first { $0.category == cat }
        let fromBuckets = (area?.buckets ?? []).flatMap(\.ids)
        let guided = ExerciseLibrary.guided.filter { $0.category == cat }.map(\.id)
        let sameMuscle = ranked(fromBuckets + guided).filter { !sameMove.contains($0) }
        return Alternatives(sameMove: sameMove, sameMuscle: Array(sameMuscle.prefix(limit)))
    }
}
