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
        try? context.save()
    }

    private static let baseWeight: [String: Double] = [
        "goblet-squat": 12, "db-bench-press": 10, "lat-pulldown": 30, "db-romanian-deadlift": 10,
        "leg-press": 60, "seated-cable-row": 30, "db-shoulder-press": 6, "glute-bridge": 10,
    ]
}
