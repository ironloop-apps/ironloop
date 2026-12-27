import Foundation

/// The day and the time on the clock that a stored date means, wherever the phone is now. A dose planned for 9:00 on
/// Monday and a bill due on the 5th stay that when you travel, but a stored date is a moment, and the clock shows
/// another time at that moment elsewhere. So a record keeps the time zone its dates were written in, and they are read
/// as the same day and time here.
enum DayZone {
    static var current: String { Calendar.current.timeZone.identifier }

    /// `date` as written in `zone`, for here. Nil: not known, so taken as it is.
    static func here(_ date: Date, from zone: String?, to here: TimeZone = Calendar.current.timeZone) -> Date {
        guard let zone, zone != here.identifier, let from = TimeZone(identifier: zone) else { return date }
        return moved(date, from: from, to: here)
    }

    /// The other way: a date as it is here, for a record written in `zone`.
    static func there(_ date: Date, in zone: String?, from here: TimeZone = Calendar.current.timeZone) -> Date {
        guard let zone, zone != here.identifier, let to = TimeZone(identifier: zone) else { return date }
        return moved(date, from: here, to: to)
    }

    private static func calendar(_ zone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }

    static func moved(_ date: Date, from: TimeZone, to: TimeZone) -> Date {
        guard from.secondsFromGMT(for: date) != to.secondsFromGMT(for: date) else { return date }
        var c = calendar(from).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let minutes = (c.hour ?? 0) * 60 + (c.minute ?? 0), second = c.second ?? 0
        // Some days have no midnight.
        (c.hour, c.minute, c.second) = (12, 0, 0)
        let cal = calendar(to)
        guard let day = cal.date(from: c), let at = cal.clock(minutes, on: cal.startOfDay(for: day)) else { return date }
        let part = date.timeIntervalSince1970
        return at.addingTimeInterval(TimeInterval(second) + part - part.rounded(.down))
    }

    /// `there`, for what has to be found again under exactly this time, as the stock's notes do. One the clock skipped
    /// that night in `zone` can't be written there. It is written as the time it was instead, and the seconds, which no
    /// dose has, say how many half hours that is off.
    static func noted(_ slot: Date, in zone: String?, from here: TimeZone = Calendar.current.timeZone) -> Date {
        let there = there(slot, in: zone, from: here), off = self.here(there, from: zone, to: here).timeIntervalSince(slot) / 1800
        return (1...9).contains(off) && off == off.rounded() ? there.addingTimeInterval(off) : there
    }

    /// How a record of the dose at `slot` is written: in the zone its medicine is in, so an older version of the app at
    /// home finds the time it expects. Not when the clock skips that time there.
    static func written(_ slot: Date, in zone: String?) -> (date: Date, zone: String) {
        let date = there(slot, in: zone)
        guard let zone, here(date, from: zone) == slot else { return (slot, current) }
        return (date, zone)
    }

    /// A day here, for a record written in `zone`. Not known which: at 10:30 in Greenwich, when it is that same day from
    /// Hawaii to New Zealand. The second tells it from a midnight elsewhere.
    static func day(_ date: Date, in zone: String?) -> Date {
        guard zone == nil else { return there(date, in: zone) }
        var c = calendar(Calendar.current.timeZone).dateComponents([.year, .month, .day], from: date)
        (c.hour, c.minute, c.second) = (10, 30, 1)
        return calendar(.gmt).date(from: c) ?? date
    }

    static func isMidnight(_ date: Date, in zone: String) -> Bool {
        TimeZone(identifier: zone).map { calendar($0).startOfDay(for: date) == date } ?? false
    }

    /// Where the start of a day was written, for a record in `zone`. An older version on another device writes its own
    /// midnight into it.
    static func zone(ofMidnight date: Date, in zone: String?) -> String? {
        guard let zone, !isMidnight(date, in: zone) else { return zone }
        return [current, home].compactMap { $0 }.first { isMidnight(date, in: $0) } ?? zone
    }

    /// Reads what `noted` wrote, on any phone.
    static func readNote(_ date: Date, zone: String?, made: Date?, to here: TimeZone = Calendar.current.timeZone) -> Date {
        let seconds = Int(date.timeIntervalSince1970.rounded()) % 60
        guard zone != nil, (1...9).contains(seconds) else { return slot(date, zone: zone, made: made, to: here) }
        let cal = calendar(here), at = self.here(date.addingTimeInterval(-TimeInterval(seconds)), from: zone, to: here)
        let c = cal.dateComponents([.hour, .minute], from: at)
        return cal.clock(max(0, (c.hour ?? 0) * 60 + (c.minute ?? 0) - seconds * 30), on: cal.startOfDay(for: at)) ?? at
    }

    /// The time a dose was planned for. Versions of the app that kept no zone counted the minutes from midnight, which on
    /// the day the clocks change isn't what the clock shows.
    /// - Parameter made: when it was logged.
    static func slot(_ date: Date, zone: String?, made: Date?, to here: TimeZone = Calendar.current.timeZone) -> Date {
        if let zone { return self.here(date, from: zone, to: here) }
        let from = remembered(before: made).flatMap(TimeZone.init(identifier:)) ?? here
        let cal = calendar(from), day = cal.startOfDay(for: date)
        var date = date
        if from.secondsFromGMT(for: day) != from.secondsFromGMT(for: date) {
            date = cal.clock(Int((date.timeIntervalSince(day) / 60).rounded()), on: day) ?? date
        }
        return moved(date, from: from, to: here)
    }

    // MARK: Records from before a zone was kept

    static let zoneKey = "records.zone", sinceKey = "records.zoneSince"

    /// The zone that records without one were made in, if this phone knows, for one made at `made`. What is newer than
    /// that comes from an older version on another device, wherever that is, and is taken as it is.
    static func remembered(before made: Date?) -> String? {
        guard let zone = UserDefaults.standard.string(forKey: zoneKey) else { return nil }
        if let made, made.timeIntervalSince1970 > UserDefaults.standard.double(forKey: sinceKey) { return nil }
        return zone
    }

    static var home: String? { remembered(before: nil) }

    static func remember(_ zone: String, now: Date = .now) {
        UserDefaults.standard.set(zone, forKey: zoneKey)
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: sinceKey)
    }

    /// Whether records without a zone were made in this one: nearly all days start at midnight here. Otherwise you are
    /// away right now, or were for much of it, and it is left open. Doses say less, as a medicine's time can have been
    /// changed since: they count when there are no days, and can only object when there are few.
    /// - Parameter doses: each with the times of its medicine, in minutes after midnight.
    static func fits(doses: [(at: Date, times: [Int])], days: [Date], in zone: TimeZone = Calendar.current.timeZone) -> Bool {
        let cal = calendar(zone)
        // Every eight hours is every eight hours elsewhere too.
        var even: [[Int]: Bool] = [:]
        let told = doses.filter { dose in
            if let known = even[dose.times] { return !known }
            let times = Set(dose.times), same = stride(from: 15, to: 1440, by: 15).contains { by in Set(times.map { ($0 + by) % 1440 }) == times }
            even[dose.times] = same
            return !same
        }
        let good = told.filter { $0.times.contains(Int(($0.at.timeIntervalSince(cal.startOfDay(for: $0.at)) / 60).rounded())) }.count
        guard !days.isEmpty else { return !told.isEmpty && good * 10 >= told.count * 9 }
        guard days.filter({ cal.startOfDay(for: $0) == $0 }).count * 4 >= days.count * 3 else { return false }
        // One bill paid on a trip isn't home.
        return days.count >= 7 || told.isEmpty || good * 4 >= told.count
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
        // A time that isn't there today can come back as tomorrow's.
        guard let shown = date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day), isDate(shown, inSameDayAs: day) else { return at }
        return component(.minute, from: shown) == minutes % 60 && component(.hour, from: shown) == minutes / 60 ? shown : at
    }
}
