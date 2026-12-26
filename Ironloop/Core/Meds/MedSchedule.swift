import Foundation

/// Pure schedule logic, kept free of SwiftData so it can be unit tested.
struct MedSchedule: Hashable {
    /// Minutes after midnight.
    let times: [Int]
    /// 1 = Sunday ... 7 = Saturday. Empty means every day.
    let weekdays: [Int]
    let start: Date
    let end: Date?

    /// Whether the medicine is due at all on the given day.
    func isScheduled(on day: Date, calendar: Calendar = .current) -> Bool {
        let d = calendar.startOfDay(for: day)
        if d < calendar.startOfDay(for: start) { return false }
        if let end, d > calendar.startOfDay(for: end) { return false }
        if weekdays.isEmpty { return true }
        return weekdays.contains(calendar.component(.weekday, from: d))
    }

    /// Exact dose times on the given day.
    func doses(on day: Date, calendar: Calendar = .current) -> [Date] {
        guard isScheduled(on: day, calendar: calendar) else { return [] }
        let d = calendar.startOfDay(for: day)
        return times.sorted().compactMap { calendar.clock($0, on: d) }.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
    }

    /// Average doses per day over a week, used for refill estimates.
    var dosesPerDay: Double {
        let days = weekdays.isEmpty ? 7 : Set(weekdays).count
        return Double(times.count * days) / 7
    }
}

extension Calendar {
    /// When the clock shows `minutes` after midnight on the day starting at `day`. A time the clock skips that night is
    /// as long after midnight as it always is; one it shows twice is the first.
    func clock(_ minutes: Int, on day: Date) -> Date? {
        guard let at = date(byAdding: .minute, value: minutes, to: day) else { return nil }
        let c = dateComponents([.hour, .minute], from: at)
        // Any day but the two on which the clocks change.
        if (c.hour ?? 0) * 60 + (c.minute ?? 0) == minutes { return at }
        guard let shown = date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) else { return at }
        return component(.minute, from: shown) == minutes % 60 && component(.hour, from: shown) == minutes / 60 ? shown : at
    }
}

enum DoseState: Equatable {
    case taken(Date)
    case skipped
    /// Past its time plus grace and not logged.
    case missed
    /// Due now (within the grace window).
    case due
    case upcoming
}

enum MedLogic {
    /// A course is over the day after its last day.
    static func courseEnded(end: Date?, now: Date, calendar: Calendar = .current) -> Bool {
        guard let end else { return false }
        return calendar.startOfDay(for: end) < calendar.startOfDay(for: now)
    }

    /// Whether an ended course can be put away: its last evening dose can still be taken for a
    /// while after midnight, so not before that counts as missed.
    static func canClose(end: Date?, now: Date, calendar: Calendar = .current) -> Bool {
        courseEnded(end: end, now: now.addingTimeInterval(-grace), calendar: calendar)
    }

    /// Times (minutes after midnight) other medicines already use, most common first, so a new
    /// medicine lands on the same reminder as the rest.
    static func usualTimes(_ existing: [[Int]]) -> [Int] {
        var count: [Int: Int] = [:]
        for times in existing { for t in Set(times) { count[t, default: 0] += 1 } }
        return count.keys.sorted { (count[$0]!, -$0) > (count[$1]!, -$1) }
    }

    /// Time for "Add another time": a usual time not yet listed, else 12 hours after the last.
    static func nextTime(after listed: [Int], usual: [Int]) -> Int {
        if let t = usual.first(where: { !listed.contains($0) }) { return t }
        return ((listed.last ?? 9 * 60) + 12 * 60) % (24 * 60)
    }

    /// One-tap notes for the medicine form.
    static let noteChips = ["After food", "Before food", "Empty stomach", "With water", "At bedtime"]

    static func toggled(note: String, chip: String) -> String {
        var parts = note.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let i = parts.firstIndex(where: { $0.caseInsensitiveCompare(chip) == .orderedSame }) {
            parts.remove(at: i)
        } else {
            parts.append(parts.isEmpty ? chip : chip.lowercased())
        }
        let joined = parts.joined(separator: ", ")
        return joined.prefix(1).uppercased() + joined.dropFirst()
    }

    /// How long after the scheduled time a dose still counts as "due" rather than "missed".
    static let grace = DoseWindow.grace

    static func state(scheduled: Date, takenAt: Date?, skipped: Bool, now: Date = .now) -> DoseState {
        if let takenAt { return .taken(takenAt) }
        if skipped { return .skipped }
        if now >= scheduled.addingTimeInterval(grace) { return .missed }
        if now >= scheduled.addingTimeInterval(-30 * 60) { return .due }
        return .upcoming
    }

    /// Days of stock left, rounded down. Nil when stock is not tracked or nothing is scheduled.
    static func daysLeft(stock: Int?, unitsPerDose: Int, dosesPerDay: Double) -> Int? {
        guard let stock, dosesPerDay > 0, unitsPerDose > 0 else { return nil }
        return Int((Double(stock) / (Double(unitsPerDose) * dosesPerDay)).rounded(.down))
    }

    /// True when this change is the one that brings the stock down to the warning, not every one after.
    static func wentLow(from before: Int?, to after: Int?, unitsPerDose: Int, dosesPerDay: Double, warnDays: Int) -> Bool {
        guard let had = daysLeft(stock: before, unitsPerDose: unitsPerDose, dosesPerDay: dosesPerDay),
              let left = daysLeft(stock: after, unitsPerDose: unitsPerDose, dosesPerDay: dosesPerDay) else { return false }
        return had > warnDays && left <= warnDays
    }

    /// Share of past doses taken (0...1) over the given scheduled doses; nil when none are past.
    static func adherence(_ doses: [(scheduled: Date, taken: Bool)], now: Date = .now) -> Double? {
        let past = doses.filter { $0.scheduled.addingTimeInterval(grace) <= now }
        guard !past.isEmpty else { return nil }
        return Double(past.filter(\.taken).count) / Double(past.count)
    }

    /// What "Took my meds" covers: doses due now (see `DoseWindow`), whichever side of midnight
    /// they are on. Never one missed earlier: this morning's forgotten pill stays missed until
    /// you say otherwise on the Meds screen.
    static func dueNow(_ schedule: MedSchedule, addedAt: Date, now: Date, calendar: Calendar = .current) -> [Date] {
        (-1...1).compactMap { calendar.date(byAdding: .day, value: $0, to: now) }
            .flatMap { schedule.doses(on: $0, calendar: calendar) }
            .filter { DoseWindow.isDue($0, at: now) && $0 >= addedAt.addingTimeInterval(-60) }
    }

    /// The doses the Meds screen and the Home tile go by: today's, and around midnight also last
    /// night's until they count as missed, and tomorrow's first once it is due.
    static func listed(_ schedule: MedSchedule, addedAt: Date, now: Date, calendar: Calendar = .current) -> [Date] {
        let today = calendar.startOfDay(for: now)
        let lastNight = calendar.date(byAdding: .day, value: -1, to: today).map { schedule.doses(on: $0, calendar: calendar) } ?? []
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today).map { schedule.doses(on: $0, calendar: calendar) } ?? []
        return (lastNight.filter { !DoseWindow.isMissed($0, at: now) } + schedule.doses(on: today, calendar: calendar)
            + tomorrow.filter { DoseWindow.isDue($0, at: now) })
            // Doses scheduled before the medicine was added never count as missed.
            .filter { $0 >= addedAt.addingTimeInterval(-60) }
    }

    struct Marked: Equatable {
        var name: String
        var time: Date
    }

    /// Siri's answer to "took my meds": how many, which and what time, and what it left alone.
    static func spoken(taken: [Marked], missed: [Marked], label: (Date) -> String = { $0.formatted(date: .omitted, time: .shortened) }) -> String {
        func list(_ m: [Marked]) -> String {
            let all = m.sorted { ($0.time, $0.name) < ($1.time, $1.name) }.map { "\($0.name) (\(label($0.time)))" }
            return all.count < 2 ? all.joined() : all.dropLast().joined(separator: ", ") + " and " + all[all.count - 1]
        }
        let first = switch taken.count {
        case 0: "Nothing is due right now."
        case 1: "Marked \(list(taken)) as taken."
        default: "Marked \(taken.count) doses as taken: \(list(taken))."
        }
        if missed.isEmpty { return first }
        return "\(first) Not marked, from earlier today: \(list(missed)). If you took \(missed.count == 1 ? "it" : "them"), tick \(missed.count == 1 ? "it" : "them") off in Meds."
    }

    /// What the refill card says is left.
    static func stockLeft(stock: Int, days: Int, perDose: Int = 1) -> String {
        if stock <= 0 { return "Out of stock" }
        if stock < perDose { return "Not enough left for a dose" }
        if days <= 0 { return "Less than a day left" }
        return "About \(days) day\(days == 1 ? "" : "s") left"
    }

    /// Where a logged dose belongs after the medicine's times change (minutes after midnight), so
    /// moving 9:00 to 10:00 after taking it doesn't ask you to take it again. Only when the
    /// number of doses stayed the same; otherwise there's no telling which is which.
    static func movedTimes(from old: [Int], to new: [Int]) -> [Int: Int] {
        guard old.count == new.count else { return [:] }
        // Times kept as they were stay put; only the changed ones pair up, in order.
        let gone = old.filter { !new.contains($0) }.sorted(), came = new.filter { !old.contains($0) }.sorted()
        guard gone.count == came.count else { return [:] }
        return Dictionary(zip(gone, came), uniquingKeysWith: { a, _ in a })
    }

    static func timeLabel(minutes: Int) -> String {
        var c = DateComponents()
        c.hour = minutes / 60
        c.minute = minutes % 60
        let date = Calendar.current.date(from: c) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }
}
