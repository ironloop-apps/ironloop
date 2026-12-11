import SwiftData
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
        return times.sorted().compactMap { calendar.date(byAdding: .minute, value: $0, to: d) }
    }

    /// Average doses per day over a week, used for refill estimates.
    var dosesPerDay: Double {
        let days = weekdays.isEmpty ? 7 : Set(weekdays).count
        return Double(times.count * days) / 7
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

    /// Pauses medicines whose course has ended, so they leave the schedule, Home and the
    /// Emergency card by themselves. Their history stays.
    @MainActor
    static func closeEndedCourses(context: ModelContext, now: Date = .now) {
        let meds = (try? context.fetch(FetchDescriptor<Medication>())) ?? []
        var changed = false
        for med in meds where med.isActive && courseEnded(end: med.endDate, now: now) {
            med.isActive = false
            changed = true
        }
        if changed { try? context.save() }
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
    static let grace: TimeInterval = 2 * 3600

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

    /// Share of past doses taken (0...1) over the given scheduled doses; nil when none are past.
    static func adherence(_ doses: [(scheduled: Date, taken: Bool)], now: Date = .now) -> Double? {
        let past = doses.filter { $0.scheduled.addingTimeInterval(grace) <= now }
        guard !past.isEmpty else { return nil }
        return Double(past.filter(\.taken).count) / Double(past.count)
    }

    static func timeLabel(minutes: Int) -> String {
        var c = DateComponents()
        c.hour = minutes / 60
        c.minute = minutes % 60
        let date = Calendar.current.date(from: c) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }
}
