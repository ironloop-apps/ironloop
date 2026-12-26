import Foundation

/// Medicines on two devices: taking, skipping and undoing from every place that can, stock, changed
/// plans, midnight, other time zones, and iCloud getting through now and then.
@MainActor
class MedsArea: Area {
    class var title: String { "Medicines" }

    static let startDays: [(Int, Int, Int)] = [
        (2027, 1, 11), (2027, 3, 26), (2027, 10, 29), (2027, 3, 12), (2027, 11, 5), (2027, 2, 27), (2026, 12, 30), (2027, 4, 2), (2027, 10, 1),
    ]
    static let startMinutes = [600, 420, 1420, 10, 780, 1245]
    static let times: [[Int]] = [[540], [480, 1200], [480, 840, 1320], [1430], [5], [90], [540, 570], [150]]
    static let stocks: [Int?] = [nil, 40, 12, 3, 1, 0]

    // medicines, zone, day, hour, the iPad's clock, then for each of three: times, stock, a dose, weekdays, end, age
    class var setup: [Int] { [3, 4, startDays.count, startMinutes.count, 3] + (0..<3).flatMap { _ in [times.count, stocks.count, 2, 2, 3, 2] } }

    enum Do: Int, CaseIterable {
        case take, skip, undo, wait, sync, open, widget, lockScreen, siri, refill, count, retime, units, pause, weekdays, end, delete, zone, stay, backup, restore, again, meet
    }

    class func weight(_ d: Do) -> Int {
        switch d {
        case .take: 20
        case .skip: 6
        case .undo: 13
        case .wait: 16
        case .sync: 16
        case .open: 4
        case .widget: 4
        case .lockScreen: 8
        case .siri: 4
        case .refill: 4
        case .count: 3
        case .retime: 3
        case .units, .weekdays, .end, .delete: 1
        case .pause: 2
        case .zone: 4
        case .stay: 3
        case .again: 5
        case .meet: 9
        case .backup, .restore: 0
        }
    }

    /// What an event comes down to: a dose is taken, wherever you tap it.
    private static func kind(_ d: Do) -> String {
        switch d {
        case .take, .widget, .lockScreen, .siri, .again: "take"
        case .skip, .undo: "untake"
        case .refill, .count: "number"
        case .retime, .units, .pause, .weekdays, .end: "plan"
        case .wait, .open, .stay: ""
        case .meet: "sync"
        default: "\(d)"
        }
    }

    class var ops: [Op] {
        Do.allCases.map { d in
            var op = op(d)
            op.kind = kind(d)
            op.choosesFirst = [.take, .skip, .undo, .widget].contains(d)
            return op
        }
    }

    private static func op(_ d: Do) -> Op {
            switch d {
            case .take, .skip, .undo, .widget: Op(name: "\(d)", weight: weight(d), a: 3, b: 4)
            case .wait: Op(name: "\(d)", weight: weight(d), a: 9)
            case .sync: Op(name: "\(d)", weight: weight(d), a: 6)
            case .lockScreen: Op(name: "\(d)", weight: weight(d), a: 4, b: 3)
            case .refill, .count: Op(name: "\(d)", weight: weight(d), a: 3, b: 4)
            case .retime: Op(name: "\(d)", weight: weight(d), a: 3, b: 5)
            case .units, .end, .pause, .weekdays, .delete: Op(name: "\(d)", weight: weight(d), a: 3, b: 3)
            case .zone: Op(name: "\(d)", weight: weight(d), a: 4)
            case .restore, .backup: Op(name: "\(d)", weight: weight(d), a: 2)
            case .open, .siri, .stay, .again, .meet: Op(name: "\(d)", weight: weight(d))
            }
    }

    required init() {}

    // MARK: What should be so

    enum State: String { case taken, skipped }
    struct Tap: Equatable { let said: Date; let state: State?; let device: Bool }
    struct Plan: Equatable { var times: [Int], weekdays: [Int], active: Bool, end: Date?, units: Int }

    /// What is known about a medicine from what was done to it, apart from what the app says.
    struct Truth {
        let name: String
        var taps: [Date: [Tap]] = [:]
        /// The number you last counted or started with, and the doses taken by then.
        var counted: Int?
        var before: Set<Date> = []
        var refills = 0
        /// Why the number can't be worked out from here on: what the app promises has a limit there.
        var stockUnsure = false
        var dosesUnsure = false
        /// Your last change to the plan, and which devices changed the record since both agreed on it.
        var plan: Plan?
        var touched: Set<Bool> = []
        var numberTouched = false
        var deleted = false
        /// Moved to another time by one device while the other didn't know.
        var movedBy: Bool?
        /// And the other device changed the medicine too, or a backup was put back in between two halves of a sync:
        /// which times its doses and its stock are about isn't known.
        var crossed = false
        /// The devices that marked a dose of it since both agreed.
        var tapped: Set<Bool> = []
    }
    var truth: [UUID: Truth] = [:]
    /// In the order they were made; the numbers in a step mean these.
    var order: [UUID] = []
    var stage: Stage!
    /// What each dose took off when it was marked on this device, for giving back.
    var used: [Bool: [DoseSlot: Int]] = [false: [:], true: [:]]
    var saved: [Bool: Backup] = [:]
    struct Backup { let context: ModelContext; let mirror: Mirror; let order: Set<UUID>; let truth: [UUID: Truth]; let knowsCloud: Bool
        /// Both devices knew the same when it was made.
        let whole: Bool }

    // MARK: Reading the app

    func med(_ i: Int, on d: Device) -> Medication? {
        guard !order.isEmpty else { return nil }
        let id = order[i % order.count]
        return d.context.rows(Medication.self).first { $0.id == id }
    }

    func states(_ d: Device) -> [DoseSlot: State] {
        var out: [DoseSlot: State] = [:]
        for (slot, logs) in Dictionary(grouping: DoseLog.standing(context: d.context), by: { DoseSlot(med: $0.medicationID, time: $0.slot) }) {
            guard let l = DoseLog.counting(logs) else { continue }
            if l.takenAt != nil { out[slot] = .taken } else if l.skipped { out[slot] = .skipped }
        }
        return out
    }

    func listed(_ m: Medication) -> [Date] { MedLogic.listed(m.schedule, addedAt: m.createdAt, now: .now) }
    func name(_ id: UUID) -> String { truth[id]?.name ?? "a medicine" }
    func dose(_ s: DoseSlot) -> String { "\(name(s.med)) \(Stage.time(s.time)) (\(Stage.day(s.time)))" }
    func word(_ s: State?) -> String { s?.rawValue ?? "open" }
    func plan(_ m: Medication) -> Plan { Plan(times: m.times, weekdays: m.weekdays, active: m.isActive, end: m.lastDay, units: m.unitsPerDose) }

    // MARK: Playing

    func play(_ s: Situation, on stage: Stage) async {
        self.stage = stage
        let v = s.setup
        stage.begin(zone: v[1], day: Self.startDays[v[2]], minute: Self.startMinutes[v[3]], skew: [0, 3, -3][v[4]], seed: 7)
        start(v)
        // Also before anything happens.
        stage.step = -1
        await PendingReminders.settle()
        checkReminders(stage.phone)
        for (i, step) in s.steps.enumerated() {
            stage.step = i
            stage.pass(11)
            await perform(step)
            await PendingReminders.settle()
            checkReminders(stage.phone)
            // Doses take nothing off when there is nothing left: from there it can't be worked out.
            for d in stage.devices { for m in d.context.rows(Medication.self) where (m.stock ?? .max) < m.unitsPerDose { truth[m.id]?.stockUnsure = true } }
            stage.check("med.quietPad", stage.pad.center.pending.isEmpty, "The iPad stays quiet: reminders come from the iPhone",
                        expected: "no reminders planned on the iPad", got: "\(stage.pad.center.pending.count) planned")
        }
        stage.step = s.steps.count
    }

    var memory: Any {
        get { (truth, used) }
        set { if let (t, u) = newValue as? ([UUID: Truth], [Bool: [DoseSlot: Int]]) { (truth, used) = (t, u) } }
    }

    /// The doses of a day; asked for again and again.
    private struct Day: Hashable { let schedule: MedSchedule, at: Date, zone: TimeZone }
    private static var days: [Day: [Date]] = [:]
    private static func doses(_ s: MedSchedule, on day: Date) -> [Date] {
        let key = Day(schedule: s, at: day, zone: World.calendar.timeZone)
        if let d = days[key] { return d }
        if days.count > 3000 { days = [:] }
        let d = s.doses(on: day)
        days[key] = d
        return d
    }

    func start(_ v: [Int]) {
        let names = ["Aspirin", "Metformin", "Vitamin"]
        let created = Date.now
        for i in 0...v[0] {
            let p = Array(v[(5 + i * 6)..<(11 + i * 6)])
            let m = Medication(name: names[i], times: Self.times[p[0]])
            m.createdAt = p[5] == 0 ? created.addingTimeInterval(-60 * 86_400) : created
            m.startDate = m.createdAt
            m.unitsPerDose = p[2] + 1
            m.weekdays = p[3] == 0 ? [] : [2, 4, 6]
            if p[4] > 0 { m.endDate = World.calendar.date(byAdding: .day, value: p[4] == 1 ? 0 : 2, to: created) }
            stage.phone.context.insert(m)
            DoseSync.stockCounted(Self.stocks[p[1]], of: m, context: stage.phone.context)
            order.append(m.id)
            truth[m.id] = Truth(name: names[i], counted: m.stock, plan: plan(m))
            stage.say(nil, "\(names[i]): \(m.times.map(Stage.minutes).joined(separator: ", ")) \(m.weekdays.isEmpty ? "every day" : "on Mon, Wed and Fri")"
                      + (m.stock.map { ", \($0) left" } ?? ", stock not counted") + (m.unitsPerDose > 1 ? ", \(m.unitsPerDose) per dose" : "")
                      + (m.endDate.map { ", until \(Stage.day($0))" } ?? "") + (p[5] == 1 ? ", added just now" : ""))
        }
        CaptureLists.seedIfNeeded(stage.phone.context)
        for d in stage.devices {
            d.enter()
            d.mirror.send(d.context, stage.cloud)
            d.mirror.receive(d.context, stage.cloud)
            d.watch.network(up: true, .now)
            d.watch.importEnded(true, .now)
            Reminders.refreshAll(context: d.context)
            d.watch.network(up: false, .now)
            // A medicine that changed on both since they last agreed: the one sent last wins, numbers included.
            d.mirror.onConflict = { [weak self] r in
                guard let self, let m = r as? Medication, self.truth[m.id] != nil else { return }
                if self.truth[m.id]!.numberTouched { self.truth[m.id]!.stockUnsure = true }
            }
        }
        stage.phone.enter()
    }

    private func perform(_ s: Step) async {
        let d = stage.devices[s.dev], c = d.context
        await stage.use(d)
        if stage.inStep {
            for id in order {
                truth[id]!.touched = []
                truth[id]!.tapped = []
                truth[id]!.numberTouched = false
                truth[id]!.movedBy = nil
                if truth[id]!.plan == nil, let m = c.rows(Medication.self).first(where: { $0.id == id }) { truth[id]!.plan = plan(m) }
            }
        }
        switch Do(rawValue: s.op)! {
        case .take, .skip, .undo, .widget:
            let widget = Do(rawValue: s.op) == .widget
            if !widget { await stage.open(d) }
            guard let m = med(s.a, on: d), m.isActive else { return }
            let list = listed(m)
            guard !list.isEmpty else { return }
            let time = list[s.b % list.count], slot = DoseSlot(med: m.id, time: time), was = states(d)
            let action: MedActions.Action = Do(rawValue: s.op) == .skip ? .skip : Do(rawValue: s.op) == .undo ? .undo : .take
            if action == .undo ? was[slot] == nil : was[slot] == (action == .take ? .taken : .skipped) { return }
            let at = widget ? Date.now.addingTimeInterval(-20 * 60) : .now
            stage.say(d, widget ? "a tap 20 minutes ago on the widget, take \(dose(slot)), arrives now" : "\(action) \(dose(slot))")
            await tap(d, [slot], at: at, was: was) { MedActions.apply(action, med: m, scheduled: time, when: at, context: c) }
            if !widget {
                let wanted: State? = action == .take ? .taken : action == .skip ? .skipped : nil, got = states(d)[slot]
                stage.check("med.tap", got == wanted, "A dose reads as what you just marked it", expected: "\(dose(slot)) \(word(wanted))", got: word(got))
            }
        case .lockScreen:
            let asked = d.center.delivered.filter { $0.content.categoryIdentifier == Reminders.medCategory || $0.content.categoryIdentifier == Reminders.medLateCategory }
            guard !asked.isEmpty else { return }
            let r = asked[asked.count - 1 - s.b % asked.count]
            let action = r.content.categoryIdentifier == Reminders.medLateCategory ? "takenthen" : ["taken", "skip", "snooze", "taken"][s.a]
            let tapped = Reminders.Tap(action: action, content: r.content), was = states(d)
            guard let slot = tapped.slot else { return }
            stage.say(d, "\"\(action)\" on the reminder for \(tapped.meds.map { dose(DoseSlot(med: $0, time: slot)) }.joined(separator: " and "))")
            d.center.delivered.removeAll { $0 === r }
            await tap(d, Set(tapped.meds.map { DoseSlot(med: $0, time: slot) }), at: .now, was: was) {
                Reminders.handle(tapped)
                return true
            }
            await Task.yield()
        case .again:
            // Undo right after something said took a taken dose back, as in `SayDoer`: taken again, as of the first time.
            await stage.open(d)
            let was = states(d)
            var found: (slot: DoseSlot, at: Date)?
            for (id, t) in truth { for (time, taps) in t.taps {
                guard taps.count >= 2, let last = taps.last, last.state != .taken, last.device == d.isPad, taps[taps.count - 2].state == .taken,
                      stage.now.timeIntervalSince(last.said) < 600, was[DoseSlot(med: id, time: time)] == last.state else { continue }
                if found == nil || found!.at < taps[taps.count - 2].said { found = (DoseSlot(med: id, time: time), taps[taps.count - 2].said) }
            } }
            // Moved to another time on the other device only: the button isn't there for that one.
            guard let found, let m = c.rows(Medication.self).first(where: { $0.id == found.slot.med }), listed(m).contains(found.slot.time) else { return }
            stage.say(d, "\(dose(found.slot)) was taken after all, at \(Stage.time(found.at)) as before")
            await tap(d, [found.slot], at: .now, was: was) {
                MedActions.takenAgain(found.at, med: m, scheduled: found.slot.time, context: c)
                return true
            }
            stage.check("med.tap", states(d)[found.slot] == .taken, "A dose reads as what you just marked it", expected: "\(dose(found.slot)) taken", got: word(states(d)[found.slot]))
        case .siri:
            let was = states(d), now = Date.now
            var due: Set<DoseSlot> = []
            for m in c.rows(Medication.self) where m.isActive { for t in MedLogic.dueNow(m.schedule, addedAt: m.createdAt, now: now) { due.insert(DoseSlot(med: m.id, time: t)) } }
            guard due.contains(where: { was[$0] == nil }) else { return }
            stage.say(d, "\"took my meds\"")
            await tap(d, due, at: now, was: was) {
                WidgetSync.takeDue(at: now, context: c)
                return true
            }
            let left = due.filter { states(d)[$0] == nil }
            stage.check("med.siri", left.isEmpty, "After \"took my meds\" nothing that was due is still open", expected: "none open", got: left.map(dose).joined(separator: ", "))
        case .wait:
            let w = Stage.waits[s.a]
            stage.say(nil, w.1)
            await quiet(d) { stage.pass(w.0) }
            for d in stage.devices where stage.now.timeIntervalSince1970 - d.lastSync > 13 * 86_400 {
                // The stock follows doses of the last 14 days, undos are kept for 90.
                for id in order { truth[id]!.stockUnsure = true }
                if stage.now.timeIntervalSince1970 - d.lastSync > 80 * 86_400 { for id in order { truth[id]!.dosesUnsure = true } }
            }
        case .sync:
            let way = Stage.Way(rawValue: [0, 0, 0, 1, 2, 3][s.a])!
            stage.say(d, Stage.ways[way.rawValue])
            await stage.sync(d, way)
            // The number may be the other device's now, with its own idea of what each dose took off.
            used[d.isPad] = [:]
        case .meet:
            stage.say(nil, "both devices sync with iCloud until they agree")
            await stage.meet()
            await stage.use(d)
            used = [false: [:], true: [:]]
        case .open:
            guard d.watch.inFront == nil else { return }
            stage.say(d, "you open Ironloop")
            await quiet(d) { await stage.open(d) }
        case .stay:
            stage.say(d, "Ironloop stays open for two minutes")
            await stage.open(d)
            await quiet(d) {
                stage.pass(120)
                if CloudSync.caughtUp {
                    SyncTidy.sameRecords(context: c)
                    Reminders.refreshAll(context: c)
                }
            }
        case .refill:
            await stage.open(d)
            guard let m = med(s.a, on: d) else { return }
            let n = [10, 30, -10, 3][s.b], had = m.stock
            if n < 0, had == nil { return }
            stage.say(d, n > 0 ? "refill \(m.name) by \(n)" : "take back a refill of \(-n) \(m.name)")
            let sure = !truth[m.id]!.stockUnsure && !d.halfway && !d.gotHalf
            number(m, d)
            if had == nil { count(m, d, 0) }
            await quiet(d) { MedActions.refill(m, by: n, context: c) }
            let wanted = max(0, (had ?? 0) + n)
            if sure { stage.check("stock.refill", m.stock == wanted, "A refill changes the stock by exactly its size", expected: "\(wanted)", got: "\(m.stock.map(String.init) ?? "not counted")") }
            if (had ?? 0) + n < 0 { truth[m.id]!.stockUnsure = true }
            truth[m.id]!.refills += n
        case .count:
            await stage.open(d)
            guard let m = med(s.a, on: d) else { return }
            let n: Int? = [20, 5, 0, nil][s.b]
            if n == nil, m.stock == nil { return }
            stage.say(d, n.map { "you count \($0) of \(m.name)" } ?? "stop counting \(m.name)")
            number(m, d)
            await quiet(d) {
                DoseSync.stockCounted(n, of: m, context: c)
                try? c.save()
                MedNotifier.reschedule(context: c)
            }
            count(m, d, n)
            stage.check("stock.count", m.stock == n, "The number you count is the number it shows", expected: "\(n.map(String.init) ?? "not counted")", got: "\(m.stock.map(String.init) ?? "not counted")")
        case .retime:
            await retime(s, d)
        case .units, .pause, .weekdays, .end:
            await stage.open(d)
            guard let m = med(s.a, on: d) else { return }
            let what: String
            var new = plan(m)
            switch Do(rawValue: s.op)! {
            case .units:
                new.units = new.units == 1 ? 2 : 1
                what = "\(m.name) is \(new.units) per dose from now on"
                truth[m.id]!.stockUnsure = true
            case .pause:
                new.active.toggle()
                what = new.active ? "\(m.name) is taken again" : "pause \(m.name)"
            case .weekdays:
                new.weekdays = new.weekdays.isEmpty ? [2, 4, 6] : []
                what = "\(m.name) is for \(new.weekdays.isEmpty ? "every day" : "Mon, Wed and Fri") now"
            default:
                new.end = s.b == 0 ? nil : World.calendar.date(byAdding: .day, value: s.b == 1 ? 0 : 2, to: .now)
                what = "\(m.name) \(new.end.map { "ends on " + Stage.day($0) } ?? "has no end")"
            }
            stage.say(d, what)
            edited(m, d, new)
            await quiet(d) {
                m.unitsPerDose = new.units
                m.isActive = new.active
                m.weekdays = new.weekdays
                m.lastDay = new.end
                try? c.save()
                MedNotifier.reschedule(context: c)
            }
        case .delete:
            // As `MedEditView.delete`.
            await stage.open(d)
            guard let m = med(s.a, on: d) else { return }
            stage.say(d, "delete \(m.name)")
            let id = m.id
            try? c.delete(model: DoseLog.self, where: #Predicate { $0.medicationID == id })
            try? c.delete(model: DoseUndo.self, where: #Predicate { $0.medicationID == id })
            c.delete(m)
            MedNotifier.reschedule(context: c)
            truth[id]!.deleted = true
        case .zone:
            guard World.calendar.timeZone != Stage.zones[s.a] else { return }
            await travel(to: s.a, d)
        case .backup:
            saveBackup(d, knowsCloud: s.a == 0)
        case .restore:
            await restore(d)
        }
    }

    // MARK: Doing something, and what may change by it

    /// A tap about these doses. Nothing else changes, and the stock by exactly what they use.
    private func tap(_ d: Device, _ slots: Set<DoseSlot>, at: Date, was: [DoseSlot: State], _ act: () -> Bool) async {
        let numbers = Dictionary(d.context.rows(Medication.self).map { ($0.id, $0.stock) }, uniquingKeysWith: { a, _ in a })
        let twice = Dictionary(grouping: d.context.rows(Medication.self), by: \.id).contains { $0.value.count > 1 }
        _ = act()
        await PendingReminders.settle()
        let new = states(d)
        for slot in Set(was.keys).union(new.keys) where was[slot] != new[slot] {
            guard slots.contains(slot) else {
                stage.check("med.others", false, "Marking one dose leaves every other dose alone", expected: "\(dose(slot)) stays \(word(was[slot]))", got: word(new[slot]))
                continue
            }
            let last = truth[slot.med]?.taps[slot.time]?.last
            truth[slot.med]?.taps[slot.time, default: []].append(Tap(said: at, state: new[slot], device: d.isPad))
            if truth[slot.med] != nil {
                truth[slot.med]!.tapped.insert(d.isPad)
                cross(slot.med)
            }
            if let by = truth[slot.med]?.movedBy, by != d.isPad { truth[slot.med]!.dosesUnsure = true; truth[slot.med]!.stockUnsure = true }
            // Tapped twice within the difference of the two clocks: which came last can't be told.
            if let last, abs(last.said.timeIntervalSince(at)) < 5 { truth[slot.med]!.dosesUnsure = true }
        }
        for m in d.context.rows(Medication.self) {
            guard let had = numbers[m.id] ?? nil, let left = m.stock else { continue }
            var wanted = had, sure = !d.halfway && !d.gotHalf && !twice && truth[m.id]?.crossed != true && truth[m.id]?.deleted != true
            // The stock follows doses of the last 14 days by itself; one from before then is put right with this tap.
            if slots.contains(where: { $0.med == m.id && at.timeIntervalSince($0.time) > 13 * 86_400 }) { sure = false }
            for slot in slots.filter({ $0.med == m.id }).sorted(by: { $0.time < $1.time }) {
                if was[slot] != .taken, new[slot] == .taken {
                    let n = min(m.unitsPerDose, max(0, wanted))
                    if n < m.unitsPerDose { truth[m.id]?.stockUnsure = true }
                    wanted -= n
                    used[d.isPad]![slot] = n
                } else if was[slot] == .taken, new[slot] != .taken {
                    if let n = used[d.isPad]!.removeValue(forKey: slot) { wanted += n } else { sure = false }
                }
            }
            // The dose is noted with the stock, so all of the medicine is sent, also when nothing was left to take off.
            if slots.contains(where: { $0.med == m.id && was[$0] != new[$0] }) { touch(m.id, d) }
            if truth[m.id]?.touched.count == 2 { truth[m.id]!.plan = nil }
            if sure { stage.check("stock.dose", left == wanted, "The stock changes by exactly what a dose uses, and an undo gives exactly that back",
                                  expected: "\(name(m.id)): \(had) before, \(wanted) after", got: "\(left)") }
            stage.check("stock.negative", left >= 0, "There is never less than nothing left", expected: "0 or more", got: "\(left)")
        }
    }

    /// Something that is not about any dose: they all stay what they are.
    private func quiet(_ d: Device, _ act: () async -> Void) async {
        let was = states(d), stock = d.context.rows(Medication.self).map(\.stock)
        await act()
        guard Device.here === d else { return }
        let new = states(d)
        let changed = Set(was.keys).union(new.keys).filter { was[$0] != new[$0] }.sorted { $0.time < $1.time }
        stage.check("med.byItself", changed.isEmpty, "No dose changes unless you mark it", expected: changed.map { "\(dose($0)) stays \(word(was[$0]))" }.joined(separator: ", "),
                    got: changed.map { word(new[$0]) }.joined(separator: ", "))
        _ = stock
    }

    /// You said how many there are, so what comes off is known again from here.
    private func count(_ m: Medication, _ d: Device, _ n: Int?) {
        truth[m.id]!.counted = n
        truth[m.id]!.refills = 0
        let taken = states(d).filter { $0.key.med == m.id && $0.value == .taken }.map(\.key)
        truth[m.id]!.before = Set(taken.map(\.time))
        for s in taken { used[d.isPad]![s] = nil }
    }

    private func touch(_ id: UUID, _ d: Device) {
        guard truth[id] != nil else { return }
        truth[id]!.touched.insert(d.isPad)
        cross(id)
    }

    private func cross(_ id: UUID) {
        if truth[id]!.movedBy != nil, truth[id]!.touched.union(truth[id]!.tapped).count == 2 { truth[id]!.crossed = true; truth[id]!.dosesUnsure = true }
    }

    private func number(_ m: Medication, _ d: Device) {
        if !stage.inStep { truth[m.id]!.stockUnsure = true }
        truth[m.id]!.numberTouched = true
        touch(m.id, d)
        if truth[m.id]!.touched.count == 2 { truth[m.id]!.plan = nil }
    }

    private func edited(_ m: Medication, _ d: Device, _ new: Plan) {
        touch(m.id, d)
        truth[m.id]!.numberTouched = true
        // A course that is over by now may have been put away by the other device, see README.
        let over = m.lastDay.map { stage.now.timeIntervalSince($0) > 0 } ?? false
        truth[m.id]!.plan = truth[m.id]!.touched.count == 2 || over ? nil : new
    }

    /// As `MedEditView.save` when only the times were changed.
    private func retime(_ s: Step, _ d: Device) async {
        await stage.open(d)
        guard let m = med(s.a, on: d) else { return }
        var new = m.times
        switch s.b {
        case 0: new[0] = min(1439, new[0] + 60)
        case 1: new[0] = max(0, new[0] - 30)
        case 2: new = new.map { min(1439, $0 + 180) }
        case 3: new.append(1260)
        default: if new.count > 1 { new.removeLast() }
        }
        new = Array(Set(new)).sorted()
        guard new != m.times else { return }
        stage.say(d, "\(m.name) is at \(new.map(Stage.minutes).joined(separator: ", ")) now")
        let was = states(d), today = m.schedule.doses(on: .now), same = new.count == m.times.count
        let marked = today.filter { was[DoseSlot(med: m.id, time: $0)] == .taken && World.calendar.isDate($0, inSameDayAs: .now) }.count
        if !stage.inStep { truth[m.id]!.dosesUnsure = true; truth[m.id]!.stockUnsure = true }
        var plan = plan(m)
        plan.times = new
        edited(m, d, plan)
        truth[m.id]!.movedBy = d.isPad
        touch(m.id, d)
        // Something is already marked at the new time: two doses become one, and either may count.
        let onto = Set(d.context.rows(DoseLog.self).filter { $0.medicationID == m.id }.map(\.slot) + d.context.rows(DoseUndo.self).filter { $0.medicationID == m.id }.map(\.slot))
        let base = [0, -1].compactMap { World.calendar.date(byAdding: .day, value: $0, to: World.calendar.startOfDay(for: .now)) }
        let taken = base.contains { b in Set(new).subtracting(m.times).contains { onto.contains(b.addingTimeInterval(Double($0) * 60)) } }
        if taken { truth[m.id]!.dosesUnsure = true; truth[m.id]!.stockUnsure = true }
        if same { MedTimes(context: d.context).moveTodaysLogs(of: m, to: new) }
        m.times = new
        MedNotifier.reschedule(context: d.context)
        let now = states(d)
        // Follow the ones that moved.
        let gone = was.keys.filter { $0.med == m.id && now[$0] != was[$0] }.sorted { $0.time < $1.time }
        let came = now.keys.filter { $0.med == m.id && was[$0] != now[$0] }.sorted { $0.time < $1.time }
        if gone.count == came.count {
            let old = truth[m.id]!.taps
            for g in gone { truth[m.id]!.taps[g.time] = nil }
            for (g, n) in zip(gone, came) {
                truth[m.id]!.taps[n.time] = old[g.time]
                if truth[m.id]!.before.remove(g.time) != nil { truth[m.id]!.before.insert(n.time) }
                used[d.isPad]![n] = used[d.isPad]!.removeValue(forKey: g)
            }
        } else { truth[m.id]!.dosesUnsure = true; truth[m.id]!.stockUnsure = true }
        // An undo of a moved time moves too, but reads as nothing: which one it was isn't known here.
        if truth[m.id]!.taps.contains(where: { $0.value.last?.state == nil }) { truth[m.id]!.dosesUnsure = true }
        if same, !taken {
            let after = m.schedule.doses(on: .now).filter { now[DoseSlot(med: m.id, time: $0)] == .taken && World.calendar.isDate($0, inSameDayAs: .now) }.count
            stage.check("med.retime", after == marked, "Changing a time keeps today's doses you already took as taken", expected: "\(marked) taken today", got: "\(after)")
        }
    }

    private func travel(to z: Int, _ d: Device) async {
        // The doses of this calendar day that are taken, by their time on the clock.
        let cal = World.calendar, day = cal.dateComponents([.year, .month, .day], from: .now), was = states(stage.phone)
        func minute(_ t: Date) -> Int { let c = World.calendar.dateComponents([.hour, .minute], from: t); return c.hour! * 60 + c.minute! }
        var taken: [UUID: Set<Int>] = [:]
        for m in stage.phone.context.rows(Medication.self) where m.isActive {
            taken[m.id] = Set(m.schedule.doses(on: .now).filter { was[DoseSlot(med: m.id, time: $0)] == .taken }.map(minute))
        }
        let from = cal.timeZone
        stage.travel(to: z)
        move(from)
        guard World.calendar.dateComponents([.year, .month, .day], from: .now) == day else { return }
        for m in stage.phone.context.rows(Medication.self) where m.isActive {
            let open = m.schedule.doses(on: .now).filter { taken[m.id]?.contains(minute($0)) == true && states(stage.phone)[DoseSlot(med: m.id, time: $0)] == nil }
            stage.check("med.zone", open.isEmpty, "A dose you took today stays taken when you change time zone", expected: "\(name(m.id)) \(open.first.map(Stage.time) ?? "") taken", got: "open again, so it asks you to take it twice today")
        }
    }

    /// What is known here about doses is by their time on the clock, and stays that.
    private func move(_ from: TimeZone) {
        func here(_ t: Date) -> Date { DayZone.moved(t, from: from, to: World.calendar.timeZone) }
        func here(_ t: [UUID: Truth]) -> [UUID: Truth] {
            t.mapValues { t in
                var t = t
                // A time the clock skips on one side comes back as another.
                if t.taps.keys.contains(where: { DayZone.moved(here($0), from: World.calendar.timeZone, to: from) != $0 }) { t.dosesUnsure = true; t.stockUnsure = true }
                t.taps = Dictionary(t.taps.map { (here($0), $1) }, uniquingKeysWith: +)
                t.before = Set(t.before.map(here))
                let end = t.plan?.end.map(here)
                t.plan?.end = end
                return t
            }
        }
        truth = here(truth)
        for d in [false, true] {
            used[d] = Dictionary(used[d]!.map { (DoseSlot(med: $0.med, time: here($0.time)), $1) }, uniquingKeysWith: { a, _ in a })
            if let b = saved[d] { saved[d] = Backup(context: b.context, mirror: b.mirror, order: b.order, truth: here(b.truth), knowsCloud: b.knowsCloud, whole: b.whole) }
        }
    }

    // MARK: Backups

    private func saveBackup(_ d: Device, knowsCloud: Bool) {
        guard !d.halfway else { return }
        stage.say(d, knowsCloud ? "a backup is made" : "a backup is made that knows nothing of iCloud, as from before iCloud was on")
        saved[d.isPad] = Backup(context: d.context.duplicate(), mirror: d.mirror.duplicate(), order: Set(d.context.rows(Medication.self).map(\.id)), truth: truth, knowsCloud: knowsCloud, whole: stage.inStep)
    }

    private func restore(_ d: Device) async {
        guard let b = saved[d.isPad] else { return }
        let memory = b.knowsCloud
        stage.say(d, "restore that backup")
        d.watch.left()
        d.context = b.context.duplicate(newRecords: !memory)
        let conflict = d.mirror.onConflict
        d.mirror = memory ? b.mirror.duplicate() : Mirror()
        d.mirror.onConflict = conflict
        used[d.isPad] = [:]
        for id in order {
            truth[id]!.plan = nil
            truth[id]!.touched = [false, true]
            // Counted or refilled since: on the restored phone it is the backup's number.
            if truth[id]!.counted != b.truth[id]?.counted || truth[id]!.refills != b.truth[id]?.refills || truth[id]!.numberTouched { truth[id]!.stockUnsure = true }
            truth[id]!.numberTouched = true
            // What the other device did by then wasn't in it.
            if !b.whole || d.sentHalf { truth[id]!.crossed = true; truth[id]!.stockUnsure = true; truth[id]!.dosesUnsure = true }
            // Never sent before the restore: gone, which is what a restore is.
            truth[id]!.dosesUnsure = truth[id]!.dosesUnsure || truth[id]!.taps != b.truth[id]?.taps
            if truth[id]!.dosesUnsure { truth[id]!.stockUnsure = true }
            if truth[id]!.deleted { truth[id]!.dosesUnsure = true }
        }
        await stage.open(d)
    }

    // MARK: Rules that hold at any time

    private func checkReminders(_ d: Device) {
        guard Device.here === d || true, d.planned, !d.halfway else { return }
        let c = d.context, now = Date(timeIntervalSince1970: World.seconds), logged = states(d)
        let active = c.rows(Medication.self).filter(\.isActive)
        let pending = d.center.pending.filter { $0.identifier.hasPrefix("med-dose-") }
        let week = now.addingTimeInterval(9 * 86_400)
        // As far as they reach when there are more than fit. A few may have rung since.
        let limit = d.center.pending.filter { $0.identifier.hasPrefix("med-") }.count >= MedNotifier.budget - 5
            ? min(week, pending.map(\.fireAt).max() ?? now) : week
        var wanted: Set<DoseSlot> = []
        let today = World.calendar.startOfDay(for: now), week10 = (0...10).compactMap { World.calendar.date(byAdding: .day, value: $0, to: today) }
        for m in active {
            let schedule = m.schedule
            for (day, on) in week10.enumerated() {
                let doses = Self.doses(schedule, on: on)
                for t in doses where t > now && t < limit && t >= m.createdAt.addingTimeInterval(-60) && logged[DoseSlot(med: m.id, time: t)] == nil {
                    wanted.insert(DoseSlot(med: m.id, time: t))
                }
                guard day < 4, !doses.isEmpty, !Self.plain(on) else { continue }
                // The clock says what you set, unless it skips that time tonight.
                let clock = doses.map { let c = World.calendar.dateComponents([.hour, .minute], from: $0); return c.hour! * 60 + c.minute! }
                let real = Set(m.times).filter { World.calendar.date(bySettingHour: $0 / 60, minute: $0 % 60, second: 0, of: on).map({ World.calendar.isDate($0, inSameDayAs: on) ? Stage.time($0) : "" }) == ($0 < 600 ? "0" : "") + Stage.minutes($0) }.sorted()
                stage.check("med.clock", Set(clock).isSuperset(of: real) || clock == m.times.sorted(), "A dose is due when the clock shows the time you set, also on the day the clocks change",
                            expected: "\(m.name) at \(real.map(Stage.minutes).joined(separator: ", ")) on \(Stage.day(on))", got: clock.map(Stage.minutes).joined(separator: ", "))
            }
        }
        // A phone that was away longer than it plans ahead has run out, and says so itself.
        if let last = pending.map(\.fireAt).max(), last < limit, d.watch.inFront == nil { wanted = wanted.filter { $0.time <= last } }
        else if pending.isEmpty, d.watch.inFront == nil { return }
        var have: Set<DoseSlot> = []
        for r in pending where r.fireAt < limit { for id in Reminders.Tap.medIDs(r.content.userInfo) { have.insert(DoseSlot(med: id, time: r.fireAt)) } }
        let missing = wanted.subtracting(have).sorted { $0.time < $1.time }, extra = have.subtracting(wanted).sorted { $0.time < $1.time }
        stage.check("med.reminderMissing", missing.isEmpty, "Every dose still to come has a reminder", expected: missing.prefix(2).map(dose).joined(separator: ", "), got: "no reminder for it")
        stage.check("med.reminderExtra", extra.isEmpty, "There is no reminder for a dose that is logged or no longer due", expected: "none", got: "a reminder for " + extra.prefix(2).map(dose).joined(separator: ", "))
        for r in d.center.pending where r.identifier.hasPrefix("med-nag-") || r.identifier.hasPrefix("medsnooze-") {
            guard let slot = Reminders.Tap.slot(r.content.userInfo) else { continue }
            let slots = Reminders.Tap.medIDs(r.content.userInfo).map { DoseSlot(med: $0, time: slot) }
            guard slot >= ReminderPlan.loggedFrom(now) else { continue }
            stage.check("med.nag", slots.contains { logged[$0] == nil }, "\"Did you take it?\" isn't asked about a dose that is logged", expected: "no question about \(slots.map(dose).joined(separator: ", "))", got: "it is still planned")
        }
    }

    /// Not on a day the clocks change.
    private static func plain(_ t: Date) -> Bool {
        let day = World.calendar.startOfDay(for: t)
        return World.calendar.date(byAdding: .day, value: 1, to: day).map { $0.timeIntervalSince(day) == 86_400 } ?? true
    }

    func checkEnd() -> [String: String] {
        let phone = stage.phone, pad = stage.pad, a = states(phone), b = states(pad)
        var out: [String: String] = [:]
        let differ = Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }.sorted { $0.time < $1.time }
        stage.check("sync.sameDoses", differ.isEmpty, "Once both devices have synced they say the same about every dose",
                    expected: "the same on both", got: differ.map { "\(dose($0)): \(word(a[$0])) on the iPhone, \(word(b[$0])) on the iPad" }.joined(separator: "; "))
        for id in order {
            let t = truth[id]!
            let here = phone.context.rows(Medication.self).filter { $0.id == id }, there = pad.context.rows(Medication.self).filter { $0.id == id }
            stage.check("sync.once", here.count <= 1 && there.count <= 1, "A medicine is there once, not twice", expected: "one \(t.name)", got: "\(max(here.count, there.count))")
            if t.deleted {
                if saved.isEmpty { stage.check("sync.deleted", here.isEmpty && there.isEmpty, "What you deleted stays deleted on both devices", expected: "no \(t.name)", got: "it is back") }
                continue
            }
            stage.check("sync.lost", here.count == 1 && there.count == 1, "No medicine disappears by itself", expected: "\(t.name) on both devices", got: "missing on the \(here.isEmpty ? "iPhone" : "iPad")")
            guard let m = here.first, let p = there.first else { continue }
            stage.check("sync.sameStock", m.stock == p.stock, "Once both devices have synced they show the same stock", expected: "the same on both", got: "\(t.name): \(m.stock.map(String.init) ?? "not counted") on the iPhone, \(p.stock.map(String.init) ?? "not counted") on the iPad")
            stage.check("sync.samePlan", plan(m) == plan(p), "Once both devices have synced they show the same plan", expected: "the same on both", got: "\(t.name): \(plan(m)) and \(plan(p))")
            if var plan = t.plan {
                // A course that is over is put away by itself. That changes the medicine too, and then the other device
                // loses what it changed on it in the meantime: iCloud keeps one of the two whole.
                let over = plan.end.map { stage.now.timeIntervalSince($0) > 0 } ?? false
                if plan.end != nil { plan.active = m.isActive }
                stage.check("sync.planKept", self.plan(m) == plan || over, "A change to a medicine stays when the other device changed nothing about it",
                            expected: "\(t.name): \(plan)", got: "\(self.plan(m))")
            }
            if !t.dosesUnsure {
                for (time, taps) in t.taps {
                    guard let last = taps.max(by: { $0.said < $1.said }) else { continue }
                    let now = a[DoseSlot(med: id, time: time)]
                    // One took it, the other skipped it without knowing: taken wins.
                    let fine = now == last.state || (last.state == .skipped && now == .taken && taps.contains { $0.state == .taken && $0.device != last.device })
                    stage.check("sync.lastWord", fine, "What you marked last is what counts, whichever device it was on", expected: "\(dose(DoseSlot(med: id, time: time))) \(word(last.state))", got: word(now))
                }
                if !t.stockUnsure, let counted = t.counted, let left = m.stock {
                    let taken = Set(a.filter { $0.key.med == id && $0.value == .taken }.map(\.key.time))
                    let wanted = counted + t.refills - taken.subtracting(t.before).count * m.unitsPerDose + t.before.subtracting(taken).count * m.unitsPerDose
                    if wanted >= 0 {
                        stage.check("stock.ledger", left == wanted, "The stock is what you had, plus refills, minus every dose taken, each once",
                                    expected: "\(t.name): \(counted) and \(t.refills) added, \(taken.subtracting(t.before).count) doses of \(m.unitsPerDose) taken: \(wanted)", got: "\(left)")
                    }
                    out["stock \(t.name)"] = "\(left)"
                }
            }
            if !t.dosesUnsure { for (s, v) in a where s.med == id { out[dose(s)] = v.rawValue } }
        }
        let open = phone.context.rows(CaptureItem.self).filter { !$0.done }.map(\.text)
        stage.check("shopping.once", Set(open).count == open.count, "Something running out is on the shopping list once", expected: "once", got: open.sorted().joined(separator: ", "))
        return out
    }
}

/// The same, with backups made and put back in between.
final class RestoreArea: MedsArea {
    override class var title: String { "Sync and restore" }
    override class func weight(_ d: Do) -> Int {
        switch d {
        case .backup: 7
        case .restore: 7
        case .sync: 24
        case .zone, .units, .weekdays, .end: 0
        default: super.weight(d)
        }
    }
}
