import Foundation

/// Bills, renewals and warranties on two devices: paid, undone, taken back, moved to another date, over
/// month ends and years.
@MainActor
final class BillsArea: Area {
    static let title = "Bills"

    static let startDays: [(Int, Int, Int)] = [(2027, 1, 11), (2027, 1, 30), (2027, 2, 27), (2027, 2, 28), (2028, 2, 29), (2027, 12, 31), (2027, 4, 30), (2027, 3, 27), (2027, 10, 30)]
    static let dueDays = [5, 1, 11, 15, 28, 29, 30, 31]
    /// Days from the start to the first date.
    static let dates = [0, -40, 3, 20, -1, -400, 90, -31]
    static let ages = [100, 0, 20, 45, 800]

    // the zone, the day, then for each of two: kind, repeat, day of the month, date, added how long ago, amount
    static let setup = [4, startDays.count, 2] + (0..<2).flatMap { _ in [4, 5, dueDays.count, dates.count, ages.count, 2] }

    enum Do: Int, CaseIterable { case pay, undo, amount, unpay, takeBack, day, date, rule, wait, sync, open, zone, delete, meet }

    static let ops: [Op] = Do.allCases.map { d in
        switch d {
        case .pay: Op(name: "pay", weight: 24, a: 2, kind: "pay")
        case .undo: Op(name: "undo", weight: 12, kind: "undo")
        case .amount: Op(name: "amount", weight: 5, kind: "amount")
        case .unpay: Op(name: "unpay", weight: 7, a: 2, kind: "unpay")
        case .takeBack: Op(name: "takeBack", weight: 6, a: 2, kind: "unpay")
        case .day: Op(name: "day", weight: 3, a: 2, b: dueDays.count, kind: "date")
        case .date: Op(name: "date", weight: 4, a: 2, b: 6, kind: "date")
        case .rule: Op(name: "rule", weight: 2, a: 2, b: 5, kind: "repeat")
        case .wait: Op(name: "wait", weight: 26, a: waits.count)
        case .sync: Op(name: "sync", weight: 14, a: 6, kind: "sync")
        case .open: Op(name: "open", weight: 2)
        case .zone: Op(name: "zone", weight: 4, a: 4, kind: "zone")
        case .meet: Op(name: "meet", weight: 7, kind: "sync")
        case .delete: Op(name: "delete", weight: 1, a: 2, kind: "delete")
        }
    }

    static let waits: [(Int, String)] = [(0, "An hour passes"), (1, "A day passes"), (2, "2 days pass"), (5, "5 days pass"), (12, "12 days pass"), (27, "27 days pass"), (31, "31 days pass"),
                                         (95, "95 days pass"), (370, "370 days pass")]

    init() {}

    struct Facts: Equatable {
        var kind: DueKind, day: Int, date: Date, rule: Repeat, amount: Double?, paid: Date?, at: Date?
        init(_ i: DueItem) { (kind, day, date, rule, amount, paid, at) = (i.kind, i.dueDay, i.dueDate, i.repeatRule, i.amount, i.paidFor, i.paidAt) }
    }

    struct Truth {
        let name: String
        /// Paid up to and including this date, by what you did since.
        var paid: [Bool: Date] = [:]
        /// As your last change left it, while only one device has changed it since both agreed.
        var facts: Facts?
        var touched: Set<Bool> = []
        var deleted = false
    }

    private struct Memory { var truth: [UUID: Truth], bar: [Bool: (payment: DuePayment, was: Facts, shown: Date, clean: Bool)] }
    private var mind = Memory(truth: [:], bar: [:])
    var memory: Any {
        get { mind }
        set { if let m = newValue as? Memory { mind = m } }
    }
    private var order: [UUID] = []
    private var stage: Stage!

    private func item(_ n: Int, _ d: Device) -> DueItem? {
        let id = order[n % order.count]
        return d.context.rows(DueItem.self).first { $0.id == id }
    }
    private func items(_ d: Device) -> [DueItem] { d.context.rows(DueItem.self) }
    private func today() -> Date { World.calendar.startOfDay(for: .now) }
    private func says(_ s: (due: Date, status: DueStatus)) -> String {
        switch s.status {
        case .paid: "paid, \(Stage.day(s.due))"
        case .expired: "ended \(Stage.day(s.due))"
        case .overdue: "overdue since \(Stage.day(s.due))"
        default: "due \(Stage.day(s.due))"
        }
    }

    func play(_ s: Situation, on stage: Stage) async {
        self.stage = stage
        let v = s.setup
        stage.begin(zone: v[0], day: Self.startDays[v[1]], minute: 600, skew: 0, seed: 11)
        let c = stage.phone.context
        for i in 0...v[2] {
            let p = Array(v[(3 + i * 6)..<(9 + i * 6)]), name = ["Card", "Domain"][i]
            let kind: DueKind = [.bill, .renewal, .warranty, .bill][p[0]]
            let item = DueItem(kind: kind, name: name)
            item.repeatRule = kind == .warranty ? .none : [.monthly, .yearly, .none, .bimonthly, .quarterly][p[1]]
            item.dueDay = Self.dueDays[p[2]]
            item.date = World.calendar.date(byAdding: .day, value: Self.dates[p[3]], to: today())!
            item.createdAt = World.calendar.date(byAdding: .day, value: -Self.ages[p[4]], to: .now)!
            item.amount = p[5] == 0 ? nil : 1200
            item.autoPays = p[0] == 3 && p[1] == 1
            c.insert(item)
            order.append(item.id)
            mind.truth[item.id] = Truth(name: name, facts: Facts(item))
            stage.say(nil, "\(name): \(kind.title.lowercased()), \(item.repeatRule.title.lowercased())\(isMonthly(item) ? " on the \(item.dueDay)." : ", from \(Stage.day(item.dueDate))")\(item.autoPays ? ", pays itself" : ""), added \(Stage.day(item.createdAt))")
        }
        for d in stage.devices {
            d.enter()
            d.mirror.send(d.context, stage.cloud)
            d.mirror.receive(d.context, stage.cloud)
        }
        stage.phone.enter()
        stage.step = -1
        checkDates(stage.phone)
        for (i, step) in s.steps.enumerated() {
            stage.step = i
            stage.pass(4)
            await perform(step)
            await PendingReminders.settle()
        }
        stage.step = s.steps.count
    }

    private func isMonthly(_ i: DueItem) -> Bool { i.kind == .bill && i.repeatRule == .monthly }

    private func perform(_ s: Step) async {
        let d = stage.devices[s.dev], c = d.context, me = d.isPad
        await stage.use(d)
        if stage.inStep {
            for id in order {
                mind.truth[id]!.touched = []
                if mind.truth[id]!.facts == nil { mind.truth[id]!.facts = items(d).first { $0.id == id }.map(Facts.init) }
            }
        }
        switch Do(rawValue: s.op)! {
        case .pay:
            guard let i = item(s.a, d), i.kind != .warranty, !i.autoPays else { return }
            await stage.open(d)
            let row = i.current()
            guard row.status != .paid else { return }
            stage.say(d, "mark \(i.name) paid (\(says(row)))")
            let was = Facts(i), payment = DueActions.markPaid(i, due: row.due, context: c)
            mind.bar[me] = (payment, was, .now, true)
            changed(i, me)
            mind.truth[i.id]!.paid[me] = row.due
            let now = i.current()
            stage.check("bill.paid", now.status == .paid || now.due > row.due, "A bill you mark paid is paid", expected: "\(i.name) paid for \(Stage.day(row.due))", got: says(now))
            // Paying early isn't paying twice: the row is about the one you paid until its day has passed.
            if row.due >= today() { stage.check("bill.paidEarly", now.due == row.due && now.status == .paid, "Paid before its day, it reads paid until then", expected: "paid, \(Stage.day(row.due))", got: says(now)) }
        case .undo:
            // The bar goes after 10 seconds.
            guard let b = mind.bar[me], Date.now.timeIntervalSince(b.shown) <= 10 else { return }
            stage.say(d, "Undo")
            mind.bar[me] = nil
            let before = items(d).first { $0.id == b.payment.id }.map(Facts.init)
            let done = DueActions.undo(b.payment, context: c), i = items(d).first { $0.id == b.payment.id }
            guard let i else { return stage.check("bill.undoGone", !done, "Undo says so when there is nothing left to undo", expected: "it no longer applies", got: "done") }
            if done { changed(i, me) }
            if b.clean {
                stage.check("bill.undo", done && Facts(i) == b.was, "Undo puts a bill back exactly as it was before it was marked paid", expected: text(b.was), got: done ? text(Facts(i)) : "it says it no longer applies")
                mind.truth[i.id]!.paid[me] = nil
            } else if !done {
                stage.check("bill.undoLate", Facts(i) == before, "An Undo that no longer applies changes nothing", expected: before.map(text) ?? "", got: text(Facts(i)))
            } else { mind.truth[i.id]!.paid[me] = nil }
        case .amount:
            guard let b = mind.bar[me], b.payment.varies, Date.now.timeIntervalSince(b.shown) <= 10 else { return }
            stage.say(d, "it was 1530 this time")
            if let p = DueActions.note(1530, for: b.payment, context: c), let i = items(d).first(where: { $0.id == p.id }) {
                mind.bar[me] = (p, b.was, .now, b.clean)
                changed(i, me)
                stage.check("bill.amount", i.amount == 1530, "The amount you type is the bill's amount", expected: "1530", got: "\(i.amount ?? 0)")
            }
        case .unpay:
            guard let i = item(s.a, d), i.kind != .warranty, !i.autoPays else { return }
            await stage.open(d)
            let row = i.current()
            guard row.status == .paid else { return }
            stage.say(d, "\(i.name) is not paid after all")
            takeBack(i, row.due, me, c)
            let now = i.current()
            stage.check("bill.unpaid", now.due == row.due && now.status != .paid, "A bill you mark as not paid is open again for the same date", expected: "\(Stage.day(row.due)), not paid", got: says(now))
        case .takeBack:
            guard let i = item(s.a, d), i.lastPaid != nil, let last = i.paidFor else { return }
            await stage.open(d)
            let row = i.current()
            // Offered on the row of the next one.
            guard DueRule.canTakeBack(status: row.status, lastPaid: i.lastPaid, paidCycle: i.paidFor) else { return }
            stage.say(d, "take back the last payment of \(i.name) (\(Stage.day(last)))")
            takeBack(i, last, me, c)
            let now = i.current(), next = i.rule.repeatRule.months.flatMap { World.calendar.date(byAdding: .month, value: $0, to: last) }
            // Until the one after it comes round, that is the one that matters.
            if let next, counts(i, last), i.rule.occurrence(before: last) < today(), World.calendar.isDate(last, inSameDayAs: due(i, near: last)), today() < World.calendar.date(byAdding: .day, value: -3, to: next)! {
                stage.check("bill.tookBack", World.calendar.isDate(now.due, inSameDayAs: last) && now.status != .paid, "A payment you take back is open again", expected: "\(Stage.day(last)), not paid", got: says(now))
            }
        case .day, .date, .rule:
            await edit(s, d)
        case .wait:
            let w = Self.waits[s.a]
            stage.say(nil, w.1)
            let was = items(d).map { ($0.id, $0.current(), Facts($0)) }
            stage.pass(3600)
            if w.0 > 0 { World.seconds = World.calendar.date(byAdding: .day, value: w.0, to: stage.now)!.timeIntervalSince1970; stage.pass(1) }
            for (id, before, facts) in was {
                guard let i = items(d).first(where: { $0.id == id }), Facts(i) == facts else { continue }
                later(i, before)
            }
        case .sync:
            let way = Stage.Way(rawValue: [0, 0, 0, 1, 2, 3][s.a])!
            stage.say(d, Stage.ways[way.rawValue])
            await stage.sync(d, way)
            mind.bar[me]?.clean = false
            for i in items(d) { mind.truth[i.id]?.paid[me] = nil }
        case .meet:
            stage.say(nil, "both devices sync with iCloud until they agree")
            await stage.meet()
            await stage.use(d)
            for side in [false, true] { mind.bar[side]?.clean = false }
            for id in order { mind.truth[id]!.paid = [:] }
        case .open:
            await stage.open(d)
        case .zone:
            guard World.calendar.timeZone != Stage.zones[s.a] else { return }
            let was = items(stage.phone).map { ($0.id, $0.current(), World.calendar.dateComponents([.year, .month, .day], from: $0.current().due)) }, day = World.calendar.dateComponents([.year, .month, .day], from: .now)
            let from = World.calendar.timeZone
            stage.travel(to: s.a)
            move(from)
            guard World.calendar.dateComponents([.year, .month, .day], from: .now) == day else { return }
            for (id, before, label) in was {
                guard let i = items(stage.phone).first(where: { $0.id == id }) else { continue }
                let now = i.current(), new = World.calendar.dateComponents([.year, .month, .day], from: now.due)
                stage.check("bill.zone", new == label && (now.status == .paid) == (before.status == .paid), "In another time zone a bill keeps its date and stays paid",
                            expected: "\(i.name) \(label.year!)-\(label.month!)-\(label.day!), \(before.status == .paid ? "paid" : "not paid")", got: says(now))
            }
        case .delete:
            guard let i = item(s.a, d) else { return }
            stage.say(d, "delete \(i.name)")
            mind.truth[i.id]!.deleted = true
            c.delete(i)
        }
        checkDates(d)
    }

    /// What is known here about bills is by the day, and stays that.
    private func move(_ from: TimeZone) {
        func here(_ t: Date) -> Date { DayZone.moved(t, from: from, to: World.calendar.timeZone) }
        func here(_ f: Facts) -> Facts {
            var f = f
            (f.date, f.paid) = (here(f.date), f.paid.map(here))
            return f
        }
        for id in order {
            let t = mind.truth[id]!
            mind.truth[id]!.paid = t.paid.mapValues(here)
            mind.truth[id]!.facts = t.facts.map(here)
        }
        for (d, b) in mind.bar { mind.bar[d]!.was = here(b.was) }
    }

    private func text(_ f: Facts) -> String {
        "last paid \(f.paid.map(Stage.day) ?? "never")\(f.at.map { " on " + Stage.day($0) } ?? ""), amount \(f.amount.map { String(Int($0)) } ?? "none")"
    }

    private func changed(_ i: DueItem, _ me: Bool) {
        mind.truth[i.id]!.touched.insert(me)
        mind.truth[i.id]!.facts = mind.truth[i.id]!.touched.count == 1 ? Facts(i) : nil
        mind.truth[i.id]!.paid[me] = nil
        // The other device's bar is about something that no longer stands, once this gets there.
        mind.bar[!me]?.clean = false
    }

    private func takeBack(_ i: DueItem, _ due: Date, _ me: Bool, _ c: ModelContext) {
        DueActions.markUnpaid(i, due: due, context: c)
        mind.bar[me] = nil
        changed(i, me)
    }

    /// A monthly bill's day from before you added it was never yours to pay here, see `DueRule.since`.
    private func counts(_ i: DueItem, _ due: Date) -> Bool { !isMonthly(i) || due >= World.calendar.startOfDay(for: i.rule.since!) }

    /// The date of this bill in the same month as `d`, or the nearest.
    private func due(_ i: DueItem, near d: Date) -> Date {
        if isMonthly(i) { return DueRule.day(i.dueDay, inMonthOf: d, calendar: World.calendar) }
        guard let step = i.repeatRule.months else { return i.dueDate }
        let first = World.calendar.startOfDay(for: i.dueDate)
        return (0..<200).compactMap { World.calendar.date(byAdding: .month, value: step * $0, to: first) }.min { abs($0.timeIntervalSince(d)) < abs($1.timeIntervalSince(d)) } ?? d
    }

    /// As `DueEditView.save`.
    private func edit(_ s: Step, _ d: Device) async {
        guard let i = item(s.a, d) else { return }
        await stage.open(d)
        let before = i.rule, row = i.current(), was = Facts(i)
        var moved = 0
        switch Do(rawValue: s.op)! {
        case .day:
            guard isMonthly(i), i.dueDay != Self.dueDays[s.b] else { return }
            i.dueDay = Self.dueDays[s.b]
            stage.say(d, "\(i.name) is due on the \(i.dueDay). from now on")
        case .date:
            guard !isMonthly(i) else { return }
            moved = [2, -2, 20, -20, 200, 365][s.b]
            i.dueDate = World.calendar.date(byAdding: .day, value: moved, to: i.dueDate)!
            stage.say(d, "move \(i.name) to \(Stage.day(i.dueDate))")
        default:
            guard i.kind != .warranty else { return }
            let new: Repeat = [.monthly, .yearly, .none, .bimonthly, .quarterly][s.b]
            guard i.repeatRule != new else { return }
            // As the form's `carryDate`: the next due date stays.
            if isMonthly(i) {
                i.dueDate = DueRule(kind: .bill, dueDay: i.dueDay, date: i.dueDate, repeatRule: .monthly, autoPays: i.autoPays, since: i.rule.since).currentDue(now: .now, paidFor: i.paidFor)
            } else if i.kind == .bill, new == .monthly {
                i.dueDay = World.calendar.component(.day, from: i.dueDate)
            }
            i.repeatRule = new
            stage.say(d, "\(i.name): \(new.title.lowercased()) from now on")
        }
        i.paidFor = before.carried(i.paidFor, to: i.rule, on: i.paidAt)
        mind.bar[d.isPad]?.clean = false
        changed(i, d.isPad)
        guard Facts(i) != was, i.kind != .warranty, !i.autoPays else { return }
        // Corrected by a day or two after paying: that payment was for this one.
        if row.status == .paid, abs(moved) == 2 || Do(rawValue: s.op) == .day {
            let now = i.current()
            let same = isMonthly(i) ? World.calendar.isDate(now.due, equalTo: row.due, toGranularity: .month) : abs(now.due.timeIntervalSince(row.due)) < 4 * 86_400
            stage.check("bill.moved", !same || now.status == .paid, "Moving a bill's date by a little doesn't undo its payment", expected: "\(i.name) still paid", got: says(now))
        }
    }

    /// Only time has passed.
    private func later(_ i: DueItem, _ before: (due: Date, status: DueStatus)) {
        let now = i.current(), cal = World.calendar, today = today()
        stage.check("bill.back", now.due >= before.due, "As time passes a bill never goes back to an earlier date", expected: "\(Stage.day(before.due)) or later", got: says(now))
        if before.status == .paid || i.autoPays {
            stage.check("bill.staysPaid", now.status == .paid || now.due > before.due || (i.autoPays && before.status != .paid && now.due == before.due), "What is paid stays paid", expected: "\(i.name) paid for \(Stage.day(before.due))", got: says(now))
        } else if i.kind != .warranty, today > before.due {
            // Unpaid until the next one comes round. A monthly bill never ticked here isn't carried over the month (`DueRule.currentDue`).
            let next = i.repeatRule.months.flatMap { cal.date(byAdding: .month, value: $0, to: before.due) } ?? .distantFuture
            let carried = !(isMonthly(i) && i.paidFor == nil) || cal.isDate(today, equalTo: before.due, toGranularity: .month)
            if today < cal.date(byAdding: .day, value: -3, to: next) ?? next, carried, counts(i, before.due) || cal.isDate(today, equalTo: before.due, toGranularity: .month) {
                stage.check("bill.overdue", now.due == before.due && now.status != .paid, "A bill you haven't paid is overdue until the next one comes round", expected: "\(i.name) overdue since \(Stage.day(before.due))", got: says(now))
            }
            stage.check("bill.forgotten", now.status != .paid, "No bill gets paid by itself", expected: "\(i.name) not paid", got: says(now))
        }
    }

    private func checkDates(_ d: Device) {
        let cal = World.calendar, today = today()
        for i in items(d) {
            let now = i.current(), day = cal.component(.day, from: now.due), month = cal.range(of: .day, in: .month, for: now.due)!.count
            let wanted = i.kind == .warranty || i.repeatRule == .none ? cal.component(.day, from: i.dueDate) : min(isMonthly(i) ? i.dueDay : cal.component(.day, from: i.dueDate), month)
            stage.check("bill.day", day == wanted, "A bill keeps its day of the month, or the last day of a shorter month", expected: "\(i.name) on the \(wanted).", got: says(now))
            let remind = i.rule.reminderDate(paidFor: i.paidFor)
            if i.repeatRule != .none, i.kind != .warranty {
                stage.check("bill.reminder", remind >= today, "The calendar reminds of a date still to come", expected: "\(Stage.day(today)) or later", got: Stage.day(remind))
                if now.status != .paid, now.due >= today { stage.check("bill.reminderDate", remind == now.due, "The calendar reminds of the date the bill shows", expected: Stage.day(now.due), got: Stage.day(remind)) }
                if i.autoPays { stage.check("bill.auto", now.due >= today, "One that pays itself is never overdue", expected: "\(Stage.day(today)) or later", got: says(now)) }
            }
            if let paid = mind.truth[i.id]?.paid[d.isPad] {
                stage.check("bill.staysPaid", now.status == .paid || now.due > paid, "What is paid stays paid", expected: "\(i.name) paid for \(Stage.day(paid))", got: says(now))
            }
        }
    }

    func checkEnd() -> [String: String] {
        var out: [String: String] = [:]
        for id in order {
            let t = mind.truth[id]!, here = items(stage.phone).filter { $0.id == id }, there = items(stage.pad).filter { $0.id == id }
            if t.deleted {
                stage.check("sync.deleted", here.isEmpty && there.isEmpty, "What you deleted stays deleted on both devices", expected: "no \(t.name)", got: "it is back")
                continue
            }
            stage.check("sync.lost", here.count == 1 && there.count == 1, "No bill disappears or doubles by itself", expected: "one \(t.name) on both devices", got: "\(here.count) and \(there.count)")
            guard let a = here.first, let b = there.first else { continue }
            stage.check("sync.sameBill", Facts(a) == Facts(b), "Once both devices have synced they say the same about a bill", expected: "the same on both", got: "\(text(Facts(a))); \(text(Facts(b)))")
            if let f = t.facts {
                stage.check("sync.billKept", Facts(a) == f, "What you did with a bill stays when the other device did nothing with it", expected: "\(t.name): \(text(f))", got: text(Facts(a)))
                out[t.name] = text(Facts(a))
            }
        }
        return out
    }
}
