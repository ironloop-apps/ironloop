import Foundation

/// What the widgets show. The app writes it into the App Group folder whenever data changes;
/// the widgets only read it, so they never open the database. Times are stored, not
/// statuses, so a widget stays right as the day moves on without the app running.
struct WidgetSnapshot: Codable, Equatable {
    var made: Date = .now
    /// How many days ahead, counting today, the snapshot holds doses and planned meals.
    static let horizonDays = 7
    /// Scheduled doses from the start of today for the next `horizonDays` days.
    var doses: [Dose] = []
    var hasMeds = false
    var gym = Gym()
    var habits: [HabitItem] = []
    var dues: [Due] = []
    var countdowns: [CountdownItem] = []
    var lists: [ListItems] = []
    var air: Air?
    /// nil in snapshots written before Meals existed.
    var meals: Meals?
    /// Where the times of its doses and the days of its bills were worked out, see `DayZone`; nil in older snapshots.
    var zone: String?

    struct Dose: Codable, Equatable, Identifiable {
        var medID: UUID
        var name: String
        var amount: String
        var time: Date
        var taken = false
        var skipped = false
        var id: String { "\(medID.uuidString)#\(Int(time.timeIntervalSince1970))" }
    }

    struct Gym: Codable, Equatable {
        var hasPlan = false
        var inProgress = false
        /// The workout in progress, or the next plan day.
        var title: String?
        var setsDone = 0
        var setsTotal = 0
        var exercises: [String] = []
        var minutes: Int?
        var lastWorkout: Date?
        /// Why this day, e.g. "Legs not worked in 6 days".
        var reason: String?
    }

    struct HabitItem: Codable, Equatable, Identifiable {
        var id: UUID
        var name: String
        var symbol: String
        /// Calendar weekdays (1 = Sunday); empty means every day.
        var weekdays: [Int]
        /// Start of each day it was done, recent days only.
        var doneDays: [Date]
    }

    struct Due: Codable, Equatable, Identifiable {
        var id: UUID
        var name: String
        var symbol: String
        var due: Date
        var paid: Bool
        var amount: Double?
        /// The following cycle's due date when this one is paid; nil in older snapshots.
        var nextDue: Date?
        /// Pays itself: moves on once its day has passed; nil in older snapshots.
        var autoPays: Bool?
    }

    struct CountdownItem: Codable, Equatable, Identifiable {
        var id: UUID
        var title: String
        var symbol: String
        var date: Date
        var since: Bool
        var yearly: Bool
        /// 29 February for a yearly date that began on it; nil in older snapshots.
        var anchor: Int?
    }

    struct ListItems: Codable, Equatable, Identifiable {
        var key: String
        var name: String
        var symbol: String
        var items: [Item]
        var id: String { key }

        struct Item: Codable, Equatable, Identifiable {
            var id: UUID
            var text: String
            var remindAt: Date?
        }
    }

    struct Meals: Codable, Equatable {
        /// From the start of today for the next `horizonDays` days, in eating order.
        var items: [Item] = []
        var kcalTarget: Int?
        var proteinTarget: Int?

        struct Item: Codable, Equatable, Identifiable {
            var id: UUID
            var slot: String
            var title: String
            var date: Date
            var eaten: Bool
            var kcal: Double?
            var protein: Double?
        }
    }

    struct Air: Codable, Equatable {
        var place: String
        var fetchedAt: Date
        var aqi: Int?
        /// IndianAQI category, 0 good ... 5 severe.
        var level: Int?
        var category: String?
        var temperature: Double
        var high: Double
        var low: Double
        var symbol: String
        var summary: String
    }
}

// MARK: - What the widgets work out from it

/// When a dose can be answered with a plain "took my meds": from half an hour before its time
/// until two hours after. Past that it is missed, and only you can say what happened to it, dose
/// by dose. The app, the widgets, Siri and the lock screen all go by this.
enum DoseWindow {
    static let early: TimeInterval = 30 * 60
    static let grace: TimeInterval = 2 * 3600

    static func isMissed(_ time: Date, at now: Date) -> Bool { time.addingTimeInterval(grace) <= now }
    static func isDue(_ time: Date, at now: Date) -> Bool { time <= now.addingTimeInterval(early) && !isMissed(time, at: now) }
}

extension WidgetSnapshot.Due {
    /// What to show on `now`: a due that was paid for its date is open again once that day has
    /// passed and the next cycle has started.
    func shown(at now: Date, calendar: Calendar = .current) -> WidgetSnapshot.Due {
        let auto = autoPays == true
        guard paid || auto, calendar.startOfDay(for: now) > calendar.startOfDay(for: due) else { return self }
        var d = self
        guard let next = nextDue else {
            // A one-off that paid itself is done.
            if auto { d.paid = true }
            return d
        }
        d.due = next
        d.paid = false
        d.nextDue = nil
        return d
    }
}

extension WidgetSnapshot {
    /// With the same days and times on the clock in this time zone, until the app has been up again.
    func here(_ now: TimeZone = Calendar.current.timeZone) -> WidgetSnapshot {
        guard let zone, zone != now.identifier else { return self }
        var s = self
        for i in doses.indices { s.doses[i].time = DayZone.here(doses[i].time, from: zone, to: now) }
        for i in dues.indices {
            s.dues[i].due = DayZone.here(dues[i].due, from: zone, to: now)
            s.dues[i].nextDue = dues[i].nextDue.map { DayZone.here($0, from: zone, to: now) }
        }
        for i in countdowns.indices { s.countdowns[i].date = DayZone.here(countdowns[i].date, from: zone, to: now) }
        s.zone = now.identifier
        return s
    }

    struct MedsSummary: Equatable {
        var total = 0
        var taken = 0
        /// Today's doses past their time for good, neither taken nor skipped.
        var missed = 0
        /// The first dose that can still be taken: due now, later today, or tomorrow's first.
        var next: Dose?
        var nextIsTomorrow = false
        /// What "Took it" marks. Just after midnight that includes last night's late dose.
        var pendingNow: [Dose] = []
        /// Due now, and more than half an hour past its time.
        var overdue = false
    }

    func meds(at now: Date, calendar: Calendar = .current) -> MedsSummary {
        let today = doses.filter { calendar.isDate($0.time, inSameDayAs: now) }
        var s = MedsSummary()
        s.total = today.count
        s.taken = today.filter(\.taken).count
        let open = today.filter { !$0.taken && !$0.skipped }.sorted { $0.time < $1.time }
        s.missed = open.filter { DoseWindow.isMissed($0.time, at: now) }.count
        s.pendingNow = doses.filter { !$0.taken && !$0.skipped && DoseWindow.isDue($0.time, at: now) }.sorted { $0.time < $1.time }
        s.overdue = s.pendingNow.contains { $0.time < now.addingTimeInterval(-30 * 60) }
        if let first = s.pendingNow.first ?? open.first(where: { !DoseWindow.isMissed($0.time, at: now) }) {
            s.next = first
        } else if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) {
            s.next = doses.filter { calendar.isDate($0.time, inSameDayAs: tomorrow) && !$0.taken && !$0.skipped }
                .min { $0.time < $1.time }
            s.nextIsTomorrow = s.next != nil
        }
        return s
    }

    func habitsToday(at now: Date, calendar: Calendar = .current) -> [(habit: HabitItem, done: Bool)] {
        let day = calendar.startOfDay(for: now)
        return habits
            .filter { HabitLogic.isScheduled($0.weekdays, on: day, calendar: calendar) }
            .map { h in (h, h.doneDays.contains { calendar.isDate($0, inSameDayAs: day) }) }
    }

    /// Unpaid bills and renewals, soonest first, with whole days until due (negative when overdue).
    func openDues(at now: Date, calendar: Calendar = .current) -> [(due: Due, days: Int)] {
        dues.map { $0.shown(at: now, calendar: calendar) }
            .filter { !$0.paid }
            .map { ($0, DueRule.daysUntil($0.due, from: now, calendar: calendar)) }
            .sorted { $0.1 < $1.1 }
    }

    /// Upcoming countdowns, soonest first, with the date moved on for yearly ones.
    func upcomingCountdowns(at now: Date, calendar: Calendar = .current) -> [(item: CountdownItem, days: Int)] {
        countdowns.filter { !$0.since }
            .map { c -> (CountdownItem, Int) in
                let date = c.yearly ? CountdownLogic.nextYearly(c.date, anchor: c.anchor, now: now, calendar: calendar) : c.date
                return (c, CountdownLogic.days(to: date, from: now, calendar: calendar))
            }
            .filter { $0.1 >= 0 }
            .sorted { $0.1 < $1.1 }
    }

    struct MealsSummary: Equatable {
        var today: [Meals.Item] = []
        /// The next planned meal today, or tomorrow's first.
        var next: Meals.Item?
        var nextIsTomorrow = false
        var kcal: Double?
        var protein: Double?
    }

    func mealsToday(at now: Date, calendar: Calendar = .current) -> MealsSummary {
        let all = meals?.items ?? []
        var s = MealsSummary()
        s.today = all.filter { calendar.isDate($0.date, inSameDayAs: now) }
        let eaten = s.today.filter(\.eaten)
        let k = eaten.compactMap(\.kcal), p = eaten.compactMap(\.protein)
        s.kcal = k.isEmpty ? nil : k.reduce(0, +)
        s.protein = p.isEmpty ? nil : p.reduce(0, +)
        // A plan from more than two hours ago that wasn't ticked isn't what's next.
        s.next = s.today.first { !$0.eaten && $0.date > now.addingTimeInterval(-2 * 3600) }
        if s.next == nil, let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) {
            s.next = all.first { !$0.eaten && calendar.isDate($0.date, inSameDayAs: tomorrow) }
            s.nextIsTomorrow = s.next != nil
        }
        return s
    }

    func list(_ key: String?) -> ListItems? {
        if let key, let l = lists.first(where: { $0.key == key }) { return l }
        return lists.first { $0.key == "todo" } ?? lists.first
    }

    /// When the widgets should redraw on their own: when a dose can be ticked, is due, is half an
    /// hour late and is missed, and each midnight, over the next day.
    func refreshDates(from now: Date, calendar: Calendar = .current) -> [Date] {
        let horizon = now.addingTimeInterval(24 * 3600)
        var dates: Set<Date> = [now]
        for d in doses where !d.taken && !d.skipped {
            for t in [d.time.addingTimeInterval(-DoseWindow.early), d.time, d.time.addingTimeInterval(30 * 60 + 1), d.time.addingTimeInterval(DoseWindow.grace)] where t > now && t <= horizon { dates.insert(t) }
        }
        for m in meals?.items ?? [] where !m.eaten {
            // When "Had it" appears, and when an unticked plan stops being next.
            for t in [m.date.addingTimeInterval(-2 * 3600), m.date.addingTimeInterval(2 * 3600 + 1)] where t > now && t <= horizon { dates.insert(t) }
        }
        if let midnight = calendar.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime) {
            dates.insert(midnight)
        }
        return dates.sorted()
    }
}

// MARK: - Taps on widgets

/// Something done from a widget. Applied to the database by the app; also applied to the
/// snapshot right away so the widget shows it without waiting for the app.
enum WidgetAction: Codable, Equatable {
    case takeDose(medID: UUID, time: Date, at: Date)
    /// Every dose due now (see `DoseWindow`), never one missed earlier.
    case takeDue(at: Date)
    case habit(id: UUID, day: Date, done: Bool)
    case itemDone(id: UUID)
    /// Had a planned meal.
    case mealEaten(id: UUID)
}

extension WidgetSnapshot {
    mutating func apply(_ action: WidgetAction, calendar: Calendar = .current) {
        switch action {
        case let .takeDose(medID, time, _):
            for i in doses.indices where doses[i].medID == medID && doses[i].time == time { doses[i].taken = true }
        case let .takeDue(at):
            for i in doses.indices where DoseWindow.isDue(doses[i].time, at: at) && !doses[i].skipped {
                doses[i].taken = true
            }
        case let .habit(id, day, done):
            guard let i = habits.firstIndex(where: { $0.id == id }) else { return }
            let d = calendar.startOfDay(for: day)
            habits[i].doneDays.removeAll { calendar.isDate($0, inSameDayAs: d) }
            if done { habits[i].doneDays.append(d) }
        case let .itemDone(id):
            for i in lists.indices { lists[i].items.removeAll { $0.id == id } }
        case let .mealEaten(id):
            if let i = meals?.items.firstIndex(where: { $0.id == id }) { meals?.items[i].eaten = true }
        }
    }
}

// MARK: - Shared folder

enum WidgetStore {
    static let snapshotFile = "widget-snapshot.json"
    static let actionsFile = "widget-actions.json"

    /// "group." + the app's bundle ID; the widget extension's ID is the app's plus ".widgets".
    static func groupID(bundleID: String?) -> String? {
        guard var id = bundleID, !id.isEmpty else { return nil }
        if id.hasSuffix(".widgets") { id.removeLast(".widgets".count) }
        return "group." + id
    }

    /// The App Group folder, or the app's own Application Support folder when there's no
    /// group (unsigned simulator builds), so the app side still works.
    static var folder: URL {
        #if canImport(Darwin)
        if let group = groupID(bundleID: Bundle.main.bundleIdentifier),
           let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) {
            return url
        }
        #endif
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        return e
    }

    private static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }

    static func read(in dir: URL = folder) -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(snapshotFile)) else { return nil }
        return (try? decoder().decode(WidgetSnapshot.self, from: data))?.here()
    }

    /// Writes the snapshot; false when it is unchanged (apart from its time), so callers can
    /// skip asking the widgets to reload.
    @discardableResult
    static func write(_ snapshot: WidgetSnapshot, in dir: URL = folder) -> Bool {
        if var old = read(in: dir) {
            old.made = snapshot.made
            if old == snapshot { return false }
        }
        guard let data = try? encoder().encode(snapshot) else { return false }
        try? data.write(to: dir.appendingPathComponent(snapshotFile), options: .atomic)
        return true
    }

    static func pending(in dir: URL = folder) -> [WidgetAction] {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(actionsFile)) else { return [] }
        return (try? decoder().decode([WidgetAction].self, from: data)) ?? []
    }

    /// Queues an action for the app and shows it in the snapshot straight away.
    static func record(_ action: WidgetAction, in dir: URL = folder) {
        let queue = pending(in: dir) + [action]
        if let data = try? encoder().encode(queue) {
            try? data.write(to: dir.appendingPathComponent(actionsFile), options: .atomic)
        }
        if var s = read(in: dir) {
            s.apply(action)
            if let data = try? encoder().encode(s) {
                try? data.write(to: dir.appendingPathComponent(snapshotFile), options: .atomic)
            }
        }
    }

    static let openFile = "widget-open.txt"

    /// A control asks the app to open somewhere (ironloop://...); the app takes it when it comes up.
    static func requestOpen(_ url: URL, in dir: URL = folder) {
        try? Data(url.absoluteString.utf8).write(to: dir.appendingPathComponent(openFile), options: .atomic)
    }

    static func takeOpenRequest(in dir: URL = folder) -> URL? {
        let file = dir.appendingPathComponent(openFile)
        guard let data = try? Data(contentsOf: file) else { return nil }
        try? FileManager.default.removeItem(at: file)
        return URL(string: String(decoding: data, as: UTF8.self))
    }

    /// Takes the queued actions, leaving the queue empty.
    static func drain(in dir: URL = folder) -> [WidgetAction] {
        let queue = pending(in: dir)
        if !queue.isEmpty { try? FileManager.default.removeItem(at: dir.appendingPathComponent(actionsFile)) }
        return queue
    }
}
