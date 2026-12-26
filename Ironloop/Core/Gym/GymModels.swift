import Foundation
import SwiftData
import UIKit

/// One gym visit.
@Model
final class WorkoutSession {
    var id: UUID = UUID()
    var startedAt: Date = Date()
    var finishedAt: Date?
    /// When it was put away with nothing ticked, see `StaleWorkout.putAway`. Nil in every other one.
    var putAwayAt: Date?
    /// Plan day id, or `GymPlan.freeDayID` for a workout started without one.
    var dayID: String = "A"
    /// Day name when the workout started, so history reads right after the plan changes.
    var title: String = ""
    /// Exercise ids in the order shown; exercises can be added or removed mid-workout.
    var order: [String] = []
    /// What the plan asked for when this was started, as "exercise|sets": the weekly look at the plan
    /// compares with that, not with what the plan became since.
    var planned: [String] = []
    // iCloud needs relationships to be optional; `sets` keeps the rest of the app simple.
    @Relationship(deleteRule: .cascade, originalName: "sets", inverse: \LoggedSet.session)
    var storedSets: [LoggedSet]? = []
    var sets: [LoggedSet] {
        get { storedSets ?? [] }
        set { storedSets = newValue }
    }

    init(dayID: String, startedAt: Date = .now) {
        self.dayID = dayID
        self.startedAt = startedAt
    }

    var isFinished: Bool { finishedAt != nil }
    /// To go on with.
    var isOpen: Bool { finishedAt == nil && putAwayAt == nil }

    /// Distance covered on the cardio machines, in ticked sets.
    var distanceKm: Double { sets.filter(\.done).compactMap(\.distanceKm).reduce(0, +) }

    func sets(for exerciseID: String) -> [LoggedSet] {
        sets.filter { $0.exerciseID == exerciseID }.sorted { $0.index < $1.index }
    }

    /// Exercises in workout order: the saved order, then any others that have sets.
    var exerciseIDs: [String] {
        var ids = order
        for set in sets.sorted(by: { $0.index < $1.index }) where !ids.contains(set.exerciseID) {
            ids.append(set.exerciseID)
        }
        return ids
    }

    var untouchedState: UntouchedWorkout.State {
        UntouchedWorkout.State(
            order: order,
            sets: sets.map {
                UntouchedWorkout.SetState(
                    exerciseID: $0.exerciseID, index: $0.index,
                    weight: $0.weight, reps: $0.reps, done: $0.done,
                    distanceKm: $0.distanceKm, incline: $0.incline
                )
            }
        )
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
    /// When it was ticked off.
    var loggedAt: Date?
    /// Cardio machines: the distance and treadmill incline the display showed, if you noted them.
    var distanceKm: Double?
    var incline: Double?
    var session: WorkoutSession?

    init(exerciseID: String, index: Int, weight: Double, reps: Int) {
        self.exerciseID = exerciseID
        self.index = index
        self.weight = weight
        self.reps = reps
    }

    var result: SetResult { SetResult(weight: weight, reps: reps, km: distanceKm, incline: incline) }
}

/// Queries over finished sessions used by planning and progress screens.
struct GymHistory {
    /// Finished sessions, newest first.
    let sessions: [WorkoutSession]
    /// The changes accepted for this week.
    let effect: WeekEffect

    init(_ sessions: [WorkoutSession], effect: WeekEffect = WeekEffect()) {
        self.effect = effect
        self.sessions = sessions.filter(\.isFinished).sorted { $0.startedAt > $1.startedAt }
    }

    /// The last plan day done; workouts started without a day don't move the rotation.
    var lastDayID: String? { sessions.first { $0.dayID != GymPlan.freeDayID }?.dayID }

    /// Completed sets of an exercise from each finished session, newest session first.
    func history(of exerciseID: String) -> [(date: Date, sets: [SetResult])] {
        sessions.compactMap { s in
            let done = s.sets(for: exerciseID).filter(\.done).map(\.result)
            return done.isEmpty ? nil : (s.startedAt, done)
        }
    }

    /// The last set of a cardio machine before this workout, as a hint: the one with a distance
    /// or incline if that day had one.
    func lastCardio(of exerciseID: String, before session: WorkoutSession) -> SetResult? {
        for s in sessions where s.id != session.id && s.startedAt < session.startedAt {
            let done = s.sets(for: exerciseID).filter(\.done)
            if let set = done.last(where: { $0.distanceKm != nil || $0.incline != nil }) ?? done.last { return set.result }
        }
        return nil
    }

    func target(for slot: ProgramDay.Slot, now: Date = .now) -> Target {
        effect.target(for: slot, history: history(of: slot.exerciseID), increment: ExerciseLibrary.increment(for: slot.exerciseID), now: now)
    }

    /// Finished workouts as plain values for `GymCoach`.
    var done: [DoneWorkout] {
        sessions.map { s in
            DoneWorkout(date: s.startedAt, dayID: s.dayID,
                        sets: s.sets.filter(\.done).sorted { $0.index < $1.index }
                            .map { .init(exerciseID: $0.exerciseID, result: $0.result) })
        }
    }

    /// Today's plan day: the one whose muscles have gone longest without work, by what
    /// was actually logged.
    func pickDay(_ plan: [ProgramDay], now: Date = .now) -> GymCoach.DayPick? {
        // Accepted as this week's first, until it is done.
        if let start = effect.start, let day = plan.first(where: { $0.id == start.dayID }), !day.slots.isEmpty,
           !sessions.contains(where: { $0.dayID == start.dayID && $0.startedAt > start.since }) {
            return GymCoach.DayPick(day: day, reason: "First this week, as you chose")
        }
        return GymCoach.pickDay(plan, afterLast: lastDayID, status: GymCoach.status(done, now: now), now: now)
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

/// A day in your plan. The order of days is the rotation.
@Model
final class WorkoutDay {
    var id: String = UUID().uuidString
    var name: String = ""
    var order: Int = 0
    @Relationship(deleteRule: .cascade, originalName: "slots", inverse: \DaySlot.day)
    var storedSlots: [DaySlot]? = []
    var slots: [DaySlot] {
        get { storedSlots ?? [] }
        set { storedSlots = newValue }
    }

    init(id: String = UUID().uuidString, name: String, order: Int) {
        self.id = id
        self.name = name
        self.order = order
    }

    var sortedSlots: [DaySlot] { slots.sorted { $0.order < $1.order } }

    var program: ProgramDay {
        ProgramDay(id: id, title: name, slots: sortedSlots.map(\.programSlot))
    }
}

/// One exercise in a plan day, with its sets, rep range and rest.
@Model
final class DaySlot {
    var exerciseID: String = ""
    var order: Int = 0
    var sets: Int = 3
    var low: Int = 8
    var high: Int = 12
    var restSeconds: Int = 90
    var day: WorkoutDay?

    init(exerciseID: String, order: Int, prescription: Prescription, restSeconds: Int) {
        self.exerciseID = exerciseID
        self.order = order
        self.sets = prescription.sets
        self.low = prescription.low
        self.high = prescription.high
        self.restSeconds = restSeconds
    }

    var prescription: Prescription { Prescription(sets: max(1, sets), low: min(low, high), high: max(low, high)) }

    var programSlot: ProgramDay.Slot {
        ProgramDay.Slot(exerciseID: exerciseID, prescription: prescription, restSeconds: restSeconds)
    }
}

/// An exercise you added yourself.
@Model
final class CustomExercise {
    var id: String = ExerciseLibrary.customPrefix + UUID().uuidString
    var name: String = ""
    var categoryRaw: String = Exercise.Category.other.rawValue
    var measureRaw: String = Exercise.Measure.weightReps.rawValue
    var equipment: String = ""
    var notes: String = ""
    @Attribute(.externalStorage) var photo: Data?
    var createdAt: Date = Date()

    init(name: String) {
        self.name = name
    }

    var category: Exercise.Category {
        get { Exercise.Category(rawValue: categoryRaw) ?? .other }
        set { categoryRaw = newValue.rawValue }
    }

    var measure: Exercise.Measure {
        get { Exercise.Measure(rawValue: measureRaw) ?? .weightReps }
        set { measureRaw = newValue.rawValue }
    }

    var exercise: Exercise {
        let lines = notes.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return Exercise(id: id, name: name.isEmpty ? "Untitled" : name, category: category, equipment: equipment,
                        measure: measure, instructions: lines)
    }
}

/// Your settings for any exercise (for now, the weight step).
@Model
final class ExercisePreference {
    var exerciseID: String = ""
    var increment: Double = 0

    init(exerciseID: String, increment: Double) {
        self.exerciseID = exerciseID
        self.increment = increment
    }
}

enum GymSeed {
    private static let flag = "gym.planSeeded"

    /// Writes the beginner plan once, so the first launch has a plan you can then change.
    /// Deleting every day later doesn't bring it back.
    @MainActor
    static func seedPlanIfNeeded(_ context: ModelContext, force: Bool = false) {
        if !force, UserDefaults.standard.bool(forKey: flag) { return }
        let existing = (try? context.fetchCount(FetchDescriptor<WorkoutDay>())) ?? 0
        if existing == 0 { addBeginnerPlan(context) }
        if !force { UserDefaults.standard.set(true, forKey: flag) }
    }

    @MainActor
    static func addBeginnerPlan(_ context: ModelContext) {
        addDays(BeginnerProgram.days, context: context)
    }

    /// Adds days after the current ones. Nothing is removed.
    @MainActor
    static func addDays(_ templates: [ProgramDay], newIDs: Bool = false, context: ModelContext) {
        let existing = (try? context.fetch(FetchDescriptor<WorkoutDay>())) ?? []
        let start = (existing.map(\.order).max() ?? -1) + 1
        let taken = Set(existing.map(\.id))
        for (i, template) in templates.enumerated() {
            // Keep ids like "A"/"B" the first time so earlier workouts still line up with their day.
            let fresh = newIDs || taken.contains(template.id) || template.id == GymPlan.freeDayID
            let day = WorkoutDay(id: fresh ? UUID().uuidString : template.id, name: template.title, order: start + i)
            context.insert(day)
            for (j, slot) in template.slots.enumerated() {
                day.slots.append(DaySlot(exerciseID: slot.exerciseID, order: j, prescription: slot.prescription, restSeconds: slot.restSeconds))
            }
        }
        try? context.save()
    }

    /// Replaces the current plan days with `templates`. Past sessions keep their stored titles. The new
    /// days are new ones: what was decided or logged for the old "A" says nothing about this one, and
    /// a deletion still on its way to the other device can't take it along.
    @MainActor
    static func replaceDays(_ templates: [ProgramDay], context: ModelContext) {
        let existing = (try? context.fetch(FetchDescriptor<WorkoutDay>())) ?? []
        for day in existing { context.delete(day) }
        try? context.save()
        addDays(templates, newIDs: true, context: context)
    }
}

extension StaleWorkout {
    /// The workout on screen. A screen can't show one that was deleted under it.
    @MainActor
    static var onScreen: UUID?
    @MainActor
    static var liveOnScreen = false
    private static let hereKey = "gym.openedHere"
    private static let initialKey = "gym.initialSessions"
    private static let tickedKey = "gym.tickedHere"
    private static let closedKey = "gym.closedHere"

    /// When a set you tick now was done. Corrected in an old workout, it was still done then; but one that is going on
    /// here can have been closed by another device meanwhile, and then it lasts until this set.
    @MainActor
    static func tickTime(_ session: WorkoutSession, now: Date = .now) -> Date {
        liveOnScreen && onScreen == session.id ? now : session.finishedAt ?? now
    }

    /// You ticked or unticked a set on this device.
    @MainActor
    static func ticked(_ session: WorkoutSession, now: Date = .now) {
        guard !session.isFinished else { return }
        var map = UserDefaults.standard.dictionary(forKey: tickedKey) as? [String: Double] ?? [:]
        map[session.id.uuidString] = now.timeIntervalSince1970
        UserDefaults.standard.set(map, forKey: tickedKey)
        if session.putAwayAt != nil { session.putAwayAt = nil }
    }

    private static func tickedHere(_ session: WorkoutSession) -> Date? {
        (UserDefaults.standard.dictionary(forKey: tickedKey) as? [String: Double])?[session.id.uuidString].map(Date.init(timeIntervalSince1970:))
    }

    /// Takes away a workout nothing was ticked in. With iCloud on it may be going on on another device, and what is
    /// ticked there would be deleted with it. So it is only out of sight: with a ticked set it comes back by itself
    /// (`tidy`), and without one it goes for good after a month.
    @MainActor
    static func putAway(_ session: WorkoutSession, now: Date = .now, context: ModelContext) {
        clearInitial(id: session.id)
        PutOffExercises.shared.set([], of: session.id)
        guard CloudSync.mirrors else {
            settled(id: session.id)
            return context.delete(session)
        }
        session.putAwayAt = now
    }

    /// Remembers how a newly started (or reset) workout looked, so closing it untouched
    /// discards it while any ticked set, typed value or layout change stays.
    @MainActor
    static func recordInitial(_ session: WorkoutSession) {
        var map = UserDefaults.standard.dictionary(forKey: initialKey) as? [String: String] ?? [:]
        map[session.id.uuidString] = UntouchedWorkout.fingerprint(session.untouchedState)
        UserDefaults.standard.set(map, forKey: initialKey)
    }

    @MainActor
    static func isUntouched(_ session: WorkoutSession) -> Bool {
        let map = UserDefaults.standard.dictionary(forKey: initialKey) as? [String: String]
        return UntouchedWorkout.isUntouched(current: session.untouchedState, initialFingerprint: map?[session.id.uuidString])
    }

    @MainActor
    static func clearInitial(id: UUID) {
        guard var map = UserDefaults.standard.dictionary(forKey: initialKey) as? [String: String],
              map.removeValue(forKey: id.uuidString) != nil else { return }
        UserDefaults.standard.set(map, forKey: initialKey)
    }

    /// Remembers which workouts were done on this device. Another one may close them (all tidy up,
    /// and iCloud brings that here), but its Health may be off; this one then still saves them.
    @MainActor
    static func opened(_ session: WorkoutSession, isLive: Bool = true) {
        onScreen = session.id
        liveOnScreen = isLive
        // Opened to correct it: what is unticked from now on is yours to keep or throw away.
        guard !session.isFinished else {
            closedHere[session.id.uuidString] = nil
            return
        }
        openedHere.insert(session.id.uuidString)
    }

    /// Workouts that closed by themselves on this device, and when, with sets in them that nobody ticked yet.
    @MainActor
    private static var closedHere: [String: Double] {
        get { UserDefaults.standard.dictionary(forKey: closedKey) as? [String: Double] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: closedKey) }
    }

    @MainActor
    private static var openedHere: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: hereKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: hereKey) }
    }

    /// Finished or thrown away here: nothing is left to do for it.
    @MainActor
    static func settled(id: UUID) {
        openedHere.remove(id.uuidString)
        clearInitial(id: id)
        if var map = UserDefaults.standard.dictionary(forKey: tickedKey) as? [String: Double], map.removeValue(forKey: id.uuidString) != nil {
            UserDefaults.standard.set(map, forKey: tickedKey)
        }
        PutOffExercises.shared.set([], of: id)
    }

    /// Workouts done here that another device has finished meanwhile.
    @MainActor
    private static func finishedElsewhere(context: ModelContext) -> [WorkoutSession] {
        var out: [WorkoutSession] = []
        for key in openedHere {
            let id = UUID(uuidString: key) ?? UUID()
            let session = (try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })))?.first
            if let session, !session.isFinished || session.id == onScreen { continue }
            openedHere.remove(key)
            settled(id: id)
            if let session { out.append(session) }
        }
        return out
    }

    /// A workout that was closed while another device was still at it: it lasts until the last set ticked there, and
    /// what nobody ticked goes after half a day. Only from one that closed by itself: in any other, unticked sets are
    /// what you left there, also when all of them are.
    @MainActor
    private static func settleFinished(context: ModelContext, now: Date) {
        let since = now.addingTimeInterval(-3 * 86_400)
        let lately = (try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.finishedAt != nil && $0.startedAt >= since }))) ?? []
        var changed = false
        for session in lately where session.id != onScreen {
            // Later than that is no part of it: a set corrected in an old workout, when iOS closed the app over it.
            guard let end = session.finishedAt, let last = session.sets.filter(\.done).compactMap(\.loggedAt).max(),
                  last > end, last <= now, last < end.addingTimeInterval(idleElsewhere) else { continue }
            session.finishedAt = last
            changed = true
            let days = ((try? context.fetch(FetchDescriptor<WorkoutDay>())) ?? []).map(\.program)
            if let item = HealthWorkouts.item(for: session, days: days, context: context) { HealthWorkouts.replace(item) }
        }
        if CloudSync.caughtUp {
            for (key, at) in closedHere where now.timeIntervalSince1970 - at > idleElsewhere {
                closedHere[key] = nil
                let id = UUID(uuidString: key) ?? UUID()
                let session = (try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })))?.first
                guard let session, session.isFinished, session.sets.contains(where: \.done) else { continue }
                for set in session.sets where !set.done { context.delete(set) }
                changed = true
            }
        }
        if changed { try? context.save() }
    }

    @MainActor
    static func tidy(context: ModelContext, now: Date = .now) {
        // With the phone locked Health takes nothing; the next time the app opens is soon enough.
        guard UIApplication.shared.applicationState != .background else { return }
        let open = (try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.finishedAt == nil }))) ?? []
        var changed = false
        settleFinished(context: context, now: now)
        var finished = finishedElsewhere(context: context)
        var stillGoing = false, closedHere = !finished.isEmpty
        let here = openedHere
        for session in open {
            var cameBack = false
            if let away = session.putAwayAt {
                if session.sets.contains(where: \.done) {
                    // It went on elsewhere.
                    session.putAwayAt = nil
                    cameBack = true
                    changed = true
                } else {
                    if now.timeIntervalSince(away) > 30 * 86_400, CloudSync.caughtUp {
                        settled(id: session.id)
                        context.delete(session)
                        changed = true
                    }
                    continue
                }
            }
            // Another device's: it may be finished there, and this copy of it old.
            if !here.contains(session.id.uuidString), !CloudSync.caughtUp {
                stillGoing = true
                continue
            }
            let done = session.sets.filter(\.done)
            let ticks = done.map { $0.loggedAt ?? session.startedAt }
            switch decide(startedAt: session.startedAt, doneAt: ticks, now: now, onScreen: session.id == onScreen,
                          openedHere: cameBack || here.contains(session.id.uuidString), tickedHere: cameBack ? .distantFuture : tickedHere(session)) {
            case .keep:
                stillGoing = true
                continue
            case .restart:
                session.startedAt = now
                stillGoing = true
            case .discard:
                if here.contains(session.id.uuidString) { closedHere = true }
                putAway(session, now: now, context: context)
            case .finish(let at):
                if here.contains(session.id.uuidString) { closedHere = true }
                settled(id: session.id)
                // The other device may have ticked some of these: they go once it had time to say so.
                if CloudSync.mirrors { Self.closedHere[session.id.uuidString] = now.timeIntervalSince1970 } else {
                    for set in session.sets where !set.done { context.delete(set) }
                }
                session.startedAt = begin(startedAt: session.startedAt, doneAt: ticks)
                session.finishedAt = at
                finished.append(session)
            }
            changed = true
        }
        guard changed || !finished.isEmpty else { return }
        if changed { try? context.save() }
        // As when you tap Finish: the rest timer's Live Activity goes with the workout done here
        // (one still open on another device has its own), and Health gets the workout. Both
        // devices may send it: Health keeps one, by its sync identifier.
        if !stillGoing || (closedHere && onScreen == nil) { RestLive.end() }
        let days = ((try? context.fetch(FetchDescriptor<WorkoutDay>())) ?? []).map(\.program)
        for session in finished {
            if let item = HealthWorkouts.item(for: session, days: days, context: context) { HealthWorkouts.save(item) }
        }
    }
}
