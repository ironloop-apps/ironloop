import Foundation
import SwiftData

/// What was decided about one week's changes. Made by the first tap, never by looking: until then the
/// proposals are worked out from the log each time.
@Model
final class GymWeekRecord {
    var id: UUID = UUID()
    /// The week's Monday, "2026-12-28".
    var week: String = ""
    var data: Data = Data()
    /// Looked at and done with: the Gym screen doesn't offer it again.
    var answered: Bool = false
    var at: Date = Date()

    init(week: String) {
        self.week = week
    }

    private struct Stored: Codable {
        var changes: [WeekChange]
        var note: String?
        var unusual: [String]
    }

    private var stored: Stored? { try? JSONDecoder().decode(Stored.self, from: data) }

    var changes: [WeekChange] { stored?.changes ?? [] }

    func review(_ monday: Date) -> WeekReview {
        let s = stored
        return WeekReview(week: monday, changes: s?.changes ?? [], note: s?.note, unusual: s?.unusual ?? [])
    }

    func keep(_ r: WeekReview) {
        data = (try? JSONEncoder().encode(Stored(changes: r.changes, note: r.note, unusual: r.unusual))) ?? data
        at = .now
    }

    /// What was decided about one week, out of every record of it.
    struct Decided {
        /// The later record: what is changed next goes there.
        let record: GymWeekRecord
        let others: [GymWeekRecord]
        let changes: [WeekChange]
        let answered: Bool

        func review(_ monday: Date) -> WeekReview {
            var r = record.review(monday)
            r.changes = changes
            return r
        }
    }

    /// Two devices can each have made one for the same week, see `WeekChange.merged`.
    static func latest(_ all: [GymWeekRecord]) -> [Decided] {
        Dictionary(grouping: all.filter { !$0.week.isEmpty }, by: \.week).values.compactMap { same in
            let sorted = same.sorted { ($0.at, $0.id.uuidString) > ($1.at, $1.id.uuidString) }
            guard let first = sorted.first else { return nil }
            return Decided(record: first, others: Array(sorted.dropFirst()), changes: WeekChange.merged(newestFirst: sorted.map(\.changes)),
                           answered: sorted.contains(where: \.answered))
        }
    }
}

extension WeekEffect {
    static func of(_ records: [GymWeekRecord], now: Date = .now) -> WeekEffect {
        of(GymWeekRecord.latest(records).compactMap { r in WeekClock.date(r.record.week).map { ($0, r.changes) } }, now: now)
    }
}

extension WorkoutSession {
    var weekWorkout: WeekWorkout {
        let asked = planned.compactMap { line -> (String, Int)? in
            guard let bar = line.lastIndex(of: "|"), let n = Int(line[line.index(after: bar)...]) else { return nil }
            return (String(line[..<bar]), n)
        }
        let minutes = (finishedAt ?? startedAt).timeIntervalSince(startedAt) / 60
        return WeekWorkout(date: startedAt, dayID: dayID, minutes: min(240, minutes),
                           sets: sets.filter(\.done).sorted { $0.index < $1.index }.map { .init(exerciseID: $0.exerciseID, result: $0.result) },
                           planned: Dictionary(asked, uniquingKeysWith: { a, _ in a }))
    }

    func remember(plan day: ProgramDay) { planned = day.slots.map { "\($0.exerciseID)|\($0.prescription.sets)" } }
}

/// The weekly look at the plan: proposals from the log, and what accepting one changes.
@MainActor
enum GymWeekDoer {
    static func effect(_ context: ModelContext, now: Date = .now) -> WeekEffect {
        .of((try? context.fetch(FetchDescriptor<GymWeekRecord>())) ?? [], now: now)
    }

    /// This week's proposals, or what was decided about them. From Sunday on, for the week to come.
    static func review(_ records: [GymWeekRecord], sessions: [WorkoutSession], days: [WorkoutDay], now: Date = .now) -> (review: WeekReview, answered: Bool)? {
        let week = WeekClock.planned(now), key = WeekClock.key(week)
        if let r = GymWeekRecord.latest(records).first(where: { $0.record.week == key }) { return (r.review(week), r.answered) }
        // Six weeks tell all the rules ask for, and four months how long there was no lighter one.
        let from = week.addingTimeInterval(-120 * 86400)
        let log = sessions.filter { $0.isFinished && $0.startedAt >= from && $0.startedAt < week }.map(\.weekWorkout)
        return GymWeek.review(log, plan: days.map(\.program), week: week, light: WeekEffect.of(records, now: now).light).map { ($0, false) }
    }

    private static func record(_ review: WeekReview, _ context: ModelContext) -> GymWeekRecord {
        let key = WeekClock.key(review.week)
        let all = (try? context.fetch(FetchDescriptor<GymWeekRecord>(predicate: #Predicate { $0.week == key }))) ?? []
        if let r = GymWeekRecord.latest(all).first {
            // From here on there is one record: otherwise the other copy's "used" would come back
            // after a change was taken back here.
            if !r.others.isEmpty {
                r.record.keep(r.review(review.week))
                r.record.answered = r.answered
                r.others.forEach(context.delete)
            }
            return r.record
        }
        let r = GymWeekRecord(week: key)
        r.keep(review)
        context.insert(r)
        return r
    }

    /// Accepts these, or takes them back. False when the plan has changed so that one no longer fits.
    @discardableResult
    static func set(_ ids: Set<String>, used: Bool, in review: WeekReview, context: ModelContext, now: Date = .now) -> Bool {
        let record = record(review, context)
        var next = record.review(review.week), fits = true
        for i in next.changes.indices where ids.contains(next.changes[i].id) && (next.changes[i].state == .used) != used {
            if used {
                guard apply(&next.changes[i], context) else {
                    next.changes[i].state = .left
                    fits = false
                    continue
                }
                next.changes[i].state = .used
                next.changes[i].at = now
            } else {
                takeBack(next.changes[i], context)
                next.changes[i].state = .open
                next.changes[i].at = nil
            }
        }
        record.keep(next)
        try? context.save()
        return fits
    }

    /// Done with it: what wasn't accepted is left as it is.
    static func close(_ review: WeekReview, context: ModelContext) {
        let record = record(review, context)
        var next = record.review(review.week)
        for i in next.changes.indices where next.changes[i].state == .open { next.changes[i].state = .left }
        record.keep(next)
        record.answered = true
        try? context.save()
    }

    // MARK: The plan

    private static func slot(_ id: String?, _ day: WorkoutDay) -> DaySlot? { day.slots.first { $0.exerciseID == id } }

    private static func day(_ id: String, _ context: ModelContext) -> WorkoutDay? {
        (try? context.fetch(FetchDescriptor<WorkoutDay>(predicate: #Predicate { $0.id == id })))?.first
    }

    private static func apply(_ c: inout WeekChange, _ context: ModelContext) -> Bool {
        switch c.kind {
        case .deload, .lighter, .hold, .heavier: return true
        case .start: return c.dayID.flatMap { day($0, context) } != nil
        case .swap:
            guard let day = c.dayID.flatMap({ day($0, context) }), let s = slot(c.exerciseID, day), let new = c.other, slot(new, day) == nil,
                  let to = ExerciseLibrary.exercise(new) else { return false }
            c.was = was(s)
            s.exerciseID = new
            if to.measure != ExerciseLibrary.exercise(c.exerciseID ?? "")?.measure { set(s, to.measure.defaultPrescription) }
            return true
        case .fewerSets, .shorter:
            guard let day = c.dayID.flatMap({ day($0, context) }) else { return false }
            var any = false
            for cut in c.cuts {
                guard let s = slot(cut.exerciseID, day), s.sets == cut.from else { continue }
                s.sets = cut.to
                any = true
            }
            return any
        case .drop:
            guard let day = c.dayID.flatMap({ day($0, context) }), let s = slot(c.exerciseID, day) else { return false }
            c.was = was(s)
            day.slots.removeAll { $0 === s }
            context.delete(s)
            return true
        }
    }

    /// Only what is still as the change left it; what you changed since stands.
    private static func takeBack(_ c: WeekChange, _ context: ModelContext) {
        guard let day = c.dayID.flatMap({ day($0, context) }) else { return }
        switch c.kind {
        case .swap:
            guard let s = slot(c.other, day), let old = c.exerciseID, slot(old, day) == nil else { return }
            let other = ExerciseLibrary.exercise(s.exerciseID)?.measure != ExerciseLibrary.exercise(old)?.measure
            s.exerciseID = old
            if other, let w = c.was { set(s, Prescription(sets: w.sets, low: w.low, high: w.high)) }
        case .fewerSets, .shorter:
            for cut in c.cuts {
                if let s = slot(cut.exerciseID, day), s.sets == cut.to { s.sets = cut.from }
            }
        case .drop:
            guard let id = c.exerciseID, slot(id, day) == nil, let w = c.was else { return }
            day.slots.append(DaySlot(exerciseID: id, order: w.order, prescription: Prescription(sets: w.sets, low: w.low, high: w.high), restSeconds: w.rest))
        case .deload, .lighter, .hold, .heavier, .start: break
        }
    }

    private static func was(_ s: DaySlot) -> WeekChange.Slot { .init(sets: s.sets, low: s.low, high: s.high, rest: s.restSeconds, order: s.order) }

    private static func set(_ s: DaySlot, _ p: Prescription) {
        s.sets = p.sets
        s.low = p.low
        s.high = p.high
    }
}

/// The coach's few sentences about this week's changes, asked once for as long as the app is open.
@MainActor
enum GymWeekWords {
    private static var kept: [String: String] = [:]

    static func about(_ review: WeekReview, history: GymHistory) async -> String? {
        guard GymWeek.asksCoach(review), ServerConfig.isConfigured || SayEngine.isTesting else { return nil }
        let question = GymWeek.question(review)
        if let known = kept[question] { return known }
        let answer = try? await ServerAPI.gymAdvice(question: question, history: history.coachSummary(8), notify: false).answer
        let words = answer?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !words.isEmpty else { return nil }
        kept[question] = words
        return words
    }
}
