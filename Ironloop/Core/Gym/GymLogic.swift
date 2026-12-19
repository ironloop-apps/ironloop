import Foundation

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

/// Calories for a gym session, for Apple Health. Strength work with rests between sets is
/// about 3.5 MET (Compendium of Physical Activities, resistance training, multiple exercises);
/// Health's active energy leaves out what the body burns at rest anyway (1 MET).
enum StrengthCalories {
    static let met = 3.5

    /// Active kcal for this long a session at this body weight; nil without a sensible weight.
    static func active(minutes: Double, weightKg: Double?) -> Double? {
        guard let weightKg, (25...350).contains(weightKg), minutes > 0 else { return nil }
        // Logged sessions longer than 3 hours are mostly a workout left open.
        let hours = min(minutes, 180) / 60
        return ((met - 1) * weightKg * hours).rounded()
    }
}
