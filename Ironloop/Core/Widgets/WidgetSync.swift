import Foundation
import SwiftData
import WidgetKit

/// Keeps the widgets' snapshot in step with the database: after every save (debounced),
/// when the app comes up or goes away, and after iCloud brings in changes.
@MainActor
enum WidgetSync {
    /// The app's container; intents that run before the app's UI use the shared one.
    static var container: ModelContainer?
    private static var observer: NSObjectProtocol?
    private static var pending: Task<Void, Never>?

    static var context: ModelContext { (container ?? IntentStore.container).mainContext }

    static func start(container: ModelContainer) {
        self.container = container
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { soon() }
        }
    }

    /// Refreshes shortly, so a burst of saves makes one snapshot.
    static func soon() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            refresh()
        }
    }

    /// Applies any taps queued by the widgets, then rewrites the snapshot.
    static func refresh(now: Date = .now) {
        pending?.cancel()
        let ctx = context
        let queued = WidgetStore.drain()
        for action in queued {
            apply(action, context: ctx)
        }
        if WidgetStore.write(snapshot(context: ctx, now: now)) || !queued.isEmpty {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    // MARK: Building the snapshot

    static func snapshot(context ctx: ModelContext, now: Date = .now) -> WidgetSnapshot {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        var s = WidgetSnapshot(made: now)

        // Meds: the next week of doses, as on the Meds screen, so the widget stays right if the app isn't opened for days.
        let meds = ((try? ctx.fetch(FetchDescriptor<Medication>())) ?? []).filter(\.isActive)
        // Last night's late dose can still be taken just after midnight.
        let lastNight = now.addingTimeInterval(-DoseWindow.grace)
        let from = min(today, lastNight)
        let logs = (try? ctx.fetch(FetchDescriptor<DoseLog>(predicate: #Predicate { $0.scheduledFor >= from }))) ?? []
        s.hasMeds = !meds.isEmpty
        for day in (-1..<WidgetSnapshot.horizonDays).compactMap({ cal.date(byAdding: .day, value: $0, to: today) }) {
            for m in meds {
                for t in m.schedule.doses(on: day) where t >= m.createdAt.addingTimeInterval(-60) && (t >= today || t > lastNight) {
                    let log = DoseLog.counting(logs.filter { $0.medicationID == m.id && $0.scheduledFor == t })
                    s.doses.append(.init(medID: m.id, name: m.name, amount: m.dose, time: t,
                                         taken: log?.takenAt != nil, skipped: log?.skipped ?? false))
                }
            }
        }
        s.doses.sort { $0.time < $1.time }

        // Gym: the workout in progress, else the next plan day.
        let sessions = (try? ctx.fetch(FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)]))) ?? []
        let days = ((try? ctx.fetch(FetchDescriptor<WorkoutDay>(sortBy: [SortDescriptor(\.order)]))) ?? []).map(\.program)
        let history = GymHistory(sessions)
        s.gym.hasPlan = !days.isEmpty
        s.gym.lastWorkout = sessions.first { $0.isFinished }?.startedAt
        if let open = sessions.first(where: { !$0.isFinished }) {
            s.gym.inProgress = true
            s.gym.title = WorkoutView.title(of: open, days: days)
            s.gym.setsDone = open.sets.filter(\.done).count
            s.gym.setsTotal = open.sets.count
            s.gym.exercises = open.exerciseIDs.compactMap { ExerciseLibrary.exercise($0)?.name }
        } else if let pick = history.pickDay(days, now: now) {
            let next = pick.day
            s.gym.title = next.title
            s.gym.reason = pick.reason
            s.gym.exercises = next.slots.compactMap { ExerciseLibrary.exercise($0.exerciseID)?.name }
            s.gym.minutes = GymPlan.estimatedMinutes(next)
        }

        // Habits: the last week of ticks is plenty for "done today".
        let weekAgo = cal.date(byAdding: .day, value: -7, to: today) ?? today
        let checks = (try? ctx.fetch(FetchDescriptor<HabitCheck>(predicate: #Predicate { $0.day >= weekAgo }))) ?? []
        let habits = ((try? ctx.fetch(FetchDescriptor<Habit>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []).filter { !$0.archived }
        s.habits = habits.map { h in
            .init(id: h.id, name: h.name, symbol: h.symbol, weekdays: h.weekdays,
                  doneDays: checks.filter { $0.habitID == h.id }.map(\.day))
        }

        // Dues: each bill or renewal's current due date.
        let dues = ((try? ctx.fetch(FetchDescriptor<DueItem>())) ?? []).filter { $0.kind != .warranty }
        s.dues = dues.map { d in
            let (due, status) = d.current(now: now)
            let paid = status == .paid
            // The cycle after a paid one, so the widget can move on at midnight without the app.
            var next: Date?
            if paid || d.autoPays, let after = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: due)) {
                let n = d.rule.currentDue(now: after, paidFor: d.paidCycle)
                if n > due { next = n }
            }
            return .init(id: d.id, name: d.name, symbol: d.kind.symbol, due: due,
                         paid: paid, amount: d.amount, nextDue: next, autoPays: d.autoPays)
        }

        let countdowns = (try? ctx.fetch(FetchDescriptor<Countdown>(sortBy: [SortDescriptor(\.date)]))) ?? []
        s.countdowns = countdowns.map { .init(id: $0.id, title: $0.title, symbol: $0.symbol, date: $0.date, since: $0.since, yearly: $0.yearly) }

        // Capture lists with their open items, newest first as in Capture.
        let lists = (try? ctx.fetch(FetchDescriptor<CaptureList>(sortBy: [SortDescriptor(\.order)]))) ?? []
        let open = (try? ctx.fetch(FetchDescriptor<CaptureItem>(predicate: #Predicate { !$0.done },
                                                               sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))) ?? []
        let keys = Set(lists.map(\.key))
        s.lists = lists.map { l in
            // Items whose list was deleted show in Inbox, as in Capture.
            let items = open.filter { $0.bucketRaw == l.key || (l.isInbox && !keys.contains($0.bucketRaw)) }
            return .init(key: l.key, name: l.name, symbol: l.symbol,
                         items: items.prefix(20).map { .init(id: $0.id, text: $0.text, remindAt: $0.remindAt) })
        }

        let dayAfter = cal.date(byAdding: .day, value: WidgetSnapshot.horizonDays, to: today) ?? today
        let meals = (try? ctx.fetch(FetchDescriptor<Meal>(predicate: #Predicate { $0.date >= today && $0.date < dayAfter }))) ?? []
        let eating = (try? ctx.fetch(FetchDescriptor<MealProfile>()))?.first
        s.meals = .init(items: meals.sorted { (cal.startOfDay(for: $0.date), $0.slot.order, $0.date) < (cal.startOfDay(for: $1.date), $1.slot.order, $1.date) }
            .map { .init(id: $0.id, slot: $0.slot.title, title: $0.title, date: $0.date, eaten: $0.eaten, kcal: $0.kcal, protein: $0.protein) },
                        kcalTarget: eating?.kcalTarget, proteinTarget: eating?.proteinTarget)

        if let r = AirService.cached() {
            let (desc, symbol) = WeatherCode.describe(r.weatherCode)
            s.air = .init(place: r.place, fetchedAt: r.fetchedAt, aqi: r.aqi, level: r.category?.rawValue, category: r.category?.title,
                          temperature: r.temperature, high: r.todayHigh, low: r.todayLow, symbol: symbol, summary: desc)
        }
        return s
    }

    // MARK: Taps from widgets

    static func apply(_ action: WidgetAction, context ctx: ModelContext) {
        let cal = Calendar.current
        switch action {
        case let .takeDose(medID, time, _):
            if let med = try? ctx.fetch(FetchDescriptor<Medication>(predicate: #Predicate { $0.id == medID })).first {
                MedActions.apply(.take, med: med, scheduled: time, context: ctx)
            }
        case let .takeDue(at):
            takeDue(at: at, context: ctx)
        case let .habit(id, day, done):
            let d = cal.startOfDay(for: day)
            let checks = (try? ctx.fetch(FetchDescriptor<HabitCheck>(predicate: #Predicate { $0.habitID == id }))) ?? []
            let today = checks.filter { cal.isDate($0.day, inSameDayAs: d) }
            if done, today.isEmpty { ctx.insert(HabitCheck(habitID: id, day: d)) }
            if !done { for c in today { ctx.delete(c) } }
            try? ctx.save()
            HabitNotifier.reschedule(context: ctx)
        case let .itemDone(id):
            if let item = try? ctx.fetch(FetchDescriptor<CaptureItem>(predicate: #Predicate { $0.id == id })).first {
                item.done = true
                try? ctx.save()
                CaptureNotifier.reschedule(context: ctx)
            }
        case let .mealEaten(id):
            if let m = try? ctx.fetch(FetchDescriptor<Meal>(predicate: #Predicate { $0.id == id })).first, !m.eaten {
                MealActions.markEaten(m, context: ctx)
            }
        }
    }

    /// Marks every dose due now (see `MedLogic.dueNow`) as taken. Returns what it marked,
    /// and today's missed doses it left alone.
    @discardableResult
    static func takeDue(at now: Date = .now, context ctx: ModelContext) -> (taken: [MedLogic.Marked], missed: [MedLogic.Marked]) {
        let meds = ((try? ctx.fetch(FetchDescriptor<Medication>())) ?? []).filter(\.isActive)
        let logs = (try? ctx.fetch(FetchDescriptor<DoseLog>())) ?? []
        var marked: [MedLogic.Marked] = [], missed: [MedLogic.Marked] = []
        func logged(_ med: Medication, _ t: Date) -> Bool {
            logs.contains { $0.medicationID == med.id && $0.scheduledFor == t && ($0.takenAt != nil || $0.skipped) }
        }
        for med in meds {
            missed += med.schedule.doses(on: now)
                .filter { DoseWindow.isMissed($0, at: now) && $0 >= med.createdAt.addingTimeInterval(-60) && !logged(med, $0) }
                .map { .init(name: med.name, time: $0) }
            for t in MedLogic.dueNow(med.schedule, addedAt: med.createdAt, now: now) {
                if logged(med, t) { continue }
                // Same path as the Meds screen: stock, shopping list, snoozes and notifications stay in step.
                MedActions.apply(.take, med: med, scheduled: t, context: ctx)
                marked.append(.init(name: med.name, time: t))
            }
        }
        return (marked, missed)
    }
}

/// What the widget buttons do when the system runs them in the app.
@MainActor
enum WidgetActions {
    static func perform(_ action: WidgetAction) {
        WidgetSync.apply(action, context: WidgetSync.context)
        WidgetSync.refresh()
    }
}
