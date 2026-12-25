import Foundation

/// A cardio machine that covers a distance. Stairs, rope and the like are timed only.
enum CardioMachine: String, CaseIterable {
    case treadmill, bike, rower, elliptical

    private static let known: [String: CardioMachine] = [
        "db.Walking_Treadmill": .treadmill, "db.Jogging_Treadmill": .treadmill, "db.Running_Treadmill": .treadmill,
        "db.Bicycling_Stationary": .bike, "db.Recumbent_Bike": .bike, "db.Fan_Bike": .bike,
        "db.Rowing_Stationary": .rower, "db.Elliptical_Trainer": .elliptical,
    ]

    /// The machine an exercise is done on, or nil when it has no distance to log.
    static func of(_ exercise: Exercise) -> CardioMachine? {
        guard exercise.measure == .minutes else { return nil }
        if let m = known[exercise.id] { return m }
        // Your own cardio exercises go by what you called them.
        guard exercise.id.hasPrefix(ExerciseLibrary.customPrefix) else { return nil }
        let words = Set("\(exercise.name) \(exercise.equipment)".lowercased().split { !$0.isLetter }.map(String.init))
        if words.contains("treadmill") { return .treadmill }
        if !words.isDisjoint(with: ["elliptical", "crosstrainer"]) { return .elliptical }
        if !words.isDisjoint(with: ["rower", "rowing", "erg"]) { return .rower }
        if !words.isDisjoint(with: ["bike", "cycle", "cycling", "spinning"]) { return .bike }
        return nil
    }

    var hasIncline: Bool { self == .treadmill }
}

/// Distances and inclines as text, and what counts as a sensible one.
enum CardioFormat {
    static let maxKm = 200.0
    static let maxIncline = 40.0

    static func distance(_ km: Double) -> String { "\(WeightFormat.short(km)) km" }
    static func incline(_ percent: Double) -> String { "\(WeightFormat.short(percent))% incline" }

    /// "20 min · 3.2 km · 4% incline", leaving out what wasn't logged.
    static func line(minutes: Int, km: Double?, incline: Double?) -> String {
        var parts = ["\(minutes) min"]
        if let km, km > 0 { parts.append(distance(km)) }
        if let incline, incline > 0 { parts.append(self.incline(incline)) }
        return parts.joined(separator: " · ")
    }

    /// Average speed; nil without both numbers.
    static func speed(km: Double?, minutes: Double) -> Double? {
        guard let km, km > 0, minutes > 0 else { return nil }
        return km / (minutes / 60)
    }

    /// "9.6 km/h"
    static func speedLine(km: Double?, minutes: Int) -> String? {
        speed(km: km, minutes: Double(minutes)).map { String(format: "%.1f km/h", $0) }
    }

    /// What was typed, as stored: nothing for zero, never beyond the limit.
    static func stored(_ value: Double, max: Double) -> Double? { value > 0 ? min(value, max) : nil }

    /// Label for the one-tap "Same as last time" action when at least one missing field has a prior value.
    static func lastHint(needDistance: Bool, needIncline: Bool, lastDistance: Double?, lastIncline: Double?) -> String? {
        var parts: [String] = []
        if needDistance, let d = lastDistance { parts.append(distance(d)) }
        if needIncline, let i = lastIncline { parts.append("\(WeightFormat.short(i))%") }
        guard !parts.isEmpty else { return nil }
        return "Same as last time, " + parts.joined(separator: " · ")
    }
}

/// Splits a gym visit into the workouts Apple Health should have: each cardio set as its own
/// walk, run, ride or row, and the lifting around them as strength training. They never overlap.
enum WorkoutSplit {
    /// Faster than this on average is a run.
    static let runFromKmh = 7.0
    /// Nobody covers ground faster than this on a gym machine: a typing slip, kept out of Health.
    static let maxKmh = 80.0

    enum Kind: String, CaseIterable { case strength, walking, running, cycling, rowing, elliptical }

    struct SetInfo {
        let id: String
        let name: String
        /// Nil for lifting and for cardio without a distance machine.
        var machine: CardioMachine?
        var minutes: Double = 0
        var km: Double?
        var incline: Double?
        /// When it was ticked off, so its end.
        var at: Date?
        /// Exercises that are runs by name count as runs when no distance was logged.
        var namedRun = false
    }

    struct Part: Equatable {
        /// Tells the parts of one visit apart; empty for the first strength part, which keeps the
        /// id the whole visit had before cardio was split off.
        let key: String
        let kind: Kind
        /// The exercise, for cardio.
        var name: String?
        let start: Date
        let end: Date
        var km: Double?
        /// Average speed, from the minutes logged.
        var kmh: Double?
        var incline: Double?

        var minutes: Double { end.timeIntervalSince(start) / 60 }
    }

    static func kind(_ s: SetInfo) -> Kind? {
        switch s.machine {
        case nil: return nil
        case .bike: return .cycling
        case .rower: return .rowing
        case .elliptical: return .elliptical
        case .treadmill:
            guard let v = CardioFormat.speed(km: s.km, minutes: s.minutes) else { return s.namedRun ? .running : .walking }
            return v >= runFromKmh ? .running : .walking
        }
    }

    static func parts(start: Date, end: Date, sets: [SetInfo]) -> [Part] {
        guard end > start else { return [] }
        let length = end.timeIntervalSince(start)
        let cardio = sets.filter { $0.machine != nil && $0.minutes > 0 }
        let others = sets.filter { $0.machine == nil || $0.minutes <= 0 }
        let ticks = others.map { min(max($0.at ?? end, start), end) }.sorted()
        guard !cardio.isEmpty else { return others.isEmpty ? [] : [Part(key: "", kind: .strength, start: start, end: end)] }

        // Longer cardio than the visit itself (ticked early, or a typing slip) shrinks to fit.
        let total = cardio.reduce(0) { $0 + $1.minutes * 60 }
        let scale = min(1, length / total)
        struct Slot { let set: SetInfo; let length: TimeInterval; var start: TimeInterval }
        let marks = [0] + ticks.map { $0.timeIntervalSince(start) } + [length]
        var slots = cardio.map { s -> Slot in
            let need = s.minutes * 60 * scale
            let tick = min(max((s.at ?? end).timeIntervalSince(start), 0), length)
            // It ended when it was ticked, unless other sets were ticked during it: then it was
            // done earlier, in the last stretch long enough to hold it.
            var stop = tick
            if marks.contains(where: { $0 > tick - need && $0 < tick }) {
                for (a, b) in zip(marks, marks.dropFirst()).reversed() where a < tick {
                    let e = min(b, tick)
                    if e - a >= need { stop = e; break }
                }
            }
            return Slot(set: s, length: need, start: stop - need)
        }
        // One after the other: pull earlier ones back, then push any that fell before the start.
        slots.sort { $0.start + $0.length < $1.start + $1.length }
        var limit = length
        for i in slots.indices.reversed() {
            slots[i].start = min(slots[i].start, limit - slots[i].length)
            limit = slots[i].start
        }
        var free: TimeInterval = 0
        for i in slots.indices {
            slots[i].start = max(slots[i].start, free)
            free = min(length, slots[i].start + slots[i].length)
        }

        var out: [Part] = []
        var gaps: [(TimeInterval, TimeInterval)] = []
        var from: TimeInterval = 0
        for s in slots {
            gaps.append((from, s.start))
            let stop = min(length, s.start + s.length)
            from = stop
            guard stop > s.start, let kind = kind(s.set) else { continue }
            let speed = CardioFormat.speed(km: s.set.km, minutes: s.set.minutes) ?? 0
            let sane = speed > 0 && speed <= maxKmh
            out.append(Part(key: s.set.id, kind: kind, name: s.set.name, start: start.addingTimeInterval(s.start),
                            end: start.addingTimeInterval(stop), km: sane ? s.set.km : nil, kmh: sane ? speed : nil, incline: s.set.incline))
        }
        gaps.append((from, length))
        // Lifting is the time around the cardio that has sets in it, not the minute spent
        // walking over from the treadmill.
        let offsets = ticks.map { $0.timeIntervalSince(start) }
        var strength = gaps.filter { gap in gap.1 - gap.0 >= 1 && offsets.contains { $0 >= gap.0 && $0 <= gap.1 } }
        if strength.isEmpty, !ticks.isEmpty, let widest = gaps.max(by: { $0.1 - $0.0 < $1.1 - $1.0 }), widest.1 - widest.0 >= 60 {
            strength = [widest]
        }
        for (i, gap) in strength.enumerated() {
            out.append(Part(key: i == 0 ? "" : "strength\(i + 1)", kind: .strength,
                            start: start.addingTimeInterval(gap.0), end: start.addingTimeInterval(gap.1)))
        }
        return out.sorted { $0.start < $1.start }
    }

    /// When each ticked set of a workout logged afterwards ended, in seconds from its start:
    /// cardio takes the minutes it says, and the lifting shares the rest evenly.
    static func spread(cardioMinutes: [Double?], over duration: TimeInterval) -> [TimeInterval] {
        let cardio = cardioMinutes.reduce(0) { $0 + ($1 ?? 0) * 60 }
        let scale = cardio > duration ? duration / cardio : 1
        let share = max(0, duration - cardio) / Double(cardioMinutes.filter { $0 == nil }.count + 1)
        var at: TimeInterval = 0
        return cardioMinutes.map { m in
            at += m.map { $0 * 60 * scale } ?? share
            return min(at, duration)
        }
    }
}

/// Active calories for a stretch of machine cardio, estimated for Apple Health like the ones for
/// lifting. Walking and running use the ACSM formulas for speed and incline; the rest are typical
/// moderate efforts from the Compendium of Physical Activities.
enum CardioCalories {
    static func met(_ kind: WorkoutSplit.Kind, kmh: Double?, incline: Double?) -> Double {
        let grade = min(max(incline ?? 0, 0), CardioFormat.maxIncline) / 100
        switch kind {
        case .walking, .running:
            guard let kmh, kmh > 0 else { return kind == .running ? 8.3 : 3.5 }
            let v = kmh * 1000 / 60
            let oxygen = kind == .running ? 0.2 * v + 0.9 * v * grade + 3.5 : 0.1 * v + 1.8 * v * grade + 3.5
            return min(max(oxygen / 3.5, 2), 18)
        case .cycling: return 6.8
        case .rowing: return 7
        case .elliptical: return 5
        case .strength: return StrengthCalories.met
        }
    }

    static func active(_ part: WorkoutSplit.Part, weightKg: Double?) -> Double? {
        guard let weightKg, (25...350).contains(weightKg), part.minutes > 0 else { return nil }
        let hours = min(part.minutes, 360) / 60
        return ((met(part.kind, kmh: part.kmh, incline: part.incline) - 1) * weightKg * hours).rounded()
    }
}
