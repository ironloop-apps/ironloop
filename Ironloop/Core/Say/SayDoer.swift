import Foundation
import SwiftData
import UIKit

/// Writes what was decided, each thing through its own module: the same functions its buttons call,
/// so stock, sync, Apple Health, reminders and undo are the same as when done by hand.
@MainActor
enum SayDoer {
    enum Result {
        case done(SayRef)
        /// Meanwhile so, here or on another device.
        case already(String)
        case failed
    }

    private static func one<T: PersistentModel>(_ d: FetchDescriptor<T>, _ context: ModelContext) -> T? { (try? context.fetch(d))?.first }

    static func meal(_ id: UUID, _ c: ModelContext) -> Meal? { one(FetchDescriptor(predicate: #Predicate<Meal> { $0.id == id }), c) }
    static func med(_ id: UUID, _ c: ModelContext) -> Medication? { one(FetchDescriptor(predicate: #Predicate<Medication> { $0.id == id }), c) }
    static func session(_ id: UUID, _ c: ModelContext) -> WorkoutSession? { one(FetchDescriptor(predicate: #Predicate<WorkoutSession> { $0.id == id }), c) }
    static func reading(_ id: UUID, _ c: ModelContext) -> BodyReading? { one(FetchDescriptor(predicate: #Predicate<BodyReading> { $0.id == id }), c) }
    static func bill(_ id: UUID, _ c: ModelContext) -> DueItem? { one(FetchDescriptor(predicate: #Predicate<DueItem> { $0.id == id }), c) }
    static func item(_ id: UUID, _ c: ModelContext) -> CaptureItem? { one(FetchDescriptor(predicate: #Predicate<CaptureItem> { $0.id == id }), c) }
    static func countdown(_ id: UUID, _ c: ModelContext) -> Countdown? { one(FetchDescriptor(predicate: #Predicate<Countdown> { $0.id == id }), c) }
    static func stock(_ id: UUID, _ c: ModelContext) -> CabinetItem? { one(FetchDescriptor(predicate: #Predicate<CabinetItem> { $0.id == id }), c) }

    /// `beside`: what the same sentence has already logged. Its exercises make one workout.
    static func perform(_ action: SayAction, said: Date, beside: [SayRef] = [], context: ModelContext) -> Result {
        switch action {
        case let .meal(title, slot, date, eaten):
            let m = Meal(title: title, slot: slot, date: date, eaten: eaten)
            m.servings = max(1, one(FetchDescriptor<MealProfile>(), context)?.people ?? 1)
            context.insert(m)
            guard save(context) else { return .failed }
            estimate(m, context)
            return .done(.meal(m.id))
        case let .mealEaten(id):
            guard let m = meal(id, context) else { return .failed }
            guard !m.eaten else { return .already("Already marked eaten") }
            let was = m.date
            MealActions.markEaten(m, context: context, now: said)
            return .done(.mealEaten(id, was: was))
        case let .dose(id, time, at, what):
            guard let med = Self.med(id, context) else { return .failed }
            let before = DoseLog.counting(DoseLog.standing(from: time, context: context).filter { $0.medicationID == id && $0.scheduledFor == time })
            let wasTaken = before?.takenAt != nil
            // Marked meanwhile, by a widget or on another device: never a second time.
            if what == .take, wasTaken { return .already("Already marked taken") }
            let tap: MedActions.Action = switch what {
            case .take: .take
            case .skip: .skip
            case .undo: .undo
            }
            // Refused when the dose was undone after the time said: then this is the later word.
            guard MedActions.apply(tap, med: med, scheduled: time, when: at, context: context)
                    || MedActions.apply(tap, med: med, scheduled: time, context: context) else { return .already("Nothing changed") }
            return .done(.dose(med: id, time: time, what, wasTaken: wasTaken))
        case let .workout(w):
            return workout(w, beside: beside, context: context)
        case let .body(kind, value, value2, date):
            let r = BodyReading(kind: kind, value: value, value2: value2, date: date)
            context.insert(r)
            return save(context) ? .done(.body(r.id)) : .failed
        case let .habit(id, day):
            guard HabitSync.set(id, day: day, done: true, context: context) else { return .failed }
            HabitNotifier.reschedule(context: context)
            return .done(.habit(id, day: day))
        case let .bill(id, due, paidAt):
            guard let item = bill(id, context) else { return .failed }
            let now = item.current()
            guard now.status != .paid, Calendar.current.isDate(now.due, inSameDayAs: due) else { return .already("Already marked paid") }
            DueActions.markPaid(item, due: due, at: paidAt, context: context)
            syncCalendar(context)
            return .done(.bill(id, due: due))
        case let .shopping(name):
            guard let item = Shopping.entry(name, context: context) else { return .already("Already on the shopping list") }
            return .done(.item(item.id))
        case let .gotIt(ids):
            let items = ids.compactMap { item($0, context) }.filter { !$0.done }
            guard !items.isEmpty else { return .already("Already off the list") }
            for i in items { i.done = true }
            guard save(context) else { return .failed }
            CaptureNotifier.reschedule(context: context)
            return .done(.gotIt(items.map(\.id)))
        case let .note(text, list, remindAt):
            let lists = (try? context.fetch(FetchDescriptor<CaptureList>())) ?? []
            let note = CaptureItem(text: text, list: lists.contains { $0.key == list } ? list : CaptureBucket.inbox.rawValue)
            note.createdAt = said
            // Its time may have passed while the question was open.
            note.remindAt = remindAt.flatMap { $0 > .now ? $0 : nil }
            context.insert(note)
            guard save(context) else { return .failed }
            CaptureNotifier.reschedule(context: context)
            return .done(.item(note.id))
        case let .countdown(title, date, since, yearly):
            let c = Countdown(title: title, date: yearly ? CountdownLogic.nextYearly(date) : date, since: since, symbol: CountdownLogic.symbol(for: title))
            c.yearly = yearly && !since
            context.insert(c)
            return save(context) ? .done(.countdown(c.id)) : .failed
        case let .sinceAgain(id, date):
            guard let c = countdown(id, context) else { return .failed }
            let was = c.date
            c.date = date
            return save(context) ? .done(.sinceAgain(id, was: was)) : .failed
        case let .stock(id, by):
            guard let i = stock(id, context) else { return .failed }
            let before = i.quantity
            CabinetActions.change(i, by: by, context: context)
            CabinetNotifier.reschedule(context: context)
            return .done(.stock(id, by: i.quantity - before))
        case let .refill(id, by):
            guard let m = med(id, context) else { return .failed }
            MedActions.refill(m, by: by, context: context)
            return .done(.refill(id, by: by))
        }
    }

    /// Takes it back the way the module itself does. False when what it was about is gone.
    static func undo(_ ref: SayRef, context: ModelContext) -> Bool {
        switch ref {
        case let .meal(id):
            guard let m = meal(id, context) else { return false }
            context.delete(m)
            return save(context)
        case let .mealEaten(id, was):
            guard let m = meal(id, context) else { return false }
            MealActions.markNotEaten(m, planned: was, context: context)
            return true
        case let .dose(id, time, what, wasTaken):
            guard let med = Self.med(id, context) else { return false }
            if what != .undo { MedActions.apply(.undo, med: med, scheduled: time, context: context) }
            if wasTaken { MedActions.apply(.take, med: med, scheduled: time, context: context) }
            return true
        case let .workout(id, exercise, sets):
            return undoWorkout(id, exercise, sets, context)
        case let .body(id):
            guard let r = reading(id, context) else { return false }
            context.delete(r)
            return save(context)
        case let .habit(id, day):
            guard HabitSync.set(id, day: day, done: false, context: context) else { return false }
            HabitNotifier.reschedule(context: context)
            return true
        case let .bill(id, due):
            guard let item = bill(id, context) else { return false }
            DueActions.markUnpaid(item, due: due, context: context)
            syncCalendar(context)
            return true
        case let .item(id):
            guard let i = item(id, context) else { return false }
            context.delete(i)
            guard save(context) else { return false }
            CaptureNotifier.reschedule(context: context)
            return true
        case let .gotIt(ids):
            for i in ids.compactMap({ item($0, context) }) { i.done = false }
            guard save(context) else { return false }
            CaptureNotifier.reschedule(context: context)
            return true
        case let .countdown(id):
            guard let c = countdown(id, context) else { return false }
            context.delete(c)
            return save(context)
        case let .sinceAgain(id, was):
            guard let c = countdown(id, context) else { return false }
            c.date = was
            return save(context)
        case let .stock(id, by):
            guard let i = stock(id, context) else { return false }
            CabinetActions.change(i, by: -by, context: context)
            CabinetNotifier.reschedule(context: context)
            return true
        case let .refill(id, by):
            guard let m = med(id, context) else { return false }
            MedActions.refill(m, by: -by, context: context)
            return true
        }
    }

    /// Whether what a row logged is still there: it can be deleted in its own form.
    static func exists(_ ref: SayRef, context: ModelContext) -> Bool {
        switch ref {
        case let .meal(id): meal(id, context) != nil
        case let .workout(id, _, _): session(id, context) != nil
        case let .body(id): reading(id, context) != nil
        case let .item(id): item(id, context) != nil
        case let .countdown(id): countdown(id, context) != nil
        case .mealEaten, .dose, .habit, .bill, .gotIt, .sinceAgain, .stock, .refill: true
        }
    }

    private static func save(_ context: ModelContext) -> Bool {
        do { try context.save(); return true } catch { return false }
    }

    /// As after typing a meal in: the numbers follow, and are asked for again later if they can't be
    /// had now.
    private static func estimate(_ m: Meal, _ context: ModelContext) {
        guard ServerConfig.isConfigured || SayEngine.isTesting else { return }
        Task { _ = await MealEstimator.shared.run(m, context: context, notify: false, persist: false) }
    }

    /// iOS can only ask for the calendar while the app is in front.
    private static func syncCalendar(_ context: ModelContext) {
        let ask = UIApplication.shared.applicationState == .active
        Task { await DueCalendar.sync(context: context, ask: ask) }
    }

    // MARK: Gym

    private static func plan(_ context: ModelContext) -> [ProgramDay] {
        ((try? context.fetch(FetchDescriptor<WorkoutDay>())) ?? []).map(\.program)
    }

    private static func workout(_ w: SayWorkout, beside: [SayRef], context: ModelContext) -> Result {
        guard let exercise = ExerciseLibrary.exercise(w.exerciseID) else { return .failed }
        let mates = beside.compactMap { ref -> WorkoutSession? in
            if case let .workout(id, _, _) = ref { return Self.session(id, context) } else { return nil }
        }
        let session: WorkoutSession
        var isNew = false
        var old: HealthWorkouts.Item?
        if w.intoOpen {
            let open = (try? context.fetch(FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.finishedAt == nil }, sortBy: [SortDescriptor(\.startedAt, order: .reverse)]))) ?? []
            guard let first = open.first else {
                // Finished meanwhile: on its own, then.
                var alone = w
                alone.intoOpen = false
                return workout(alone, beside: beside, context: context)
            }
            session = first
        } else if let mate = mates.first(where: { $0.finishedAt == w.end }) {
            // "Squats and 20 minutes on the treadmill" was one visit, that much longer.
            old = HealthWorkouts.item(for: mate, days: plan(context), context: context)
            mate.startedAt = mate.startedAt.addingTimeInterval(-w.duration)
            mate.title = "Workout"
            session = mate
        } else {
            let s = WorkoutSession(dayID: GymPlan.freeDayID, startedAt: w.end.addingTimeInterval(-w.duration))
            s.title = exercise.name
            s.finishedAt = w.end
            context.insert(s)
            session = s
            isNew = true
        }
        let start = session.sets(for: w.exerciseID).count
        var added: [LoggedSet] = []
        for i in 0..<max(1, w.sets) {
            let set = LoggedSet(exerciseID: w.exerciseID, index: start + i, weight: w.weight, reps: w.reps)
            set.distanceKm = w.km
            set.incline = w.incline
            set.done = true
            set.loggedAt = w.end
            session.sets.append(set)
            added.append(set)
        }
        if !session.order.contains(w.exerciseID) { session.order.append(w.exerciseID) }
        if !w.intoOpen { spread(session) }
        guard save(context) else { return .failed }
        if session.isFinished, let item = HealthWorkouts.item(for: session, days: plan(context), context: context) {
            if isNew { HealthWorkouts.save(item) } else if item != old { HealthWorkouts.replace(item) }
        }
        return .done(.workout(session.id, exercise: w.exerciseID, sets: added.map(\.id)))
    }

    /// When each set ended, as for a workout logged afterwards by hand.
    private static func spread(_ session: WorkoutSession) {
        guard let end = session.finishedAt else { return }
        let done = session.exerciseIDs.flatMap { session.sets(for: $0) }.filter(\.done)
        let cardio = done.map { set -> Double? in
            ExerciseLibrary.exercise(set.exerciseID).flatMap(CardioMachine.of) == nil ? nil : Double(set.reps)
        }
        for (set, offset) in zip(done, WorkoutSplit.spread(cardioMinutes: cardio, over: end.timeIntervalSince(session.startedAt))) {
            set.loggedAt = session.startedAt.addingTimeInterval(offset)
        }
    }

    private static func undoWorkout(_ id: UUID, _ exercise: String, _ sets: [UUID], _ context: ModelContext) -> Bool {
        guard let session = Self.session(id, context) else { return false }
        let gone = Set(sets), left = session.sets.filter { !gone.contains($0.id) }
        // The last of it: the workout goes, out of Apple Health too. An open one stays open.
        if left.isEmpty, session.isFinished {
            HealthWorkouts.remove(id: session.id)
            StaleWorkout.settled(id: session.id)
            context.delete(session)
            return save(context)
        }
        for set in session.sets where gone.contains(set.id) { context.delete(set) }
        session.sets = left
        if !left.contains(where: { $0.exerciseID == exercise }) { session.order.removeAll { $0 == exercise } }
        guard save(context) else { return false }
        if session.isFinished, let item = HealthWorkouts.item(for: session, days: plan(context), context: context) { HealthWorkouts.replace(item) }
        return true
    }
}
