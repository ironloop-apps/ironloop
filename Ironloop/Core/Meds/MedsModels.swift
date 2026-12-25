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

    init(name: String, dose: String = "", form: MedForm = .tablet, times: [Int] = [9 * 60]) {
        self.name = name
        self.dose = dose
        self.formRaw = form.rawValue
        self.times = times.sorted()
    }

    var form: MedForm {
        get { MedForm(rawValue: formRaw) ?? .tablet }
        set { formRaw = newValue.rawValue }
    }

    var schedule: MedSchedule {
        MedSchedule(times: times, weekdays: weekdays, start: startDate, end: endDate)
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

    init(medicationID: UUID, scheduledFor: Date, takenAt: Date? = nil, skipped: Bool = false, loggedAt: Date? = nil) {
        self.medicationID = medicationID
        self.scheduledFor = scheduledFor
        self.takenAt = takenAt
        self.skipped = skipped
        self.loggedAt = loggedAt
    }

    var mark: DoseMark { DoseMark(takenAt: takenAt, skipped: skipped, loggedAt: loggedAt) }

    /// The logs that no later undo covers. A copy of an undone dose can still come in from another
    /// device, and is there until `DoseSync.settle` clears it.
    static func standing(_ logs: [DoseLog], _ undos: [DoseUndo]) -> [DoseLog] {
        guard !undos.isEmpty else { return logs }
        let undone = Dictionary(undos.map { (DoseSlot(med: $0.medicationID, time: $0.scheduledFor), $0.at) }, uniquingKeysWith: max)
        return logs.filter { log in
            // Hardly any dose was undone.
            guard let at = undone[DoseSlot(med: log.medicationID, time: log.scheduledFor)] else { return true }
            return log.mark.stands(undone: at)
        }
    }

    /// The standing logs of doses scheduled from `from` on, latest first.
    @MainActor
    static func standing(from: Date = .distantPast, context: ModelContext) -> [DoseLog] {
        let logs = (try? context.fetch(FetchDescriptor<DoseLog>(predicate: #Predicate { $0.scheduledFor >= from },
                                                                sortBy: [SortDescriptor(\.scheduledFor, order: .reverse)]))) ?? []
        return standing(logs, (try? context.fetch(FetchDescriptor<DoseUndo>())) ?? [])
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

    init(medicationID: UUID, scheduledFor: Date, at: Date) {
        self.medicationID = medicationID
        self.scheduledFor = scheduledFor
        self.at = at
    }
}

/// Which dose a record is about.
struct DoseSlot: Hashable {
    let med: UUID
    let time: Date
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

        let since = window(now), from = min(since, undos.map(\.scheduledFor).min() ?? since)
        let logs = (try? context.fetch(FetchDescriptor<DoseLog>(predicate: #Predicate { $0.scheduledFor >= from }))) ?? []
        let logsBySlot = Dictionary(grouping: logs) { DoseSlot(med: $0.medicationID, time: $0.scheduledFor) }
        let undosBySlot = Dictionary(grouping: undos) { DoseSlot(med: $0.medicationID, time: $0.scheduledFor) }
        var doses: [UUID: [Date: DoseRecords]] = [:]
        for slot in Set(logsBySlot.keys).union(undosBySlot.keys) {
            let l = logsBySlot[slot] ?? [], u = undosBySlot[slot] ?? []
            let records = DoseRecords(marks: l.map(\.mark), undos: u.map(\.at))
            doses[slot.med, default: [:]][slot.time] = records
            if replace(l, u, with: records.tidied(), slot: slot, context: context) { changed = true }
        }
        var low: [String] = []
        if imported {
            let before = seen
            for med in (try? context.fetch(FetchDescriptor<Medication>())) ?? [] {
                // Not only what is corrected here: the other device may have done that first.
                let had = before[med.id.uuidString] ?? med.stock
                if let new = med.doseStock.corrected(doses[med.id] ?? [:], units: med.unitsPerDose, since: since) {
                    note(new, on: med)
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
        let logs = (try? context.fetch(FetchDescriptor<DoseLog>(predicate: #Predicate { $0.scheduledFor >= since }))) ?? []
        var removed = 0
        for (slot, copies) in Dictionary(grouping: logs, by: { DoseSlot(med: $0.medicationID, time: $0.scheduledFor) }) where copies.count > 1 {
            replace(copies, [], with: DoseRecords(marks: copies.map(\.mark)).oneCopy(), slot: slot, context: context)
            removed += copies.count - 1
        }
        return removed
    }

    /// Writes only the difference. Returns whether there was one.
    @discardableResult
    static func replace(_ logs: [DoseLog], _ undos: [DoseUndo], with new: DoseRecords, slot: DoseSlot, context: ModelContext) -> Bool {
        let marks = SyncLogic.difference(logs, \.mark, to: new.marks), times = SyncLogic.difference(undos, \.at, to: new.undos)
        for l in marks.drop { context.delete(l) }
        for u in times.drop { context.delete(u) }
        for m in marks.add {
            context.insert(DoseLog(medicationID: slot.med, scheduledFor: slot.time, takenAt: m.takenAt, skipped: m.skipped, loggedAt: m.loggedAt))
        }
        for at in times.add { context.insert(DoseUndo(medicationID: slot.med, scheduledFor: slot.time, at: at)) }
        return !(marks.drop.isEmpty && marks.add.isEmpty && times.drop.isEmpty && times.add.isEmpty)
    }

    /// Every dose of a medicine the stock may still follow.
    private static func doses(of med: Medication, from: Date, context: ModelContext) -> [Date: DoseRecords] {
        let id = med.id
        let logs = (try? context.fetch(FetchDescriptor<DoseLog>(predicate: #Predicate { $0.medicationID == id && $0.scheduledFor >= from }))) ?? []
        let undos = (try? context.fetch(FetchDescriptor<DoseUndo>(predicate: #Predicate { $0.medicationID == id && $0.scheduledFor >= from }))) ?? []
        var out: [Date: DoseRecords] = [:]
        for l in logs { out[l.scheduledFor, default: DoseRecords()].marks.append(l.mark) }
        for u in undos { out[u.scheduledFor, default: DoseRecords()].undos.append(u.at) }
        return out
    }

    /// The stock after one tap. Before the records themselves are changed.
    static func moveStock(of med: Medication, at time: Date, from before: DoseRecords, to after: DoseRecords, now: Date, context: ModelContext) {
        guard med.stock != nil else { return }
        let since = window(now)
        note(med.doseStock.moved(at: time, from: before, to: after, others: doses(of: med, from: since, context: context),
                                 units: med.unitsPerDose, since: since), on: med)
    }

    /// You counted them yourself: everything taken until now is already off that number.
    static func stockCounted(_ stock: Int?, of med: Medication, now: Date = .now, context: ModelContext) {
        note(DoseStock(left: stock).settled(doses(of: med, from: window(now), context: context), units: med.unitsPerDose, since: window(now)), on: med)
    }

    static func refill(_ med: Medication, by added: Int, now: Date = .now, context: ModelContext) {
        note(med.doseStock.refilled(by: added, doses(of: med, from: window(now), context: context), units: med.unitsPerDose, since: window(now)), on: med)
    }

    private static func note(_ new: DoseStock, on med: Medication) {
        defer { saw(med) }
        guard new != med.doseStock else { return }
        med.stock = new.left
        med.stockDoses = new.saved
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
    var doseStock: DoseStock { DoseStock(left: stock, saved: stockDoses) }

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
        for med in meds where med.isActive && canClose(end: med.endDate, now: now) {
            med.isActive = false
            changed = true
        }
        if changed { try? context.save() }
    }
}
