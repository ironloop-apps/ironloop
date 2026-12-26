import Foundation

/// Workouts left open by mistake close themselves, so the Gym screen never stays stuck "in progress".
enum StaleWorkout: Equatable {
    case keep
    /// Save it as finished at the last ticked set.
    case finish(at: Date)
    /// Nothing was ticked: out of sight with it. See `putAway`.
    case discard
    /// Nothing was ticked, but it is open in front of you: it starts now.
    case restart

    static let idle: TimeInterval = 4 * 3600
    /// For a workout this device never opened, or whose last set was ticked on another one. The one it is on
    /// may be offline in the gym with sets that aren't here yet, and it closes the workout itself.
    static let idleElsewhere: TimeInterval = 12 * 3600

    /// `onScreen`: open in front of you. That one is never finished or dropped under you: its sets
    /// still to do would go. "Finish" is right there, and it closes by itself once you leave it.
    /// `tickedHere`: when a set was last ticked or unticked on this device; nil means never.
    static func decide(startedAt: Date, doneAt: [Date], now: Date, onScreen: Bool = false, openedHere: Bool = true, tickedHere: Date? = .distantFuture) -> StaleWorkout {
        let last = doneAt.max()
        let here = last.map { openedHere && (tickedHere ?? .distantPast) >= $0 } ?? openedHere
        guard now.timeIntervalSince(last ?? startedAt) > (here ? idle : idleElsewhere) else { return .keep }
        guard let last else { return onScreen ? .restart : .discard }
        return onScreen ? .keep : .finish(at: last)
    }

    /// When it began: not after its first set. One opened again hours later with nothing ticked starts over, and
    /// a set ticked before that on another device can still come in.
    static func begin(startedAt: Date, doneAt: [Date]) -> Date { min(startedAt, doneAt.min() ?? startedAt) }

    /// When a workout you finish by hand ended: now, or at its last ticked set when you only
    /// came back to it hours later.
    static func end(startedAt: Date, doneAt: [Date], now: Date) -> Date {
        if case .finish(let at) = decide(startedAt: startedAt, doneAt: doneAt, now: now) { return at }
        return now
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

/// Checks whether a live workout has anything logged or edited, so closing an untouched
/// session discards it while any ticked set, typed value or layout change stays.
enum UntouchedWorkout {
    struct SetState: Equatable {
        let exerciseID: String
        let index: Int
        let weight: Double
        let reps: Int
        let done: Bool
        let distanceKm: Double?
        let incline: Double?
    }

    struct State: Equatable {
        let order: [String]
        let sets: [SetState]
    }

    static func fingerprint(_ state: State) -> String {
        func num(_ v: Double) -> String { String(v == 0 ? 0 : v) }
        let orderPart = state.order.map { "\($0.utf8.count):\($0)" }.joined(separator: ",")
        let setsPart = state.sets.map { s -> String in
            let w = num(s.weight)
            let d = s.distanceKm.map(num) ?? "-"
            let inc = s.incline.map(num) ?? "-"
            return "\(s.exerciseID.utf8.count):\(s.exerciseID)#\(s.index)=\(w)x\(s.reps):\(s.done ? 1 : 0):\(d):\(inc)"
        }.sorted().joined(separator: ";")
        return "\(orderPart)|\(setsPart)"
    }

    static func isUntouched(current: State, initialFingerprint: String?) -> Bool {
        guard let initialFingerprint else { return false }
        if current.sets.contains(where: { $0.done || $0.distanceKm != nil || $0.incline != nil }) {
            return false
        }
        return fingerprint(current) == initialFingerprint
    }
}

/// Decides whether a rest alert should still be scheduled once iOS answers the notification prompt.
enum RestAlertSchedule {
    static func delay(until end: Date, now: Date, authorized: Bool) -> TimeInterval? {
        guard authorized else { return nil }
        let remaining = end.timeIntervalSince(now)
        return remaining > 0 ? remaining : nil
    }
}

/// What an incoming deep link should do when a workout screen may be open.
enum WorkoutLinkAction: Equatable {
    case openNow
    case askToLeave
    case stayInWorkout
}

enum WorkoutLinkPolicy {
    static func decide(workoutOnScreen: Bool, isLiveWorkout: Bool, opensGym: Bool) -> WorkoutLinkAction {
        guard workoutOnScreen else { return .openNow }
        if isLiveWorkout && opensGym { return .stayInWorkout }
        return .askToLeave
    }
}

/// State machine for a deep link that arrives while a workout screen is open.
/// Keeps both dialog answers working and expires waiting links so they never fire hours later.
struct WorkoutLinkSwitch<Target: Equatable> {
    struct Deferred: Equatable {
        let target: Target
        let queuedAt: Date
    }

    static var deferredLifetime: TimeInterval { 15 }

    private(set) var confirming: Target?
    private(set) var deferred: Deferred?

    mutating func ask(_ target: Target) {
        confirming = target
    }

    @discardableResult
    mutating func confirmLeave(now: Date = .now) -> Target? {
        guard let target = confirming else { return nil }
        confirming = nil
        deferred = Deferred(target: target, queuedAt: now)
        return target
    }

    /// Cancels an unanswered confirmation or pending switch. Returns true when state was cleared.
    @discardableResult
    mutating func cancel() -> Bool {
        let had = confirming != nil || deferred != nil
        confirming = nil
        deferred = nil
        return had
    }

    /// Called when the confirmation dialog closes; ignores dismissal after `confirmLeave`.
    @discardableResult
    mutating func dialogDismissed() -> Bool {
        guard confirming != nil else { return false }
        return cancel()
    }

    /// Returns the deferred target if it is still fresh; clears both `deferred` and any
    /// unanswered confirmation so nothing lingers until a later workout.
    mutating func flush(now: Date = .now) -> (target: Target?, expired: Bool) {
        let staleConfirm = confirming != nil
        confirming = nil
        guard let d = deferred else { return (nil, staleConfirm) }
        deferred = nil
        let elapsed = now.timeIntervalSince(d.queuedAt)
        guard elapsed >= 0, elapsed <= Self.deferredLifetime else {
            return (nil, true)
        }
        let result = (d.target, false)
        return result
    }
}

/// Layout and repeat-gesture helpers for set rows so wide phones stay one row while
/// narrow phones and accessibility text sizes wrap cleanly without accidental steps.
enum SetRowLayout {
    static let twoStepperSingleRowMinWidth: Double = 352
    static let repeatDelayMilliseconds: Int = 450
    static let repeatIntervalMilliseconds: Int = 110

    static func usesTwoLines(availableWidth: Double, hasWeight: Bool, isAccessibilitySize: Bool) -> Bool {
        if isAccessibilitySize { return true }
        guard hasWeight, availableWidth > 0 else { return false }
        return availableWidth < twoStepperSingleRowMinWidth
    }

    static func shouldStepOnRelease(didRepeat: Bool) -> Bool { !didRepeat }
}

/// Shared pure calculation for rest timer adjustments across the workout screen and intents.
enum RestTimerLogic {
    static let minimumAdjustedSeconds: TimeInterval = 5

    static func adjusted(end: Date?, by seconds: Int, now: Date) -> Date? {
        guard let end else { return nil }
        if seconds >= 0 {
            return max(now, end).addingTimeInterval(TimeInterval(seconds))
        }
        return max(now.addingTimeInterval(minimumAdjustedSeconds), end.addingTimeInterval(TimeInterval(seconds)))
    }

    static func remainingSeconds(until end: Date, now: Date) -> Int {
        max(0, Int(end.timeIntervalSince(now).rounded(.up)))
    }
}

/// Leaving a live workout keeps logged work running in the background; only untouched drafts drop.
enum WorkoutLeaveAction: Equatable {
    case discardUntouched
    case keepInBackground
}

enum WorkoutLeavePolicy {
    static func onLeave(isUntouched: Bool) -> WorkoutLeaveAction {
        isUntouched ? .discardUntouched : .keepInBackground
    }

    static func canFinish(doneCount: Int) -> Bool { doneCount > 0 }
}

/// Ordering helpers when putting an exercise off for later and bringing it back to the front.
enum ExerciseOrder {
    static func putOff(_ id: String, order: [String], allIDs: [String]) -> [String] {
        var list = order.isEmpty ? allIDs : order
        guard list.contains(id) else { return list }
        list.removeAll { $0 == id }
        list.append(id)
        return list
    }

    static func bringBack(_ id: String, order: [String], allIDs: [String], isPending: (String) -> Bool) -> [String] {
        var list = order.isEmpty ? allIDs : order
        guard list.contains(id) else { return list }
        list.removeAll { $0 == id }
        if let firstPending = list.firstIndex(where: isPending) {
            list.insert(id, at: firstPending)
        } else {
            list.append(id)
        }
        return list
    }

    static func visiblePutOff(_ deferred: [String], currentID: String?, isPending: (String) -> Bool) -> [String] {
        deferred.filter { $0 != currentID && isPending($0) }
    }
}
