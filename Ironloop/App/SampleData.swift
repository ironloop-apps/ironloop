import Foundation
import SwiftData

/// Made-up history used only by UI tests (in-memory store), so screenshots show real-looking screens.
enum SampleData {
    static func seed(_ context: ModelContext) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        // Six sessions over the last two weeks, alternating A/B, with steady progress.
        for n in 0..<6 {
            let daysAgo = 15 - n * 2 - (n / 2)
            let start = cal.date(byAdding: .day, value: -daysAgo, to: today)!.addingTimeInterval(18 * 3600)
            let day = n.isMultiple(of: 2) ? BeginnerProgram.dayA : BeginnerProgram.dayB
            let session = WorkoutSession(dayID: day.id, startedAt: start)
            context.insert(session)
            let round = n / 2
            for slot in day.slots {
                let base = baseWeight[slot.exerciseID] ?? 0
                for i in 0..<slot.prescription.sets {
                    let reps = min(slot.prescription.high, slot.prescription.low + round + (i == 2 ? -1 : 0))
                    let set = LoggedSet(exerciseID: slot.exerciseID, index: i, weight: base + Double(round) * 2, reps: reps)
                    set.done = true
                    set.loggedAt = start.addingTimeInterval(Double(i) * 120)
                    session.sets.append(set)
                }
            }
            session.finishedAt = start.addingTimeInterval(55 * 60)
        }
        seedMeds(context, today: today)
        seedCabinet(context, today: today)
        try? context.save()
    }

    private static func seedMeds(_ context: ModelContext, today: Date) {
        let d3 = Medication(name: "Vitamin D3", dose: "1000 IU", form: .capsule, times: [9 * 60])
        d3.instructions = "After breakfast"
        d3.stock = 3
        let omega = Medication(name: "Omega-3", dose: "1 capsule", form: .capsule, times: [9 * 60, 21 * 60])
        omega.stock = 40
        let allergy = Medication(name: "Cetirizine", dose: "10 mg", form: .tablet, times: [22 * 60])
        allergy.weekdays = [2, 4, 6]
        for m in [d3, omega, allergy] {
            m.startDate = Calendar.current.date(byAdding: .day, value: -30, to: today)!
            context.insert(m)
        }
        let morning = Calendar.current.date(byAdding: .minute, value: 9 * 60, to: today)!
        context.insert(DoseLog(medicationID: d3.id, scheduledFor: morning, takenAt: morning.addingTimeInterval(600)))
    }

    private static func seedCabinet(_ context: ModelContext, today: Date) {
        func add(_ kind: CabinetKind, _ name: String, _ cat: String, qty: Int, unit: String, lowAt: Int? = nil,
                 expiresInDays: Int? = nil, usedFor: String = "", location: String = "") {
            let i = CabinetItem(kind: kind, name: name, category: cat, quantity: qty)
            i.unit = unit
            i.lowAt = lowAt
            i.expiry = expiresInDays.flatMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
            i.usedFor = usedFor
            i.location = location
            context.insert(i)
        }
        add(.medical, "Paracetamol 650", "Pain & fever", qty: 12, unit: "tablets", lowAt: 4, expiresInDays: 400, usedFor: "Fever, headache", location: "Bedroom drawer")
        add(.medical, "ORS sachets", "Stomach", qty: 2, unit: "sachets", lowAt: 3, expiresInDays: 200, usedFor: "Dehydration, loose motions")
        add(.medical, "Cough syrup", "Cold & allergy", qty: 1, unit: "bottle", expiresInDays: -10, usedFor: "Dry cough")
        add(.medical, "Band-aids", "First aid", qty: 18, unit: "strips", lowAt: 5, location: "First-aid box")
        add(.medical, "Antiseptic liquid", "First aid", qty: 1, unit: "bottle", expiresInDays: 20, location: "First-aid box")
        add(.home, "AA batteries", "Batteries & bulbs", qty: 4, unit: "cells", lowAt: 2, location: "Kitchen drawer")
        add(.home, "Dish soap", "Kitchen", qty: 1, unit: "bottle", lowAt: 1)
        add(.home, "Shampoo", "Toiletries", qty: 2, unit: "bottles", lowAt: 1, location: "Bathroom cabinet")
        add(.home, "Toothpaste", "Toiletries", qty: 3, unit: "tubes", lowAt: 1)
        add(.home, "Detergent", "Laundry", qty: 1, unit: "pack", lowAt: 1)
    }

    private static let baseWeight: [String: Double] = [
        "goblet-squat": 12, "db-bench-press": 10, "lat-pulldown": 30, "db-romanian-deadlift": 10,
        "leg-press": 60, "seated-cable-row": 30, "db-shoulder-press": 6, "glute-bridge": 10,
    ]
}
