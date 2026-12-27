import Foundation
import SwiftData

/// A medicine or supplement with its schedule and stock.
@Model
final class Medication {
    var id: UUID = UUID()
    var name: String = ""
    /// Free text such as "500 mg" or "1 tablet".
    var dose: String = ""
    var formRaw: String = MedForm.tablet.rawValue
    var instructions: String = ""
    /// Minutes after midnight for each daily dose, sorted.
    var times: [Int] = [9 * 60]
    /// Weekdays the medicine is taken (1 = Sunday ... 7 = Saturday). Empty means every day.
    var weekdays: [Int] = []
    var startDate: Date = Date()
    var endDate: Date?
    /// Units left (tablets, capsules...). Nil when not tracked.
    var stock: Int?
    /// The doses already taken off `stock`, see `DoseStock`. Always saved together with it.
    var stockDoses: String?
    /// Units used per dose.
    var unitsPerDose: Int = 1
    var refillWarnDays: Int = 5
    var isActive: Bool = true
    var createdAt: Date = Date()
    /// Where `startDate` and `endDate` were written, see `DayZone`. Nil from older versions.
    var zone: String?

    init(name: String, dose: String = "", form: MedForm = .tablet, times: [Int] = [9 * 60]) {
        self.name = name
        self.dose = dose
        self.formRaw = form.rawValue
        self.times = times.sorted()
        self.zone = DayZone.current
    }

    var form: MedForm {
        get { MedForm(rawValue: formRaw) ?? .tablet }
        set { formRaw = newValue.rawValue }
    }

    var schedule: MedSchedule {
        MedSchedule(times: times, weekdays: weekdays, start: DayZone.here(startDate, from: datesIn), end: lastDay)
    }

    private var datesIn: String? { zone ?? DayZone.remembered(before: createdAt) }

    /// The last day of the course, as that day here.
    var lastDay: Date? {
        get { endDate.map { DayZone.here($0, from: datesIn) } }
        set {
            // Where an old medicine was made may not be known yet. This zone isn't it, or its first day would move for good.
            zone = datesIn
            endDate = newValue.map { DayZone.day($0, in: zone) }
        }
    }

    /// Where a new record of one of its doses is written.
    var writesIn: String { datesIn ?? DayZone.current }

    /// The number left with the doses taken off it, by their times here.
    func doseStock(_ logs: [DoseLog], _ undos: [DoseUndo]) -> DoseStock {
        func moments(_ l: [DoseLog], _ u: [DoseUndo]) -> [Int: Date] {
            Dictionary(l.map { (DoseStock.slot($0.scheduledFor), $0.slot) } + u.map { (DoseStock.slot($0.scheduledFor), $0.slot) }, uniquingKeysWith: { a, _ in a })
        }
        let old = moments(logs.filter { $0.zone == nil }, undos.filter { $0.zone == nil })
        return DoseStock.read(stock, stockDoses, old: old, all: old.merging(moments(logs, undos)) { a, _ in a }, zone: zone, made: createdAt)
    }

    /// - Parameter logs: the records of its doses as they stay, without one that is about to be replaced.
    func save(_ new: DoseStock, _ logs: [DoseLog]) {
        // Also without those the same sync has just cleared away.
        let logs = logs.filter { !$0.isDeleted }
        stock = new.left
        func moments(in zone: String?) -> [Int: Int] {
            Dictionary(logs.filter { $0.zone == zone }.map { (DoseStock.slot($0.slot), DoseStock.slot($0.scheduledFor)) }, uniquingKeysWith: min)
        }
        stockDoses = new.written(in: writesIn, old: moments(in: nil), own: moments(in: writesIn))
    }
}

/// One scheduled dose that was taken or skipped. Missing entries mean not yet taken. One that was
/// undone since may still be here: read them through `standing`.
@Model
final class DoseLog {
    var id: UUID = UUID()
    var medicationID: UUID = UUID()
    var scheduledFor: Date = Date()
    var takenAt: Date?
    var skipped: Bool = false
    /// When it was logged, see `DoseMark`. Optional: records from older versions have none.
    var loggedAt: Date?
    /// Where `scheduledFor` was written, see `DayZone`. Nil from older versions.
    var zone: String?

    init(medicationID: UUID, scheduledFor: Date, takenAt: Date? = nil, skipped: Bool = false, loggedAt: Date? = nil) {
        self.medicationID = medicationID
        self.scheduledFor = scheduledFor
        self.takenAt = takenAt
        self.skipped = skipped
        self.loggedAt = loggedAt
        self.zone = DayZone.current
    }

    /// The day and time the dose was planned for, as they are here. Never `scheduledFor` itself, which is only the
    /// moment that was in the time zone it was logged in.
    var slot: Date { DayZone.slot(scheduledFor, zone: zone, made: loggedAt ?? takenAt) }

    /// - Parameter zone: see `Medication.writesIn`.
    func move(to slot: Date, in zone: String?) { (scheduledFor, self.zone) = DayZone.written(slot, in: zone) }

    /// How far a dose can be from its moment in another time zone, for reading enough of them.
    static let zones: TimeInterval = 2 * 86_400

    var mark: DoseMark { DoseMark(takenAt: takenAt, skipped: skipped, loggedAt: loggedAt) }

    /// The logs that no later undo covers. A copy of an undone dose can still come in from another
    /// device, and is there until `DoseSync.settle` clears it.
    static func standing(_ logs: [DoseLog], _ undos: [DoseUndo]) -> [DoseLog] {
        guard !undos.isEmpty else { return logs }
        let undone = Dictionary(undos.map { (DoseSlot(med: $0.medicationID, time: $0.slot), $0.at) }, uniquingKeysWith: max)
        return logs.filter { log in
            // Hardly any dose was undone.
            guard let at = undone[DoseSlot(med: log.medicationID, time: log.slot)] else { return true }
            return log.mark.stands(undone: at)
        }
    }

    /// The standing logs of doses scheduled from `from` on, latest first.
    @MainActor
    static func standing(from: Date = .distantPast, context: ModelContext) -> [DoseLog] {
        let least = from.addingTimeInterval(-zones)
        let logs = (try? context.fetch(FetchDescriptor<DoseLog>(predicate: #Predicate { $0.scheduledFor >= least }))) ?? []
        let sorted = logs.map { ($0, $0.slot) }.filter { $0.1 >= from }.sorted { $0.1 > $1.1 }.map(\.0)
        return standing(sorted, (try? context.fetch(FetchDescriptor<DoseUndo>())) ?? [])
    }

    /// Every record of one dose, and every undo of it.
    @MainActor
    static func records(of med: UUID, at slot: Date, context: ModelContext) -> (logs: [DoseLog], undos: [DoseUndo]) {
        let from = slot.addingTimeInterval(-zones), to = slot.addingTimeInterval(zones)
        let logs = (try? context.fetch(FetchDescriptor<DoseLog>(predicate: #Predicate { $0.medicationID == med && $0.scheduledFor >= from && $0.scheduledFor <= to }))) ?? []
        let undos = (try? context.fetch(FetchDescriptor<DoseUndo>(predicate: #Predicate { $0.medicationID == med && $0.scheduledFor >= from && $0.scheduledFor <= to }))) ?? []
        return (logs.filter { $0.slot == slot }, undos.filter { $0.slot == slot })
    }

    /// The record that counts out of all those of one dose, see `SyncLogic.dose`.
    static func counting(_ logs: [DoseLog]) -> DoseLog? {
        SyncLogic.dose(logs, taken: { $0.takenAt != nil }, skipped: { $0.skipped })
    }
}

/// A dose that was marked and then undone. A record of its own, which older versions of the app
/// don't know and so can't tidy away as an empty duplicate.
@Model
final class DoseUndo {
    var id: UUID = UUID()
    var medicationID: UUID = UUID()
    var scheduledFor: Date = Date()
    var at: Date = Date()
    /// Where `scheduledFor` was written, see `DayZone`. Nil from older versions.
    var zone: String?

    init(medicationID: UUID, scheduledFor: Date, at: Date) {
        self.medicationID = medicationID
        self.scheduledFor = scheduledFor
        self.at = at
        self.zone = DayZone.current
    }

    /// As `DoseLog.slot`.
    var slot: Date { DayZone.slot(scheduledFor, zone: zone, made: at) }
    func move(to slot: Date, in zone: String?) { (scheduledFor, self.zone) = DayZone.written(slot, in: zone) }
}

/// Puts `DoseRecords` and `DoseStock` to work on the stored records.
@MainActor
enum DoseSync {
    /// How far back the stock follows what comes in.
    private static func window(_ now: Date) -> Date { Calendar.current.date(byAdding: .day, value: -14, to: now) ?? now }

    /// Clears what an undo covers. Runs on every device, after every sync and whenever the app comes
    /// forward. The stock follows only once iCloud's changes are in (`imported`): it is saved with
    /// the rest of the medicine, and what this device has of that may be days old.
    static func settle(context: ModelContext, imported: Bool, now: Date = .now) {
        var undos = (try? context.fetch(FetchDescriptor<DoseUndo>())) ?? []
        var changed = false
        // By now every device has long heard of it.
        let old = now.addingTimeInterval(-90 * 86_400)
        for u in undos where u.scheduledFor < old {
            context.delete(u)
            changed = true
        }
        undos.removeAll { $0.scheduledFor < old }
        if undos.isEmpty, !imported {
            if changed { try? context.save() }
            return
        }

        let since = window(now), from = min(since, undos.map(\.slot).min() ?? since).addingTimeInterval(-DoseLog.zones)
        let logs = (try? context.fetch(FetchDescriptor<DoseLog>(predicate: #Predicate { $0.scheduledFor >= from }))) ?? []
        let logsBySlot = Dictionary(grouping: logs) { DoseSlot(med: $0.medicationID, time: $0.slot) }
        let undosBySlot = Dictionary(grouping: undos) { DoseSlot(med: $0.medicationID, time: $0.slot) }
        var doses: [UUID: [Date: DoseRecords]] = [:]
        for slot in Set(logsBySlot.keys).union(undosBySlot.keys) {
            let l = logsBySlot[slot] ?? [], u = undosBySlot[slot] ?? []
            let records = DoseRecords(marks: l.map(\.mark), undos: u.map(\.at))
            doses[slot.med, default: [:]][slot.time] = records
            if replace(l, u, with: records.tidied(), slot: slot, context: context) { changed = true }
        }
        var low: [String] = []
        if imported {
            let before = seen, logsOf = Dictionary(grouping: logs, by: \.medicationID), undosOf = Dictionary(grouping: undos, by: \.medicationID)
            for med in (try? context.fetch(FetchDescriptor<Medication>())) ?? [] {
                // Not only what is corrected here: the other device may have done that first.
                let had = before[med.id.uuidString] ?? med.stock
                let logs = logsOf[med.id] ?? [], stock = med.doseStock(logs, undosOf[med.id] ?? [])
                if let new = stock.corrected(doses[med.id] ?? [:], units: med.unitsPerDose, since: since) {
                    note(new, was: stock, on: med, logs)
                    changed = true
                }
                if med.wentLow(from: had) { low.append(med.name) }
                saw(med)
            }
        }
        if changed { try? context.save() }
        // Doses of both devices together ran it down. One device writes that, or it is listed twice.
        guard SyncLogic.tidiesHere(isPad: Hardware.isPad) else { return }
        for name in low { Shopping.add(name, context: context) }
    }

    /// Leaves one record where both devices logged the same dose. Returns how many it removed.
    static func oneCopy(since: Date, context: ModelContext) -> Int {
        let from = since.addingTimeInterval(-DoseLog.zones)
        let logs = (try? context.fetch(FetchDescriptor<DoseLog>(predicate: #Predicate { $0.scheduledFor >= from }))) ?? []
        var removed = 0
        for (slot, copies) in Dictionary(grouping: logs, by: { DoseSlot(med: $0.medicationID, time: $0.slot) }) where copies.count > 1 {
            let kept = DoseRecords(marks: copies.map(\.mark)).oneCopy()
            replace(copies, [], with: kept, slot: slot, context: context)
            removed += copies.count - kept.marks.count
        }
        return removed
    }

    /// Writes only the difference. Returns whether there was one.
    @discardableResult
    static func replace(_ logs: [DoseLog], _ undos: [DoseUndo], with new: DoseRecords, slot: DoseSlot, context: ModelContext) -> Bool {
        let marks = SyncLogic.difference(logs, \.mark, to: new.marks), times = SyncLogic.difference(undos, \.at, to: new.undos)
        for l in marks.drop { context.delete(l) }
        for u in times.drop { context.delete(u) }
        guard !marks.add.isEmpty || !times.add.isEmpty else { return !(marks.drop.isEmpty && times.drop.isEmpty) }
        let id = slot.med, med = (try? context.fetch(FetchDescriptor<Medication>(predicate: #Predicate { $0.id == id })))?.first
        for m in marks.add {
            let log = DoseLog(medicationID: id, scheduledFor: slot.time, takenAt: m.takenAt, skipped: m.skipped, loggedAt: m.loggedAt)
            log.move(to: slot.time, in: med?.writesIn)
            context.insert(log)
        }
        for at in times.add {
            let undo = DoseUndo(medicationID: id, scheduledFor: slot.time, at: at)
            undo.move(to: slot.time, in: med?.writesIn)
            context.insert(undo)
        }
        return true
    }

    /// The stock, and every dose of a medicine it may still follow.
    private static func stock(of med: Medication, from: Date, context: ModelContext) -> (now: DoseStock, doses: [Date: DoseRecords], logs: [DoseLog]) {
        let id = med.id, from = from.addingTimeInterval(-DoseLog.zones)
        let logs = (try? context.fetch(FetchDescriptor<DoseLog>(predicate: #Predicate { $0.medicationID == id && $0.scheduledFor >= from }))) ?? []
        let undos = (try? context.fetch(FetchDescriptor<DoseUndo>(predicate: #Predicate { $0.medicationID == id && $0.scheduledFor >= from }))) ?? []
        var out: [Date: DoseRecords] = [:]
        for l in logs { out[l.slot, default: DoseRecords()].marks.append(l.mark) }
        for u in undos { out[u.slot, default: DoseRecords()].undos.append(u.at) }
        return (med.doseStock(logs, undos), out, logs)
    }

    /// The stock after one tap. Before the records themselves are changed.
    static func moveStock(of med: Medication, at time: Date, from before: DoseRecords, to after: DoseRecords, now: Date, context: ModelContext) {
        guard med.stock != nil else { return }
        // The dose itself too, when it is an old one.
        let since = window(now), (stock, doses, logs) = stock(of: med, from: min(since, time), context: context)
        note(stock.moved(at: time, from: before, to: after, others: doses, units: med.unitsPerDose, since: since), was: stock, on: med, logs.filter { $0.slot != time })
    }

    /// You counted them yourself: everything taken until now is already off that number.
    static func stockCounted(_ stock: Int?, of med: Medication, now: Date = .now, context: ModelContext) {
        let (was, doses, logs) = self.stock(of: med, from: window(now), context: context)
        note(DoseStock(left: stock).settled(doses, units: med.unitsPerDose, since: window(now)), was: was, on: med, logs)
    }

    static func refill(_ med: Medication, by added: Int, now: Date = .now, context: ModelContext) {
        let (stock, doses, logs) = stock(of: med, from: window(now), context: context)
        note(stock.refilled(by: added, doses, units: med.unitsPerDose, since: window(now)), was: stock, on: med, logs)
    }

    private static func note(_ new: DoseStock, was: DoseStock, on med: Medication, _ logs: [DoseLog]) {
        defer { saw(med) }
        guard new != was else { return }
        med.save(new, logs)
    }

    private static let seenKey = "meds.stockSeen"
    /// Each medicine's stock when this device last looked, so going low is noticed once, whichever
    /// device brought it about.
    private static var seen: [String: Int] { UserDefaults.standard.dictionary(forKey: seenKey) as? [String: Int] ?? [:] }

    private static func saw(_ med: Medication) {
        var all = seen
        guard all[med.id.uuidString] != med.stock else { return }
        all[med.id.uuidString] = med.stock
        UserDefaults.standard.set(all, forKey: seenKey)
    }
}

extension Medication {
    /// Whether the stock has just come down to where you want to be warned.
    func wentLow(from before: Int?) -> Bool {
        MedLogic.wentLow(from: before, to: stock, unitsPerDose: unitsPerDose, dosesPerDay: schedule.dosesPerDay, warnDays: refillWarnDays)
    }
}

extension MedLogic {
    /// Pauses medicines whose course has ended, so they leave the schedule, Home and the
    /// Emergency card by themselves. Their history stays.
    @MainActor
    static func closeEndedCourses(context: ModelContext, now: Date = .now) {
        let meds = (try? context.fetch(FetchDescriptor<Medication>())) ?? []
        var changed = false
        for med in meds where med.isActive && canClose(end: med.lastDay, now: now) {
            med.isActive = false
            changed = true
        }
        if changed { try? context.save() }
    }
}
