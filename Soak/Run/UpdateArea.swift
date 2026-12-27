import Foundation

/// Records an older version made at home, without a time zone, met by this one: updated at home or on a trip, and also
/// on the day after the clocks changed. One device is used at a time and both sync in between, so everything can be
/// checked to the last unit.
@MainActor
final class UpdateArea: Area {
    static let title = "Updating from an older version"

    /// The days before some are the ones the clocks change.
    static let startDays: [(Int, Int, Int)] = [(2027, 1, 11), (2027, 11, 1), (2027, 3, 29), (2027, 11, 8), (2027, 3, 15), (2027, 10, 4), (2027, 4, 5)]
    static let times: [[Int]] = [[540], [480, 540], [540, 570], [480, 1200], [360, 840, 1320]]

    // home, where you update, the day; times, changed since, days of ticks; the bill, its date, paid before
    static let setup = [4, 4, startDays.count, times.count, 2, 3, 4, 4, 2]

    enum Do: Int, CaseIterable { case take, undo, refill, end, pay, unpay, date, travel, wait, open, meet }

    static let ops: [Op] = Do.allCases.map { d in
        switch d {
        case .take: Op(name: "take", weight: 22, a: 4, kind: "take")
        case .undo: Op(name: "undo", weight: 8, a: 4, kind: "untake")
        case .refill: Op(name: "refill", weight: 5, kind: "number")
        case .end: Op(name: "end", weight: 5, a: 2, kind: "plan")
        case .pay: Op(name: "pay", weight: 12, kind: "pay")
        case .unpay: Op(name: "unpay", weight: 6, kind: "unpay")
        case .date: Op(name: "date", weight: 4, a: 2, kind: "date")
        case .travel: Op(name: "travel", weight: 12, a: 4, kind: "zone")
        case .wait: Op(name: "wait", weight: 14, a: 4)
        case .open: Op(name: "open", weight: 6)
        case .meet: Op(name: "meet", weight: 6, kind: "sync")
        }
    }

    init() {}

    /// A day, or a time on one, as you read it anywhere.
    private struct Label: Hashable, Comparable {
        let day: Int, minute: Int
        init(_ d: Date, time: Bool = true) {
            let c = World.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: d)
            day = c.year! * 10_000 + c.month! * 100 + c.day!
            minute = time ? c.hour! * 60 + c.minute! : 0
        }
        static func < (a: Label, b: Label) -> Bool { (a.day, a.minute) < (b.day, b.minute) }
        @MainActor var text: String { "\(day % 100).\(day / 100 % 100).\(minute == 0 ? "" : " \(Stage.minutes(minute))")" }
    }
    private struct Truth {
        var taken: Set<Label> = [], stock = 0, start: Label, end: Label?, date: Label
        /// What you paid, as it was shown then.
        var paid: Label?
        /// Doses marked since the update: these are known by day and time wherever you are.
        var fresh: Set<Label> = []
        /// Every time marked since. Until home is known, an old dose is shown at another time on a trip, and when that
        /// happens to be one of these it is taken for the same dose: see README.
        var marked: Set<Label> = [], mixed = false
    }
    private var truth: Truth!
    private var home = 0
    private var last: Device?
    private var stage: Stage!
    var memory: Any {
        get { truth as Any }
        set { if let t = newValue as? Truth { truth = t } }
    }

    private func med(_ d: Device) -> Medication { d.context.rows(Medication.self)[0] }
    private func bill(_ d: Device) -> DueItem { d.context.rows(DueItem.self)[0] }
    private func taken(_ d: Device) -> [Date] {
        Dictionary(grouping: DoseLog.standing(context: d.context), by: \.slot).filter { DoseLog.counting($0.value)?.takenAt != nil }.map(\.key).sorted()
    }
    private var atHome: Bool { World.calendar.timeZone == Stage.zones[home] }
    private func knows(_ d: Device) -> Bool { atHome || d.defaults.string(forKey: DayZone.zoneKey) != nil }

    func play(_ s: Situation, on stage: Stage) async {
        self.stage = stage
        let v = s.setup
        home = v[0]
        stage.begin(zone: home, day: Self.startDays[v[2]], minute: 600, skew: 0, seed: 13)
        start(v)
        for d in stage.devices {
            d.enter()
            d.mirror.send(d.context, stage.cloud)
            d.mirror.receive(d.context, stage.cloud)
        }
        stage.phone.enter()
        stage.step = -1
        if v[1] != home { stage.travel(to: v[1]) }
        stage.say(nil, "Ironloop is updated\(v[1] == home ? "" : ", on this trip")")
        await stage.open(stage.phone)
        await stage.meet()
        check(stage.phone)
        check(stage.pad)
        last = stage.pad
        for (i, step) in s.steps.enumerated() {
            stage.step = i
            stage.pass(30)
            let d = stage.devices[step.dev]
            if d !== last { await stage.meet() }
            last = d
            await stage.open(d)
            await perform(step, d)
            await PendingReminders.settle()
            check(d)
        }
        stage.step = s.steps.count
    }

    /// As the version before wrote them: minutes counted from midnight, and no zone.
    private func start(_ v: [Int]) {
        let c = stage.phone.context, cal = World.calendar, today = cal.startOfDay(for: .now), times = Self.times[v[3]]
        func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today)! }
        let m = Medication(name: "Aspirin", times: v[4] == 0 ? times : times.map { $0 + 60 })
        (m.zone, m.createdAt, m.startDate, m.endDate) = (nil, day(-60), day(-60), day(200))
        c.insert(m)
        truth = Truth(start: Label(m.startDate, time: false), end: Label(m.endDate!, time: false), date: Label(today))
        var notes: [String] = []
        for n in -4 ... -1 {
            for minute in times {
                let at = day(n).addingTimeInterval(TimeInterval(minute * 60))
                let log = DoseLog(medicationID: m.id, scheduledFor: at, takenAt: at, loggedAt: at)
                log.zone = nil
                c.insert(log)
                notes.append("\(DoseStock.slot(at)):1")
                truth.taken.insert(Label(cal.clock(minute, on: day(n))!))
            }
        }
        (m.stock, m.stockDoses) = (60, notes.joined(separator: ","))
        truth.stock = 60
        for n in 0..<[0, 6, 40][v[5]] { c.insert(HabitCheck(habitID: m.id, day: day(-n - 1))) }
        let b = DueItem(kind: v[6] == 1 ? .bill : .renewal, name: "Domain")
        b.repeatRule = [.yearly, .monthly, .none, .quarterly][v[6]]
        b.dueDay = 5
        (b.zone, b.createdAt, b.date) = (nil, day(-100), day([2, 0, 12, -3][v[7]]))
        let first = b.current().due
        if v[8] == 1 { (b.paidCycle, b.paidAt) = (first, day(-1)) }
        c.insert(b)
        truth.date = Label(b.date, time: false)
        if v[8] == 1 { truth.paid = Label(first, time: false) }
        stage.say(nil, "From the version before: Aspirin at \(times.map(Stage.minutes).joined(separator: ", ")), all taken for four days\(v[4] == 1 ? ", an hour later from now on" : ""), 60 left; "
                  + "\([0, 6, 40][v[5]]) days of a habit; Domain, \(b.repeatRule.title.lowercased()), due \(Stage.day(first))\(v[8] == 1 ? ", paid" : "")")
    }

    private func perform(_ s: Step, _ d: Device) async {
        let c = d.context, m = med(d), b = bill(d)
        switch Do(rawValue: s.op)! {
        case .take:
            let open = MedLogic.listed(m.schedule, addedAt: m.createdAt, now: .now).filter { !truth.taken.contains(Label($0)) }
            guard !open.isEmpty, m.isActive else { return }
            let time = open[s.a % open.count]
            // On a trip before home is known, a dose from there can show at this time.
            guard !taken(d).contains(time) else { return }
            stage.say(d, "take Aspirin \(Stage.time(time)) (\(Stage.day(time)))")
            _ = MedActions.apply(.take, med: m, scheduled: time, when: .now, context: c)
            truth.marked.insert(Label(time))
            truth.taken.insert(Label(time))
            truth.fresh.insert(Label(time))
            truth.stock -= 1
        case .undo:
            let old = taken(d).filter { knows(d) || truth.fresh.contains(Label($0)) }.filter { Date.now.timeIntervalSince($0) < 3 * 86_400 }
            guard !old.isEmpty else { return }
            let time = old[old.count - 1 - s.a % old.count]
            guard truth.taken.contains(Label(time)) else { return }
            stage.say(d, "undo Aspirin \(Stage.time(time)) (\(Stage.day(time)))")
            _ = MedActions.apply(.undo, med: m, scheduled: time, when: .now, context: c)
            truth.marked.insert(Label(time))
            truth.taken.remove(Label(time))
            truth.fresh.remove(Label(time))
            truth.stock += 1
        case .refill:
            stage.say(d, "refill Aspirin by 10")
            MedActions.refill(m, by: 10, context: c)
            truth.stock += 10
        case .end:
            let new = World.calendar.date(byAdding: .day, value: [100, 150][s.a], to: World.calendar.startOfDay(for: .now))!
            stage.say(d, "Aspirin ends on \(Stage.day(new))")
            m.lastDay = new
            truth.end = Label(new, time: false)
        case .pay:
            let row = b.current()
            guard row.status != .paid else { return }
            stage.say(d, "mark Domain paid for \(Stage.day(row.due))")
            DueActions.markPaid(b, due: row.due, context: c)
            truth.paid = Label(row.due, time: false)
        case .unpay:
            let row = b.current()
            guard row.status == .paid else { return }
            stage.say(d, "Domain is not paid after all")
            DueActions.markUnpaid(b, due: row.due, context: c)
            truth.paid = nil
        case .date:
            guard b.kind != .bill else { return }
            let new = World.calendar.date(byAdding: .day, value: [5, 25][s.a], to: World.calendar.startOfDay(for: .now))!
            stage.say(d, "Domain is due on \(Stage.day(new))")
            let before = b.rule
            b.dueDate = new
            b.paidFor = before.carried(b.paidFor, to: b.rule, on: b.paidAt)
            truth.date = Label(new, time: false)
            truth.paid = nil
        case .travel:
            guard World.calendar.timeZone != Stage.zones[s.a] else { return }
            stage.travel(to: s.a)
            // Each reads the old records by what it knows itself.
            for d in stage.devices where !knows(d) {
                d.enter()
                if d.context.rows(DoseLog.self).contains(where: { $0.zone == nil && truth.marked.contains(Label($0.slot)) }) { truth.mixed = true }
            }
            await stage.open(d)
        case .wait:
            let w = [(7200.0, "2 hours pass"), (36_000, "10 hours pass"), (86_400, "A day passes"), (259_200, "3 days pass")][s.a]
            stage.say(nil, w.1)
            stage.pass(w.0)
            await stage.open(d)
        case .open:
            stage.say(d, "Ironloop stays open for two minutes")
            stage.pass(120)
            if CloudSync.caughtUp { SyncTidy.sameRecords(context: c) }
            Reminders.refreshAll(context: c)
        case .meet:
            stage.say(nil, "both devices sync with iCloud, twice")
            await stage.meet()
            await stage.meet()
            await stage.open(d)
        }
    }

    private func check(_ d: Device) {
        let m = med(d), b = bill(d), learnt = d.defaults.string(forKey: DayZone.zoneKey)
        stage.check("update.home", learnt == nil || learnt == Stage.zones[home].identifier, "Home is where the old records were made, never where you travel", expected: Stage.zones[home].identifier, got: learnt ?? "")
        if !truth.mixed { stage.check("update.stock", m.stock == truth.stock, "The stock changes only by the doses you mark, also after an update and a clock change", expected: "\(truth.stock) left", got: "\(m.stock ?? -1) left") }
        guard knows(d) else { return }
        let now = Set(taken(d).map { Label($0) }), wrong = now.symmetricDifference(truth.taken).sorted()
        if !truth.mixed { stage.check("update.doses", wrong.isEmpty, "Every dose stays on its day and time", expected: wrong.map { "\($0.text) \(truth.taken.contains($0) ? "taken" : "open")" }.joined(separator: ", "), got: "the opposite") }
        let start = Label(m.schedule.start, time: false), end = m.lastDay.map { Label($0, time: false) }
        stage.check("update.course", start == truth.start && end == truth.end, "A course keeps its first and last day", expected: "\(truth.start.text) to \(truth.end?.text ?? "")", got: "\(start.text) to \(end?.text ?? "")")
        let date = Label(b.dueDate, time: false)
        stage.check("update.bill", date == truth.date, "A bill's date doesn't move by a trip", expected: truth.date.text, got: date.text)
        if let paid = truth.paid {
            let row = b.current()
            stage.check("update.paid", row.status == .paid || Label(row.due, time: false).day > paid.day + 1, "What is paid stays paid", expected: "paid for \(paid.text)", got: "due \(Stage.day(row.due))")
        }
    }

    func checkEnd() -> [String: String] {
        for d in stage.devices {
            d.enter()
            check(d)
        }
        return ["Aspirin": "\(med(stage.phone).stock ?? -1) left, \(taken(stage.phone).count) taken", "Domain": "\(Stage.day(bill(stage.phone).current().due))"]
    }
}
