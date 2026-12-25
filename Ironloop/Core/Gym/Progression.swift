import Foundation

/// A rep range target such as 3 x 8-12.
struct Prescription: Codable, Hashable {
    let sets: Int
    let low: Int
    let high: Int

    var label: String { low == high ? "\(sets) × \(low)" : "\(sets) × \(low)–\(high)" }
}

/// What actually happened in one set.
struct SetResult: Hashable {
    let weight: Double
    let reps: Int
    /// Cardio machines only, when logged.
    var km: Double?
    var incline: Double?
}

/// The suggestion for the next time an exercise is done.
struct Target: Hashable {
    enum Reason: String {
        case firstTime, addWeight, addReps, repeatWeight, deload, returning
        /// From the changes accepted for this week.
        case planHold, planLighter, planHeavier, lightWeek
    }

    let weight: Double
    let reps: Int
    let reason: Reason

    var note: String { note(for: .weightReps) }

    /// Coaching note phrased for how the exercise is logged (weights, bodyweight reps, or time).
    func note(for measure: Exercise.Measure) -> String {
        switch measure {
        case .weightReps:
            switch reason {
            case .firstTime: "Pick a weight you can lift with clean form for the top of the range."
            case .addWeight: "You hit every rep last time. Weight goes up."
            case .addReps: "Same weight, aim for one more rep per set."
            case .repeatWeight: "Same weight as last time. Own every rep."
            case .deload: "Two tough sessions in a row. Lighter today, then build back."
            case .returning: "First time in a while. A bit lighter today, then build back."
            case .planHold: "Your plan this week: stay at this weight."
            case .planLighter: "Your plan this week: lighter, then build back."
            case .planHeavier: "Your plan this week: a bigger step up."
            case .lightWeek: "A lighter week. Stop with a few reps in hand."
            }
        case .reps:
            switch reason {
            case .firstTime: "Aim for clean reps near the top of the range."
            case .addWeight: "You hit the top of the range on every set last time."
            case .addReps: "Aim for one more rep per set than last time."
            case .repeatWeight: "Same target as last time. Own every rep."
            case .deload: "Two tough sessions in a row. Ease back slightly today, then build up."
            case .returning: "First time in a while. Ease back today, then build back."
            case .planHold, .planLighter, .planHeavier, .lightWeek: "A lighter week. Stop with a few reps in hand."
            }
        case .seconds, .minutes:
            switch reason {
            case .firstTime: "Hold or go for a time you can keep with clean form."
            case .addWeight: "You hit the top of the range on every set last time."
            case .addReps: "Aim for a little longer per set than last time."
            case .repeatWeight: "Same time as last time. Keep steady form."
            case .deload: "Two tough sessions in a row. Shorter sets today, then build back."
            case .returning: "First time in a while. Shorter sets today, then build back."
            case .planHold, .planLighter, .planHeavier, .lightWeek: "A lighter week. Stop well before it gets hard."
            }
        }
    }
}

/// Double progression for beginners: add reps inside the range, then add weight.
enum Progression {
    /// After this many days away from a lift, it restarts about 10% lighter.
    static let returnAfterDays = 14

    /// - Parameters:
    ///   - last: sets from the most recent session of this exercise (empty if never done).
    ///   - previousMissed: whether the session before `last` also fell below the range.
    ///   - daysSinceLast: days since `last`; after a long gap the weight eases off.
    static func next(for p: Prescription, increment: Double, last: [SetResult], previousMissed: Bool, daysSinceLast: Int? = nil) -> Target {
        guard let top = last.map(\.weight).max(), !last.isEmpty else {
            return Target(weight: 0, reps: p.high, reason: .firstTime)
        }
        if let gap = daysSinceLast, gap >= returnAfterDays, top > 0 {
            return Target(weight: round(top * 0.9, to: increment), reps: p.low, reason: .returning)
        }
        let working = last.filter { $0.weight == top }
        let completeSets = working.count >= p.sets
        let minReps = working.map(\.reps).min() ?? 0

        if completeSets && minReps >= p.high {
            return Target(weight: round(top + increment, to: increment), reps: p.low, reason: .addWeight)
        }
        if minReps < p.low {
            if previousMissed && top > 0 {
                return Target(weight: round(top * 0.9, to: increment), reps: p.low, reason: .deload)
            }
            return Target(weight: top, reps: p.low, reason: .repeatWeight)
        }
        return Target(weight: top, reps: min(minReps + 1, p.high), reason: .addReps)
    }

    /// Whether a session's sets fell below the bottom of the range.
    static func missed(_ sets: [SetResult], _ p: Prescription) -> Bool {
        guard let top = sets.map(\.weight).max() else { return false }
        return (sets.filter { $0.weight == top }.map(\.reps).min() ?? 0) < p.low
    }

    /// Epley estimate of a one-rep max; nil when reps are too high to be meaningful.
    static func estimatedOneRepMax(weight: Double, reps: Int) -> Double? {
        guard weight > 0, reps > 0, reps <= 12 else { return nil }
        return reps == 1 ? weight : weight * (1 + Double(reps) / 30)
    }

    static func round(_ value: Double, to step: Double) -> Double {
        guard step > 0 else { return value }
        return (value / step).rounded() * step
    }
}
