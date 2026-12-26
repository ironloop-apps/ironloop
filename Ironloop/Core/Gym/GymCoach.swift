import Foundation

/// A finished workout as plain values, so recommendations can be worked out (and tested)
/// without the database.
struct DoneWorkout: Hashable {
    struct DoneSet: Hashable {
        let exerciseID: String
        let result: SetResult
    }

    let date: Date
    let dayID: String
    /// Ticked sets only.
    let sets: [DoneSet]
}

/// Recommendations from your past workouts: what to train today, which muscles are rested
/// and a few short tips. Everything is worked out on the phone from your own log.
enum GymCoach {
    // MARK: - Muscles

    /// Where an exercise's sets count: its own muscle fully, helpers at half. A bench press
    /// also works shoulders and triceps; a row works biceps; a Romanian deadlift works the
    /// lower back.
    static func credit(for exerciseID: String) -> [(area: FocusArea, sets: Double)] {
        guard let primary = primaryArea(of: exerciseID) else { return [] }
        var out: [(FocusArea, Double)] = [(primary, 1)]
        if isIn(exerciseID, .chestPress, .inclinePress) { out += [(.shoulders, 0.5), (.arms, 0.5)] }
        if isIn(exerciseID, .shoulderPress) { out.append((.arms, 0.5)) }
        if isIn(exerciseID, .verticalPull, .row) { out.append((.arms, 0.5)) }
        if isIn(exerciseID, .hinge) { out.append((.back, 0.5)) }
        return out
    }

    static func primaryArea(of exerciseID: String) -> FocusArea? {
        guard let category = ExerciseLibrary.exercise(exerciseID)?.category else { return nil }
        return FocusArea.allCases.first { $0.category == category }
    }

    private static func isIn(_ id: String, _ buckets: FocusBucket...) -> Bool {
        buckets.contains { $0.ids.contains(id) }
    }

    /// Weekly sets that suit someone training 3–4 times a week. Big areas need more.
    static func weeklyTarget(_ area: FocusArea) -> Double {
        switch area {
        case .legs: 12
        case .chest, .back: 10
        case .shoulders, .arms: 8
        case .core: 6
        }
    }

    struct AreaStatus: Hashable {
        let area: FocusArea
        /// Last workout where this was the main muscle of at least one exercise.
        var lastTrained: Date?
        /// Last workout that worked it at all, helpers included.
        var lastWorked: Date?
        /// Sets in the last 7 days, helpers counted at half.
        var weekSets: Double = 0
        /// Worked hard today or yesterday; core recovers fast, so it never is.
        var recovering = false

        var behind: Double { max(0, GymCoach.weeklyTarget(area) - weekSets) }
    }

    static func status(_ workouts: [DoneWorkout], now: Date, calendar: Calendar = .current) -> [FocusArea: AreaStatus] {
        var out = Dictionary(uniqueKeysWithValues: FocusArea.allCases.map { ($0, AreaStatus(area: $0)) })
        let weekAgo = now.addingTimeInterval(-7 * 86400)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) ?? now
        for w in workouts where w.date <= now {
            var primarySets: [FocusArea: Int] = [:]
            for set in w.sets {
                for (area, sets) in credit(for: set.exerciseID) {
                    if w.date >= weekAgo { out[area]?.weekSets += sets }
                    if out[area]?.lastWorked.map({ $0 < w.date }) ?? true { out[area]?.lastWorked = w.date }
                    if sets == 1 { primarySets[area, default: 0] += 1 }
                }
            }
            for (area, n) in primarySets where n > 0 {
                if out[area]?.lastTrained.map({ $0 < w.date }) ?? true { out[area]?.lastTrained = w.date }
                if area != .core, n >= 2, w.date >= yesterday { out[area]?.recovering = true }
            }
        }
        return out
    }

    /// "Today", "Yesterday", "3 days ago"; nil if never trained.
    static func lastTrainedText(_ date: Date?, now: Date, calendar: Calendar = .current) -> String? {
        guard let date else { return nil }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ..<1: return "Today"
        case 1: return "Yesterday"
        default: return "\(days) days ago"
        }
    }

    // MARK: - Today's workout

    struct DayPick: Equatable {
        let day: ProgramDay
        /// Why it isn't the usual next day, e.g. "Legs trained yesterday". Nil when it is.
        let reason: String?
    }

    /// Days since a muscle was last worked (helpers count), capped; never counts as the cap.
    static let staleCap = 30
    static let neverWorked = "not worked yet"

    static func staleDays(_ s: AreaStatus?, now: Date, calendar: Calendar) -> Int {
        guard let last = s?.lastWorked else { return staleCap }
        return min(staleCap, max(0, days(from: last, to: now, calendar)))
    }

    /// How long, on average, a day's sets wait on their muscles: days since each set's main
    /// muscle was last worked, weighted by sets.
    static func staleness(_ day: ProgramDay, _ status: [FocusArea: AreaStatus], now: Date, calendar: Calendar) -> Double {
        var total = 0, sum = 0
        for slot in day.slots {
            guard let area = primaryArea(of: slot.exerciseID) else { continue }
            let n = slot.prescription.sets
            total += n
            sum += n * staleDays(status[area], now: now, calendar: calendar)
        }
        return total > 0 ? Double(sum) / Double(total) : -1
    }

    /// The plan day whose muscles have gone longest without work, going by what you actually
    /// logged rather than the plan's order. Ties (and plans of near-identical days) keep the
    /// plan's order. The reason names the muscles that tipped it, when the days differ.
    static func pickDay(_ plan: [ProgramDay], afterLast lastID: String?, status: [FocusArea: AreaStatus],
                        now: Date = .now, calendar: Calendar = .current) -> DayPick? {
        guard let rotation = GymPlan.nextDay(plan, afterLast: lastID) else { return nil }
        guard status.values.contains(where: { $0.lastWorked != nil }) else { return DayPick(day: rotation, reason: nil) }
        // Rotation order from the usual next day, so the first of equals is the plan's pick.
        let start = plan.firstIndex { $0.id == rotation.id } ?? 0
        let ordered = plan.indices.map { plan[(start + $0) % plan.count] }.filter { !$0.slots.isEmpty }
        let scored = ordered.map { ($0, staleness($0, status, now: now, calendar: calendar)) }
        guard let top = scored.map(\.1).max(), let low = scored.map(\.1).min() else { return DayPick(day: rotation, reason: nil) }
        // Within half a day of the best counts as a tie.
        let best = scored.first { $0.1 >= top - 0.5 }?.0 ?? rotation
        // Full-body plans hit the same muscles every day: nothing to explain.
        guard top - low >= 1 else { return DayPick(day: best, reason: nil) }
        let areas = Array(Set(best.slots.compactMap { primaryArea(of: $0.exerciseID) }))
            .sorted { a, b in
                let (da, db) = (staleDays(status[a], now: now, calendar: calendar), staleDays(status[b], now: now, calendar: calendar))
                return da != db ? da > db : FocusArea.allCases.firstIndex(of: a)! < FocusArea.allCases.firstIndex(of: b)!
            }
        guard let first = areas.first else { return DayPick(day: best, reason: nil) }
        let lead = staleDays(status[first], now: now, calendar: calendar)
        let names = areas.prefix(2).filter { staleDays(status[$0], now: now, calendar: calendar) >= lead - 1 }.map(\.title)
        let since: String
        if status[first]?.lastWorked == nil { since = neverWorked }
        else if lead == 0 { since = "worked today" }
        else if lead == 1 { since = "last worked yesterday" }
        else { since = "not worked in \(lead) days" }
        return DayPick(day: best, reason: "\(list(names)) \(since)")
    }

    // MARK: - Pick muscles

    /// Two muscle groups to suggest when building a workout: the ones gone longest without
    /// work (helpers count), skipping anything still recovering. Ties go to the one furthest
    /// behind this week's sets. Empty with no history, so a first workout starts blank.
    static func suggestedAreas(_ status: [FocusArea: AreaStatus], hasHistory: Bool,
                               now: Date = .now, calendar: Calendar = .current) -> Set<FocusArea> {
        guard hasHistory else { return [] }
        let ready = FocusArea.allCases.filter { $0 != .core }.compactMap { status[$0] }.filter { !$0.recovering }
        let ranked = ready.sorted { a, b in
            let (da, db) = (staleDays(a, now: now, calendar: calendar), staleDays(b, now: now, calendar: calendar))
            if da != db { return da > db }
            return a.behind > b.behind
        }
        return Set(ranked.prefix(2).map(\.area))
    }

    // MARK: - Tips

    struct Tip: Identifiable, Hashable {
        enum Kind: Hashable {
            case welcomeBack, weightUp, neglected(FocusArea), stalled(String), balance
        }

        let kind: Kind
        let symbol: String
        let text: String
        var id: Kind { kind }
    }

    static let returnAfterDays = Progression.returnAfterDays
    static let neglectedAfterDays = 10

    /// At most three short tips, most useful first. Nothing when there's nothing worth saying.
    /// - Parameter weightUp: names of today's exercises whose weight goes up.
    static func tips(_ workouts: [DoneWorkout], status: [FocusArea: AreaStatus], weightUp: [String], now: Date,
                     calendar: Calendar = .current) -> [Tip] {
        let workouts = workouts.filter { $0.date <= now }.sorted { $0.date > $1.date }
        guard let last = workouts.first else { return [] }
        var out: [Tip] = []
        let daysOff = days(from: last.date, to: now, calendar)

        if daysOff >= returnAfterDays {
            out.append(Tip(kind: .welcomeBack, symbol: "hand.wave.fill",
                           text: "Welcome back. After \(daysOff) days off, weights start about 10% lighter today."))
        }
        if !weightUp.isEmpty {
            let shown = weightUp.count > 2 ? weightUp.prefix(2) + ["\(weightUp.count - 2) more"] : weightUp[...]
            out.append(Tip(kind: .weightUp, symbol: "arrow.up.circle.fill",
                           text: "Weight goes up today on \(list(Array(shown))). You hit every rep last time."))
        }
        // Only worth saying while you're training; after a break the welcome covers it.
        if daysOff < 7 {
            let neglected = status.values
                .filter { $0.area != .core }
                .compactMap { s in s.lastTrained.map { (s.area, days(from: $0, to: now, calendar)) } }
                .filter { $0.1 >= neglectedAfterDays }
                .max { $0.1 < $1.1 }
            if let (area, n) = neglected {
                out.append(Tip(kind: .neglected(area), symbol: area.symbol,
                               text: "No \(area.title.lowercased()) work in \(n) days. Tap to build a workout for it."))
            }
        }
        if let (id, n) = stalledLift(workouts, now: now), let ex = ExerciseLibrary.exercise(id) {
            out.append(Tip(kind: .stalled(id), symbol: "pause.circle.fill",
                           text: "\(ex.name) hasn't gone up in \(n) workouts. A similar exercise for a few weeks often gets it moving."))
        }
        if let (push, pull) = pushPull(workouts, now: now), push >= 12, Double(push) >= Double(pull) * 1.5 {
            out.append(Tip(kind: .balance, symbol: "scalemass.fill",
                           text: "\(push) pushing sets to \(pull) pulling in two weeks. Add a row or pulldown to keep your shoulders balanced."))
        }
        return Array(out.prefix(3))
    }

    /// A weighted lift trained in the last three weeks whose last three workouts didn't beat
    /// its best before them (heavier, or the same weight for more reps). Returns the most
    /// recently trained one and how many workouts it has been since that best.
    static func stalledLift(_ workouts: [DoneWorkout], now: Date) -> (id: String, workouts: Int)? {
        let recent = now.addingTimeInterval(-21 * 86400)
        var seen: [String] = []
        for w in workouts.sorted(by: { $0.date > $1.date }) where w.date >= recent {
            for s in w.sets where !seen.contains(s.exerciseID) { seen.append(s.exerciseID) }
        }
        for id in seen where ExerciseLibrary.exercise(id)?.measure == .weightReps {
            // Newest first: one score per workout.
            let scores = workouts.sorted { $0.date > $1.date }.compactMap { w -> Score? in
                let sets = w.sets.filter { $0.exerciseID == id }.map(\.result)
                return sets.isEmpty ? nil : Score(sets)
            }
            guard scores.count >= 4, let best = scores.dropFirst(3).max(),
                  !scores.prefix(3).contains(where: { $0 > best }),
                  let reached = scores.indices.last(where: { scores[$0] == best }) else { continue }
            // Workouts since the best was first reached.
            return (id, reached)
        }
        return nil
    }

    /// One workout's best for a lift: the heaviest weight, then the reps done at it.
    struct Score: Comparable {
        let weight: Double
        let reps: Int

        init(_ sets: [SetResult]) {
            let top = sets.map(\.weight).max() ?? 0
            weight = top
            reps = sets.filter { $0.weight == top }.map(\.reps).reduce(0, +)
        }

        static func < (a: Score, b: Score) -> Bool { (a.weight, a.reps) < (b.weight, b.reps) }
    }

    /// Pressing sets (chest, shoulder press) and pulling sets (rows, pulldowns, rear shoulders)
    /// in the last 14 days. Nil when there were none of either.
    static func pushPull(_ workouts: [DoneWorkout], now: Date) -> (push: Int, pull: Int)? {
        let since = now.addingTimeInterval(-14 * 86400)
        var push = 0, pull = 0
        for w in workouts where w.date >= since && w.date <= now {
            for s in w.sets {
                let id = s.exerciseID
                if primaryArea(of: id) == .chest || isIn(id, .shoulderPress) { push += 1 }
                else if (primaryArea(of: id) == .back && !isIn(id, .lowerBack, .hinge)) || isIn(id, .rearDelt) { pull += 1 }
            }
        }
        return push + pull == 0 ? nil : (push, pull)
    }

    // MARK: - Helpers

    static func days(from date: Date, to now: Date, _ calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    }

    /// "Legs", "Chest and Arms", "A, B and C".
    static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: ""
        case 1: items[0]
        default: items.dropLast().joined(separator: ", ") + " and " + items.last!
        }
    }
}

// MARK: - Short on time

extension GymCoach {
    /// Shorter versions offered for a day, in minutes: every 15 below its estimate, from 20.
    static func shorterLengths(for day: ProgramDay) -> [Int] {
        let full = GymPlan.estimatedMinutes(day)
        return [20, 30, 45, 60, 75].filter { $0 < full }
    }

    /// The day cut to fit the time you have. Sets come off first (down to 2 each), then whole
    /// exercises. Both start with the least needed: muscles worked most recently, then
    /// isolation before big lifts, then later in the day. The order of what's left is kept,
    /// and at least one exercise always stays.
    static func trim(_ day: ProgramDay, to minutes: Int, status: [FocusArea: AreaStatus],
                     now: Date = .now, calendar: Calendar = .current) -> ProgramDay {
        var slots = day.slots
        func fits() -> Bool { GymPlan.estimatedMinutes(ProgramDay(id: day.id, title: day.title, slots: slots)) <= minutes }
        guard !fits() else { return day }

        func compound(_ s: ProgramDay.Slot) -> Bool {
            FocusWorkout.allBuckets.first { $0.ids.contains(s.exerciseID) }?.compound ?? (s.restSeconds >= 120)
        }
        func need(_ s: ProgramDay.Slot) -> Int {
            primaryArea(of: s.exerciseID).map { staleDays(status[$0], now: now, calendar: calendar) } ?? 0
        }
        /// Least needed first.
        func order(_ ids: [String]) -> [String] {
            let pos = Dictionary(day.slots.enumerated().map { ($1.exerciseID, $0) }, uniquingKeysWith: { a, _ in a })
            return ids.sorted { a, b in
                let sa = slots.first { $0.exerciseID == a }!, sb = slots.first { $0.exerciseID == b }!
                if need(sa) != need(sb) { return need(sa) < need(sb) }
                if compound(sa) != compound(sb) { return !compound(sa) }
                return (pos[a] ?? 0) > (pos[b] ?? 0)
            }
        }

        // Fewer sets, one at a time, round-robin from the least needed.
        var cutting = true
        while !fits(), cutting {
            cutting = false
            for id in order(slots.map(\.exerciseID)) where !fits() {
                guard let i = slots.firstIndex(where: { $0.exerciseID == id }), slots[i].prescription.sets > 2 else { continue }
                let s = slots[i], p = s.prescription
                slots[i] = .init(exerciseID: s.exerciseID, prescription: .init(sets: p.sets - 1, low: p.low, high: p.high), restSeconds: s.restSeconds)
                cutting = true
            }
        }
        // Then whole exercises.
        while !fits(), slots.count > 1, let drop = order(slots.map(\.exerciseID)).first {
            slots.removeAll { $0.exerciseID == drop }
        }
        return ProgramDay(id: day.id, title: day.title, slots: slots)
    }
}

extension GymCoach {
    /// Where a muscle's sets in the last 7 days came from: each exercise, the days it was
    /// done, and whether it counted fully or as a helper at half.
    static func weekBreakdown(_ area: FocusArea, _ workouts: [DoneWorkout], now: Date, calendar: Calendar = .current) -> Breakdown {
        let weekAgo = now.addingTimeInterval(-7 * 86400)
        struct Part { var sets = 0; var credit = 0.0; var days: [Date] = []; var half = false }
        var parts: [String: Part] = [:]
        var total = 0.0
        for w in workouts where w.date >= weekAgo && w.date <= now {
            for set in w.sets {
                guard let c = credit(for: set.exerciseID).first(where: { $0.area == area }) else { continue }
                var p = parts[set.exerciseID, default: Part()]
                p.sets += 1
                p.credit += c.sets
                p.half = c.sets < 1
                if !p.days.contains(where: { calendar.isDate($0, inSameDayAs: w.date) }) { p.days.append(w.date) }
                parts[set.exerciseID] = p
                total += c.sets
            }
        }
        let rows = parts.sorted { ($0.value.credit, $0.key) > ($1.value.credit, $1.key) }.map { id, p in
            let days = p.days.sorted().map { $0.formatted(.dateTime.weekday(.abbreviated)) }.joined(separator: ", ")
            var detail = "\(p.sets) set\(p.sets == 1 ? "" : "s") · \(days)"
            if p.half { detail += " · helper, counts half" }
            return Breakdown.Row(title: ExerciseLibrary.exercise(id)?.name ?? id, detail: detail,
                                 value: p.credit, shown: WeightFormat.short(p.credit))
        }
        let target = weeklyTarget(area)
        var section = Breakdown.Section(title: "Exercises", rows: rows)
        if rows.isEmpty { section.detail = "Nothing for \(area.title.lowercased()) in the last 7 days." }
        var notes = ["About \(WeightFormat.short(target)) sets a week suits training 3–4 times a week."]
        if parts.values.contains(where: \.half) {
            notes.append("Helper muscles count half: a press also works shoulders and arms, a row works arms.")
        }
        return Breakdown(title: "\(area.title) · last 7 days",
                         total: "\(WeightFormat.short(total)) of about \(WeightFormat.short(target)) sets",
                         sections: [section], notes: notes)
    }
}
