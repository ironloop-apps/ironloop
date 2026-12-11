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

/// One scheduled dose that was taken or skipped. Missing entries mean not yet taken.
@Model
final class DoseLog {
    var id: UUID = UUID()
    var medicationID: UUID = UUID()
    var scheduledFor: Date = Date()
    var takenAt: Date?
    var skipped: Bool = false

    init(medicationID: UUID, scheduledFor: Date, takenAt: Date? = nil, skipped: Bool = false) {
        self.medicationID = medicationID
        self.scheduledFor = scheduledFor
        self.takenAt = takenAt
        self.skipped = skipped
    }
}

enum MedForm: String, CaseIterable, Identifiable {
    case tablet, capsule, liquid, drops, inhaler, injection, cream, other

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .tablet: "pills.fill"
        case .capsule: "capsule.fill"
        case .liquid: "drop.fill"
        case .drops: "eyedropper.halffull"
        case .inhaler: "lungs.fill"
        case .injection: "syringe.fill"
        case .cream: "hand.raised.fill"
        case .other: "cross.vial.fill"
        }
    }
}

extension MedLogic {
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
}
