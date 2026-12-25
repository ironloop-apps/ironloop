import Foundation
import SwiftData

/// Everything you've logged, as short lines Claude can read. The Vault isn't here and must never be:
/// it has its own encrypted store that this code doesn't touch. Emergency contacts, insurance and
/// phone numbers are left out too.
@MainActor
enum AskSource {
    static let areas = ["gym", "body", "habits", "meds", "health", "medCabinet", "emergency", "dues", "meals", "recipes", "homeCabinet", "countdowns", "goals", "lists"]

    /// The answer and the entries it rests on.
    static func ask(_ question: String, context: ModelContext, notify: Bool = true, persist: Bool = true) async throws -> (answer: String, used: [AskEntry]) {
        let all = entries(context)
        let sent = AskLogic.fit(all)
        let coverage = AskLogic.coverage(all: all, sent: sent, areas: areas, stamp: AskStamp.day)
        let a = try await ServerAPI.ask(question, entries: sent, coverage: coverage, notify: notify, persist: persist)
        return (a.answer, a.used.compactMap { id in sent.first { $0.id == id } })
    }

    static func resolve(_ answer: ServerAPI.AskAnswer, context: ModelContext) -> (answer: String, used: [AskEntry]) {
        let all = entries(context)
        let sent = AskLogic.fit(all)
        return (answer.answer, answer.used.compactMap { id in sent.first { $0.id == id } })
    }

    static func entries(_ context: ModelContext, now: Date = .now) -> [AskEntry] {
        func all<T: PersistentModel>(_ d: FetchDescriptor<T>) -> [T] { (try? context.fetch(d)) ?? [] }
        let cal = Calendar.current
        var out: [AskEntry] = []
        func add(_ id: String, _ area: String, _ date: Date?, _ text: String) {
            out.append(AskEntry(id: id, area: area, date: date, text: String(text.prefix(600))))
        }
        func rupees(_ v: Double) -> String { "₹\(Int(safe: v.rounded()))" }

        // Gym
        let unit = WeightUnit.current
        for (i, s) in all(FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])).filter(\.isFinished).enumerated() {
            let done = Dictionary(grouping: s.sets.filter(\.done), by: \.exerciseID)
            let lines = done.map { id, sets -> String in
                let e = ExerciseLibrary.exercise(id)
                let name = e?.name ?? id
                let parts = sets.sorted { $0.index < $1.index }.map { set -> String in
                    if e?.measure == .seconds { return "\(set.reps) s" }
                    if e?.measure == .minutes { return CardioFormat.line(minutes: set.reps, km: set.distanceKm, incline: set.incline) }
                    return set.weight > 0 ? "\(unit.format(set.weight))×\(set.reps)" : "\(set.reps) reps"
                }
                return "\(name): \(parts.joined(separator: ", "))"
            }.sorted()
            let minutes = s.finishedAt.map { max(1, Int($0.timeIntervalSince(s.startedAt) / 60)) } ?? 0
            add("gym\(i)", "gym", s.startedAt, "Workout \(s.title), \(minutes) min. \(lines.joined(separator: "; "))")
        }
        for d in all(FetchDescriptor<WorkoutDay>(sortBy: [SortDescriptor(\.order)])) {
            let names = d.sortedSlots.compactMap { ExerciseLibrary.exercise($0.exerciseID)?.name }
            add("plan-\(d.order)", "gym", nil, "Plan day \(d.name): \(names.joined(separator: ", "))")
        }

        for (i, r) in all(FetchDescriptor<BodyReading>(sortBy: [SortDescriptor(\.date, order: .reverse)])).enumerated() {
            add("body\(i)", "body", r.date, "\(r.kind.title) \(BodyLogic.display(r.kind, value: r.value, value2: r.value2)) \(r.kind.unit)")
        }

        // Habits: one line per habit per month.
        let ticks = HabitCheck.standing(all(FetchDescriptor<HabitCheck>()), all(FetchDescriptor<HabitUndo>()))
        let checks = Dictionary(grouping: ticks, by: \.habitID)
        for (i, h) in all(FetchDescriptor<Habit>()).enumerated() {
            let days = h.weekdays.isEmpty ? "every day" : "on " + h.weekdays.map { cal.shortWeekdaySymbols[max(0, min(6, $0 - 1))] }.joined(separator: ", ")
            add("habit\(i)", "habits", nil, "Habit \(h.name), \(days)\(h.archived ? ", archived" : ""), since \(AskStamp.day(h.createdAt))")
            let months = Dictionary(grouping: checks[h.id] ?? []) { cal.dateInterval(of: .month, for: $0.day)?.start ?? $0.day }
            for (m, c) in months {
                let list = Set(c.map { cal.component(.day, from: $0.day) }).sorted().map(String.init).joined(separator: ", ")
                add("habit\(i)-\(AskStamp.day(m))", "habits", c.map(\.day).max(), "\(h.name) done in \(m.formatted(.dateTime.month(.wide).year())) on days: \(list)")
            }
        }

        // Medicines
        let meds = all(FetchDescriptor<Medication>())
        let names = Dictionary(meds.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        for (i, m) in meds.enumerated() {
            let times = m.times.sorted().map { String(format: "%02d:%02d", $0 / 60, $0 % 60) }.joined(separator: ", ")
            let days = m.weekdays.isEmpty ? "every day" : "on " + m.weekdays.map { cal.shortWeekdaySymbols[max(0, min(6, $0 - 1))] }.joined(separator: ", ")
            var t = "Medicine \(m.name) \(m.dose), \(days) at \(times), \(m.isActive ? "current" : "stopped"), since \(AskStamp.day(m.startDate))"
            if let e = m.endDate { t += ", until \(AskStamp.day(e))" }
            if let s = m.stock { t += ", \(s) left" }
            if !m.instructions.isEmpty { t += ". \(m.instructions)" }
            add("med\(i)", "meds", nil, t)
        }
        let doses = SyncLogic.single(DoseLog.standing(all(FetchDescriptor<DoseLog>(sortBy: [SortDescriptor(\.scheduledFor, order: .reverse)])),
                                                      all(FetchDescriptor<DoseUndo>())),
                                     key: { ReminderPlan.doseKey($0.medicationID, $0.scheduledFor) },
                                     score: { SyncLogic.doseScore(taken: $0.takenAt != nil, skipped: $0.skipped) })
        for (i, d) in doses.prefix(1500).enumerated() {
            guard let n = names[d.medicationID] else { continue }
            if let at = d.takenAt {
                add("dose\(i)", "meds", at, "Took \(n) (due \(AskStamp.time(d.scheduledFor)))")
            } else if d.skipped {
                add("dose\(i)", "meds", d.scheduledFor, "Skipped \(n)")
            }
        }

        for (i, r) in all(FetchDescriptor<LabResult>(sortBy: [SortDescriptor(\.date, order: .reverse)])).enumerated() {
            let v = r.value.map { "\(LabLogic.format($0)) \(r.unit)" + (r.text.isEmpty ? "" : ", \(r.text)") } ?? r.text
            let range = LabLogic.range(low: r.low, high: r.high)
            add("lab\(i)", "health", r.date, "Lab \(r.name): \(v)" + (range.isEmpty ? "" : " (printed range \(range))"))
        }

        for (i, r) in all(FetchDescriptor<LabReport>(sortBy: [SortDescriptor(\.date, order: .reverse)])).enumerated() where !r.remarks.isEmpty {
            add("report\(i)", "health", r.date, "Written in the \(r.lab.isEmpty ? "" : r.lab + " ")report: \(r.remarks.prefix(1500))")
        }

        for (i, c) in all(FetchDescriptor<CabinetItem>()).enumerated() {
            var t = "\(c.name), \(c.quantity) \(c.unit)"
            if let e = c.expiry { t += ", expires \(AskStamp.day(e))" }
            if !c.location.isEmpty { t += ", kept in \(c.location)" }
            if !c.usedFor.isEmpty { t += ", for \(c.usedFor)" }
            add("item\(i)", c.kind == .medical ? "medCabinet" : "homeCabinet", nil, t)
        }

        if let e = EmergencyInfo.merged(all(FetchDescriptor<EmergencyInfo>())) {
            let parts = [("Blood group", e.bloodGroup), ("Allergies", e.allergies), ("Conditions", e.conditions)].filter { !$0.1.isEmpty }
            if !parts.isEmpty { add("card", "emergency", nil, parts.map { "\($0.0): \($0.1)" }.joined(separator: ". ")) }
        }

        for (i, d) in all(FetchDescriptor<DueItem>()).enumerated() {
            let due = d.current(now: now).due
            var t: String
            switch d.kind {
            case .bill: t = "Bill \(d.name), next due \(AskStamp.day(due))"
            case .renewal: t = "Renewal \(d.name), next on \(AskStamp.day(due))"
            case .warranty: t = "Warranty \(d.name), ends \(AskStamp.day(d.date))"
            }
            if d.kind != .warranty { t += ", \(d.repeatRule.title.lowercased())" }
            if let a = d.amount { t += ", usually \(rupees(a))" }
            if d.autoPays { t += ", paid automatically" } else if let p = d.paidAt { t += ", last marked paid \(AskStamp.day(p))" }
            add("due\(i)", "dues", d.kind == .warranty ? d.date : due, t)
        }

        for (i, m) in all(FetchDescriptor<Meal>(sortBy: [SortDescriptor(\.date, order: .reverse)])).enumerated() {
            let n = MealLogic.line(m.nutrition)
            let foods = m.items.map { [$0.amount, $0.name].filter { !$0.isEmpty }.joined(separator: " ") }.joined(separator: ", ")
            add("meal\(i)", "meals", m.date, "\(m.eaten ? "Ate" : "Planned") \(m.slot.rawValue): \(m.title)"
                + (foods.isEmpty ? "" : " [\(foods)]") + (n.isEmpty ? "" : ", \(n)"))
        }
        for (i, r) in all(FetchDescriptor<Recipe>(sortBy: [SortDescriptor(\.title)])).enumerated() {
            var t = "Recipe \(r.title), serves \(r.servings)"
            if let m = r.minutes { t += ", \(m) min" }
            t += ", cooked \(r.timesCooked) times"
            if let l = r.lastCooked { t += ", last on \(AskStamp.day(l))" }
            add("recipe\(i)", "recipes", nil, t + ". Needs: " + r.ingredients.map(\.name).joined(separator: ", "))
        }

        for (i, c) in all(FetchDescriptor<Countdown>()).enumerated() {
            add("count\(i)", "countdowns", c.date, c.since ? "Since \(c.title)" : c.title)
        }
        let progress = GoalProgress(sessions: all(FetchDescriptor<WorkoutSession>()), habits: all(FetchDescriptor<Habit>()),
                                    checks: ticks, body: all(FetchDescriptor<BodyReading>()))
        for (i, g) in all(FetchDescriptor<Goal>()).enumerated() {
            var t = "Goal \(g.shownTitle), \(Int((min(1, max(0, progress.fraction(g))) * 100).rounded()))% there"
            if let d = g.deadline { t += ", by \(AskStamp.day(d))" }
            if let c = g.completedAt { t += ", reached \(AskStamp.day(c))" }
            add("goal\(i)", "goals", nil, t)
        }

        let lists = Dictionary(all(FetchDescriptor<CaptureList>()).map { ($0.key, $0.name) }, uniquingKeysWith: { a, _ in a })
        for (i, c) in all(FetchDescriptor<CaptureItem>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])).prefix(400).enumerated() {
            var t = "\(lists[c.bucketRaw] ?? "Inbox"): \(c.text)\(c.done ? " (done)" : "")"
            if let r = c.remindAt { t += ", reminder \(AskStamp.time(r))" }
            add("list\(i)", "lists", c.createdAt, t)
        }
        return out
    }
}
