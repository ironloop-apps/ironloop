import Foundation

/// A finished workout with what the plan asked for at the time.
struct WeekWorkout: Hashable {
    let date: Date
    let dayID: String
    var minutes: Double = 0
    /// Ticked sets only.
    let sets: [DoneWorkout.DoneSet]
    /// Exercise → sets, as the plan stood when it was started. Empty for older workouts.
    var planned: [String: Int] = [:]

    func done(_ id: String) -> [SetResult] { sets.filter { $0.exerciseID == id }.map(\.result) }
}

/// One proposed change for the coming week, with its reason in plain words. Nothing happens before
/// it is accepted.
struct WeekChange: Codable, Hashable, Identifiable {
    enum Kind: String, Codable {
        /// Everything about a tenth lighter and a set less, for this week only.
        case deload
        /// One lift: about a tenth lighter, the same weight again, or a bigger step up.
        case lighter, hold, heavier
        /// The plan itself: another exercise, fewer sets, a shorter day, an exercise taken out.
        case swap, fewerSets, shorter, drop
        /// Which day the week begins with.
        case start
    }

    enum State: String, Codable { case open, used, left }

    struct Cut: Codable, Hashable {
        var exerciseID: String
        var from: Int
        var to: Int
    }

    /// How a slot was, so that taking the change back restores it.
    struct Slot: Codable, Hashable {
        var sets: Int
        var low: Int
        var high: Int
        var rest: Int
        var order: Int
    }

    var kind: Kind
    var dayID: String?
    var exerciseID: String?
    /// The replacement, for a swap.
    var other: String?
    /// In kg.
    var weight: Double?
    var cuts: [Cut] = []
    var title: String
    var reason: String
    var state = State.open
    var at: Date?
    var was: Slot?

    var id: String { [kind.rawValue, dayID ?? "", exerciseID ?? ""].joined(separator: "|") }
}

extension WeekChange {
    /// Two devices each decided about the same week. The later word counts, but a change that was
    /// accepted has changed the plan already: it stays "used" whatever the other one says, or there
    /// would be no way to take it back.
    static func merged(newestFirst all: [[WeekChange]]) -> [WeekChange] {
        guard var out = all.first else { return [] }
        for older in all.dropFirst() {
            for c in older where c.state == .used {
                if let i = out.firstIndex(where: { $0.id == c.id }) {
                    if out[i].state != .used { out[i] = c }
                } else {
                    out.append(c)
                }
            }
        }
        return out
    }
}

/// What the past week says about the coming one. Rules only, worked out on the phone.
struct WeekReview: Equatable {
    var week: Date
    var changes: [WeekChange]
    /// Lifts whose weight goes up by itself next time.
    var goingUp: [String] = []
    /// How the week went against what is usual, when that is worth a line.
    var note: String?
    /// What the rules can't judge, for the coach.
    var unusual: [String] = []

    /// The one line when nothing should change.
    var quiet: String {
        guard !goingUp.isEmpty else { return "Nothing to change this week." }
        return "Nothing to change. \(GymCoach.list(goingUp)) \(goingUp.count == 1 ? "goes" : "go") up by \(goingUp.count == 1 ? "itself" : "themselves")."
    }
}

enum GymWeek {
    static let most = 5
    /// Lighter means this much, for one lift and for a lighter week.
    static let lighter = 0.9
    /// No proposal ever goes up by more than this.
    static let biggestStep = 1.1

    // MARK: Review

    /// Nil when there is no plan or no workout to judge by. `light`: earlier lighter weeks, which say
    /// nothing about how a lift is going.
    static func review(_ workouts: [WeekWorkout], plan: [ProgramDay], week: Date, light: [DateInterval] = [], unit: WeightUnit = .current,
                       calendar: Calendar = .current) -> WeekReview? {
        let plan = plan.filter { !$0.slots.isEmpty }
        let log = workouts.filter { w in w.date < week && !w.sets.isEmpty && !light.contains { $0.contains(w.date) } }.sorted { $0.date > $1.date }
        guard !plan.isEmpty, let last = log.first else { return nil }
        // Back after a break everything starts lighter by itself; old workouts are no guide.
        guard week.timeIntervalSince(last.date) < Double(Progression.returnAfterDays) * 86400 else {
            return WeekReview(week: week, changes: [], note: "It has been a while: the first workout back starts a little lighter by itself.")
        }

        var review = WeekReview(week: week, changes: [])
        let lifts = Lifts(log: log, plan: plan, week: week, unit: unit)
        let deload = self.deload(log, week: week, light: light, lifts: lifts, calendar: calendar)
        var found: [WeekChange] = deload.map { [$0] } ?? lifts.changes
        for day in plan { found += structure(day, log: log, plan: plan, week: week, unit: unit) }
        if let start = missedDay(plan, log: log, week: week) { found.append(start) }

        // One change for each exercise, the one that matters most.
        var taken: Set<String> = [], heavier = 0
        for c in found.enumerated().sorted(by: { (rank($0.element.kind), $0.offset) < (rank($1.element.kind), $1.offset) }).map(\.element) {
            if let id = c.exerciseID, !taken.insert(id).inserted { continue }
            if c.kind == .heavier {
                heavier += 1
                if heavier > 2 { continue }
            }
            review.changes.append(c)
            if review.changes.count == most { break }
        }
        let changed = Set(review.changes.compactMap(\.exerciseID))
        if deload == nil { review.goingUp = Array(lifts.goingUp.filter { !changed.contains($0.id) }.map(\.name).prefix(3)) }
        review.note = frequency(log, plan: plan, week: week, calendar: calendar)
        review.unusual = unusual(log, plan: plan, week: week, calendar: calendar)
        return review
    }

    private static func rank(_ k: WeekChange.Kind) -> Int {
        switch k {
        case .deload: 0
        case .lighter: 1
        case .hold: 2
        case .swap: 3
        case .shorter: 4
        case .fewerSets: 5
        case .start: 6
        case .drop: 7
        case .heavier: 8
        }
    }

    // MARK: Lifts

    /// How each weighted lift of the plan is going.
    private struct Lifts {
        var changes: [WeekChange] = []
        var goingUp: [(id: String, name: String)] = []
        /// Lifts that fell short twice, or stand still.
        var strained: [String] = []

        init(log: [WeekWorkout], plan: [ProgramDay], week: Date, unit: WeightUnit) {
            var seen: Set<String> = []
            for slot in plan.flatMap(\.slots) where seen.insert(slot.exerciseID).inserted {
                let id = slot.exerciseID, p = slot.prescription
                guard let ex = ExerciseLibrary.exercise(id), ex.measure == .weightReps else { continue }
                let all = log.compactMap { w -> (date: Date, sets: [SetResult])? in
                    let s = w.done(id)
                    return s.isEmpty ? nil : (w.date, s)
                }
                guard let h0 = all.first, week.timeIntervalSince(h0.date) < 14 * 86400 else { continue }
                let top = Lifts.top(h0.sets)
                guard top > 0 else { continue }
                let short0 = Lifts.shortSets(h0.sets, p)
                let step = ExerciseLibrary.increment(for: id)
                let done = h0.sets.filter { $0.weight == top }
                let full = done.count >= p.sets && done.allSatisfy { $0.reps >= p.high }

                if short0 > 0, all.count > 1, Lifts.top(all[1].sets) <= top + 0.01, Lifts.top(all[1].sets) >= top * 0.95 {
                    let short1 = Lifts.shortSets(all[1].sets, p)
                    if short0 == 1, short1 == 1, h0.sets.count > 1 {
                        strained.append(ex.name)
                        // The weight the Gym page plans: 10 kg logged before is the 20 lb dumbbell.
                        let same = unit.load(top)
                        changes.append(WeekChange(kind: .hold, exerciseID: id, weight: same, title: "\(ex.name): stay at \(unit.format(same))",
                                                  reason: "You missed the last set twice."))
                        continue
                    }
                    if short1 > 0 {
                        strained.append(ex.name)
                        if let c = Lifts.lighter(id, ex.name, top, step, unit, "You fell short of \(p.low) reps in both of the last workouts.") { changes.append(c) }
                        continue
                    }
                }
                if !full, let n = Lifts.stalled(all.map { GymCoach.Score($0.sets) }) {
                    strained.append(ex.name)
                    if let c = Lifts.lighter(id, ex.name, top, step, unit, "It hasn't gone up in \(n) workouts. A step back often gets it moving.") { changes.append(c) }
                    continue
                }
                guard full else { continue }
                goingUp.append((id, ex.name))
                // Flew: every set at the top twice, now with reps to spare. Backs aren't rushed.
                let easy = done.allSatisfy { $0.reps >= p.high + 2 }
                let before = all.count > 1 ? all[1].sets.filter { $0.weight == Lifts.top(all[1].sets) } : []
                let wasFull = before.count >= p.sets && before.allSatisfy { $0.reps >= p.high }
                let hinge = FocusBucket.hinge.ids.contains(id) || FocusBucket.lowerBack.ids.contains(id)
                let up = unit.load(Progression.round(top + 2 * step, to: step))
                if easy, wasFull, !hinge, up <= top * GymWeek.biggestStep + 0.001, up > top + step * 1.01 {
                    changes.append(WeekChange(kind: .heavier, exerciseID: id, weight: up, title: "\(ex.name): up to \(unit.format(up))",
                                              reason: "Every set was easily over \(p.high) reps, twice."))
                }
            }
        }

        static func top(_ sets: [SetResult]) -> Double { sets.map(\.weight).max() ?? 0 }

        /// Sets at the day's top weight that didn't reach the range.
        static func shortSets(_ sets: [SetResult], _ p: Prescription) -> Int {
            let top = top(sets)
            return sets.filter { $0.weight == top && $0.reps < p.low }.count
        }

        /// Newest first. The last three didn't beat what came before; how many workouts since the best.
        static func stalled(_ scores: [GymCoach.Score]) -> Int? {
            guard scores.count >= 4, let best = scores.dropFirst(3).max(), !scores.prefix(3).contains(where: { $0 > best }) else { return nil }
            // Stepped back lately and building up again: that is no standstill.
            if scores.prefix(3).contains(where: { $0.weight < best.weight * 0.97 }) {
                guard scores.prefix(3).allSatisfy({ $0.weight < best.weight * 0.97 }), scores[0].weight >= scores[1].weight * 0.97,
                      max(scores[0], scores[1]) <= scores[2] else { return nil }
            }
            return scores.lastIndex(of: best)
        }

        static func lighter(_ id: String, _ name: String, _ top: Double, _ step: Double, _ unit: WeightUnit, _ why: String) -> WeekChange? {
            let w = GymWeek.lighter(top, step: step, unit: unit)
            guard w < top, w > 0 else { return nil }
            return WeekChange(kind: .lighter, exerciseID: id, weight: w, title: "\(name): back to \(unit.format(w))", reason: why)
        }
    }

    /// A tenth less, on a weight that can be loaded, and always really less.
    static func lighter(_ top: Double, step: Double, unit: WeightUnit = .current) -> Double {
        let w = unit.load(Progression.round(top * lighter, to: step))
        if w < top - 0.01 { return w }
        return max(0, unit.load(Progression.round(top - step, to: step)))
    }

    // MARK: A lighter week

    /// Due after eight weeks of training without one, or sooner when several lifts are stuck.
    private static func deload(_ log: [WeekWorkout], week: Date, light: [DateInterval], lifts: Lifts, calendar: Calendar) -> WeekChange? {
        var weeks = 0
        while weeks < 16 {
            let start = WeekClock.after(week, weeks: -(weeks + 1), calendar: calendar), end = WeekClock.after(start, calendar: calendar)
            guard !light.contains(where: { $0.start < end && $0.end > start }), log.filter({ $0.date >= start && $0.date < end }).count >= 2 else { break }
            weeks += 1
        }
        let stuck = lifts.strained.count
        guard weeks >= 8 || (weeks >= 5 && stuck >= 2) || (weeks >= 3 && stuck >= 3) else { return nil }
        var why = "\(weeks) weeks of training without a break"
        if stuck >= 2 { why += ", and \(GymCoach.list(Array(lifts.strained.prefix(2)))) \(stuck == 2 ? "have" : "and others have") stopped going up" }
        return WeekChange(kind: .deload, title: "A lighter week", reason: why + ". About a tenth less weight and a set less everywhere, then back to where you were.")
    }

    // MARK: The plan's days

    /// Whether the workout was asked for this exercise. Older workouts don't say; then only one that
    /// had been done on that day before counts, so an exercise you just put in isn't called left out.
    private static func asked(_ id: String, _ i: Int, in days: [WeekWorkout]) -> Bool {
        if !days[i].planned.isEmpty { return days[i].planned[id] != nil }
        return days[(i + 1)...].contains { !$0.done(id).isEmpty }
    }

    private static func structure(_ day: ProgramDay, log: [WeekWorkout], plan: [ProgramDay], week: Date, unit: WeightUnit) -> [WeekChange] {
        let days = log.filter { $0.dayID == day.id && week.timeIntervalSince($0.date) < 42 * 86400 }
        guard days.count >= 2, week.timeIntervalSince(days[0].date) < 14 * 86400 else { return [] }
        let title = day.title.isEmpty ? "This day" : day.title
        let inPlan = Set(day.slots.map(\.exerciseID))
        var out: [WeekChange] = []

        // Ended early both times: the whole day gets shorter, not each exercise by itself.
        let total = day.slots.reduce(0) { $0 + $1.prescription.sets }
        func share(_ w: WeekWorkout) -> Double {
            let asked = w.planned.isEmpty ? total : w.planned.values.reduce(0, +)
            let extra = w.sets.filter { ExerciseLibrary.exercise($0.exerciseID)?.category == .cardio && !inPlan.contains($0.exerciseID) }.count
            return Double(w.sets.count - extra) / Double(max(1, asked))
        }
        let short = days.prefix(2).allSatisfy { share($0) < 0.75 }
        if short {
            let spent = days.prefix(2).map(\.minutes).filter { $0 > 5 }
            let minutes = spent.isEmpty ? GymPlan.estimatedMinutes(day) * 2 / 3 : Int(spent.reduce(0, +)) / spent.count
            let cuts = shorter(day, to: max(20, minutes / 5 * 5))
            if !cuts.isEmpty {
                let after = GymPlan.estimatedMinutes(apply(cuts, to: day))
                let n = cuts.count
                out.append(WeekChange(kind: .shorter, dayID: day.id, cuts: cuts, title: "\(title): shorter, about \(after) min",
                                      reason: "You stopped early the last two times. \(n) exercise\(n == 1 ? " gets" : "s get") fewer sets, none is dropped."))
            }
        }

        for (i, slot) in day.slots.enumerated() {
            let id = slot.exerciseID
            guard let name = ExerciseLibrary.exercise(id)?.name else { continue }
            // How often in a row it was asked for and not done.
            var missed = 0
            while missed < days.count, asked(id, missed, in: days), days[missed].done(id).isEmpty { missed += 1 }
            if missed >= 2 {
                let instead = days.prefix(missed).map { replacement(for: id, in: $0, plan: inPlan) }
                if let new = instead[0], instead.prefix(2).allSatisfy({ $0 == new }), let other = ExerciseLibrary.exercise(new)?.name {
                    let n = instead.prefix { $0 == new }.count
                    out.append(WeekChange(kind: .swap, dayID: day.id, exerciseID: id, other: new, title: "\(title): \(other) instead of \(name)",
                                          reason: n == 2 ? "You swapped it both of the last times." : "You swapped it the last \(n) times."))
                } else if missed >= 3, !short, instead.allSatisfy({ $0 == nil }), day.slots.count > 2 {
                    let area = GymCoach.primaryArea(of: id)
                    let only = area.map { a in !plan.flatMap(\.slots).contains { $0.exerciseID != id && GymCoach.primaryArea(of: $0.exerciseID) == a } } ?? false
                    out.append(WeekChange(kind: .drop, dayID: day.id, exerciseID: id, title: "\(title): take out \(name)",
                                          reason: "You left it out the last \(missed) times." + (only ? " It is the plan's only \(area?.title.lowercased() ?? "") exercise." : ""),
                                          was: .init(sets: slot.prescription.sets, low: slot.prescription.low, high: slot.prescription.high, rest: slot.restSeconds, order: i)))
                }
                continue
            }
            guard !short, slot.prescription.sets > 2, asked(id, 0, in: days), asked(id, 1, in: days) || !days[1].done(id).isEmpty else { continue }
            let done = days.prefix(2).map { $0.done(id).count }
            // What was asked then, not now: a set added since says nothing.
            let less = zip(done, days).allSatisfy { n, w in n > 0 && n < min(slot.prescription.sets, w.planned[id] ?? slot.prescription.sets) }
            if less, let most = done.max() {
                let to = max(2, most), left = slot.prescription.sets - to
                out.append(WeekChange(kind: .fewerSets, dayID: day.id, exerciseID: id, cuts: [.init(exerciseID: id, from: slot.prescription.sets, to: to)],
                                      title: "\(name): \(to) sets instead of \(slot.prescription.sets)",
                                      reason: left == 1 ? "You left the last set out both times." : "You left the last \(left) sets out both times."))
            }
        }
        return out
    }

    /// Something else done that day for the same job.
    private static func replacement(for id: String, in w: WeekWorkout, plan: Set<String>) -> String? {
        var others: [String] = []
        for s in w.sets where !plan.contains(s.exerciseID) && w.planned[s.exerciseID] == nil && !others.contains(s.exerciseID) { others.append(s.exerciseID) }
        if let move = FocusWorkout.allBuckets.first(where: { $0.ids.contains(id) }), let same = others.first(where: move.ids.contains) { return same }
        let category = ExerciseLibrary.exercise(id)?.category
        return others.first { ExerciseLibrary.exercise($0)?.category == category && category != nil }
    }

    /// Fewer sets until it fits; never below two, and no exercise goes.
    private static func shorter(_ day: ProgramDay, to minutes: Int) -> [WeekChange.Cut] {
        let trimmed = GymCoach.trim(day, to: minutes, status: [:])
        return day.slots.compactMap { s in
            let to = max(min(2, s.prescription.sets), trimmed.slots.first { $0.exerciseID == s.exerciseID }?.prescription.sets ?? 2)
            return to < s.prescription.sets ? .init(exerciseID: s.exerciseID, from: s.prescription.sets, to: to) : nil
        }
    }

    static func apply(_ cuts: [WeekChange.Cut], to day: ProgramDay) -> ProgramDay {
        ProgramDay(id: day.id, title: day.title, slots: day.slots.map { s in
            guard let c = cuts.first(where: { $0.exerciseID == s.exerciseID }) else { return s }
            return .init(exerciseID: s.exerciseID, prescription: .init(sets: c.to, low: s.prescription.low, high: s.prescription.high), restSeconds: s.restSeconds)
        })
    }

    /// The day that was passed over while the others were done.
    private static func missedDay(_ plan: [ProgramDay], log: [WeekWorkout], week: Date) -> WeekChange? {
        guard plan.count > 1 else { return nil }
        let found = plan.compactMap { d -> (day: ProgramDay, days: Int)? in
            guard let last = log.first(where: { $0.dayID == d.id }) else { return nil }
            let ago = Int(week.timeIntervalSince(last.date) / 86400)
            let others = log.filter { w in w.date > last.date && w.dayID != d.id && plan.contains { $0.id == w.dayID } }.count
            return ago >= 9 && others >= max(2, plan.count) ? (d, ago) : nil
        }.max { $0.days < $1.days }
        guard let found, !found.day.title.isEmpty else { return nil }
        return WeekChange(kind: .start, dayID: found.day.id, title: "Start the week with \(found.day.title)", reason: "It was passed over: the last time is \(found.days) days ago.")
    }

    // MARK: The week as a whole

    /// Workouts a week over the four weeks before the last one; nil without enough of them.
    private static func usual(_ log: [WeekWorkout], week: Date, calendar: Calendar) -> Double? {
        let last = WeekClock.after(week, weeks: -1, calendar: calendar), from = WeekClock.after(last, weeks: -4, calendar: calendar)
        guard let first = log.last?.date, first < WeekClock.after(last, weeks: -2, calendar: calendar) else { return nil }
        let weeks = max(1, min(4, (last.timeIntervalSince(first) / 604_800).rounded(.up)))
        return Double(log.filter { $0.date >= from && $0.date < last }.count) / weeks
    }

    private static func frequency(_ log: [WeekWorkout], plan: [ProgramDay], week: Date, calendar: Calendar) -> String? {
        guard let usual = usual(log, week: week, calendar: calendar) else { return nil }
        let last = WeekClock.after(week, weeks: -1, calendar: calendar)
        let n = log.filter { $0.date >= last }.count, about = Int(usual.rounded())
        if about >= 2, n <= about - 2 {
            return "\(n == 0 ? "No workout" : n == 1 ? "One workout" : "\(n) workouts") last week instead of about \(about). There is nothing to catch up: the plan just goes on."
        }
        let a = Double(n) * 0.2 + usual * 0.8
        if plan.count >= 3, a >= 1, Double(plan.count) > a + 1.4 {
            return "You come about \(Int(a.rounded()) <= 1 ? "once" : Int(a.rounded()) == 2 ? "twice" : "\(Int(a.rounded())) times") a week and the plan has \(plan.count) days. A shorter split, in Plan, would reach every muscle each week."
        }
        return nil
    }

    /// One bad day, or the first week after a break: what the numbers alone can't explain.
    private static func unusual(_ log: [WeekWorkout], plan: [ProgramDay], week: Date, calendar: Calendar) -> [String] {
        var out: [String] = []
        let last = WeekClock.after(week, weeks: -1, calendar: calendar)
        let slots = Dictionary(plan.flatMap(\.slots).map { ($0.exerciseID, $0.prescription) }, uniquingKeysWith: { a, _ in a })
        for (i, w) in log.enumerated() where w.date >= last {
            let lifts = Set(w.sets.map(\.exerciseID)).filter { slots[$0] != nil && ExerciseLibrary.exercise($0)?.measure == .weightReps }
            let short = lifts.filter { id in
                guard let p = slots[id], Progression.missed(w.done(id), p) else { return false }
                return log[(i + 1)...].first { !$0.done(id).isEmpty }.map { !Progression.missed($0.done(id), p) } ?? false
            }
            if short.count >= 3 { out.append("On \(weekday(w.date, calendar)) \(short.count) of \(lifts.count) lifts fell short that had gone well the time before.") }
        }
        if let first = log.last(where: { $0.date >= last }), let before = log.first(where: { $0.date < last }) {
            let gap = GymCoach.days(from: before.date, to: first.date, calendar)
            if gap >= 10 { out.append("The first workout after \(gap) days off.") }
        }
        return out
    }

    private static func weekday(_ d: Date, _ calendar: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "EEEE"
        return f.string(from: d)
    }

    // MARK: The coach's words

    /// The rules have decided; the coach explains, and says so when the log speaks against one.
    static func question(_ r: WeekReview) -> String {
        var lines = ["Weekly look at my plan. My app's own rules propose this for the coming week, and I decide on each one:"]
        lines += r.changes.enumerated().map { "\($0 + 1). \($1.title). \($1.reason)" }
        if let n = r.note { lines.append("Also: \(n)") }
        lines += r.unusual.map { "Worth a thought: \($0)" }
        lines.append("In two or three short plain sentences: what is behind these changes, and does anything in my log speak against one of them? "
            + "Name it if so. The rules counted over more workouts than the few you see, so take their counts as right, and don't guess at reasons outside the log. "
            + "Don't repeat the list, don't give any other weights, sets or exercises, no praise.")
        return lines.joined(separator: "\n")
    }

    /// Worth asking: there is something to explain.
    static func asksCoach(_ r: WeekReview) -> Bool { !r.changes.isEmpty }
}

// MARK: - What accepted changes do

/// The accepted changes of this week, as the workouts need them. The plan itself (swaps, sets) is
/// changed where it is kept; this is the rest.
struct WeekEffect: Equatable {
    struct Lift: Equatable {
        var kind: WeekChange.Kind
        var weight: Double
        var since: Date
    }

    var lifts: [String: Lift] = [:]
    /// Lighter weeks, this one and earlier ones.
    var light: [DateInterval] = []
    var start: (dayID: String, since: Date)?

    static func == (a: WeekEffect, b: WeekEffect) -> Bool {
        a.lifts == b.lifts && a.light == b.light && a.start?.dayID == b.start?.dayID && a.start?.since == b.start?.since
    }

    /// `weeks`: each week's Monday with its changes.
    static func of(_ weeks: [(week: Date, changes: [WeekChange])], now: Date = .now, calendar: Calendar = .current) -> WeekEffect {
        var out = WeekEffect()
        for (week, changes) in weeks.sorted(by: { $0.week < $1.week }) {
            let end = WeekClock.after(week, calendar: calendar)
            for c in changes where c.state == .used {
                guard let at = c.at, at < end else { continue }
                if c.kind == .deload { out.light.append(DateInterval(start: at, end: end)) }
                guard at <= now, now < end else { continue }
                switch c.kind {
                case .lighter, .hold, .heavier:
                    if let id = c.exerciseID, let w = c.weight, w > 0 { out.lifts[id] = Lift(kind: c.kind, weight: w, since: at) }
                case .start:
                    if let id = c.dayID { out.start = (id, at) }
                default: break
                }
            }
        }
        return out
    }

    func isLight(_ now: Date) -> Bool { light.contains { $0.start <= now && now < $0.end } }

    /// A lighter week has a set less of everything that has more than two.
    func program(_ day: ProgramDay, now: Date = .now) -> ProgramDay {
        guard isLight(now) else { return day }
        return ProgramDay(id: day.id, title: day.title, slots: day.slots.map { s in
            guard s.prescription.sets > 2 else { return s }
            return .init(exerciseID: s.exerciseID, prescription: .init(sets: s.prescription.sets - 1, low: s.prescription.low, high: s.prescription.high), restSeconds: s.restSeconds)
        })
    }

    /// What to do next of an exercise. `history`: newest first.
    func target(for slot: ProgramDay.Slot, history: [(date: Date, sets: [SetResult])], increment: Double, now: Date = .now,
                unit: WeightUnit = .current, calendar: Calendar = .current) -> Target {
        let p = slot.prescription
        // What was lifted in a lighter week is no measure of what you can.
        let real = history.filter { h in !light.contains { $0.contains(h.date) } }
        let h = real.isEmpty ? history : real
        let gap = history.first.map { GymCoach.days(from: $0.date, to: now, calendar) }
        // Rested since: back to the same weight, not down another step.
        let rested = light.contains { week in h.first.map { $0.date < week.start } ?? false && week.end <= now }
        let next = Progression.next(for: p, increment: increment, last: h.first?.sets ?? [],
                                    previousMissed: !rested && h.count > 1 && Progression.missed(h[1].sets, p), daysSinceLast: gap)
        let usual = Target(weight: unit.load(next.weight), reps: next.reps, reason: next.reason)
        let top = h.first?.sets.map(\.weight).max() ?? 0
        guard !h.isEmpty, usual.reason != .returning else { return usual }

        if isLight(now) {
            return Target(weight: top > 0 ? GymWeek.lighter(top, step: increment, unit: unit) : usual.weight, reps: p.low, reason: .lightWeek)
        }
        guard top > 0, let lift = lifts[slot.exerciseID] else { return usual }
        // Done since: from there it goes on as always, only a held weight doesn't go up this week.
        if let last = h.first?.date, last > lift.since {
            guard lift.kind == .hold, usual.weight > lift.weight else { return usual }
            return Target(weight: lift.weight, reps: p.high, reason: .planHold)
        }
        switch lift.kind {
        case .hold: return Target(weight: lift.weight, reps: max(p.low, usual.weight == lift.weight ? usual.reps : p.low), reason: .planHold)
        case .lighter: return Target(weight: min(lift.weight, top), reps: p.low, reason: .planLighter)
        case .heavier where lift.weight <= top * GymWeek.biggestStep + 0.001: return Target(weight: lift.weight, reps: p.low, reason: .planHeavier)
        default: return usual
        }
    }
}
