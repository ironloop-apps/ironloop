import Foundation
import Observation
import SwiftData

/// Fills in calories and protein after a meal is saved, so logging never waits for the server.
/// Without a server, or offline, the meal simply stays without numbers.
@MainActor
@Observable
final class MealEstimator {
    static let shared = MealEstimator()

    private(set) var working: Set<UUID> = []
    private(set) var failed: [UUID: String] = [:]

    /// `adoptSlot`: move it to the meal you named ("dosa for breakfast") when you didn't pick one.
    func estimate(_ meal: Meal, context: ModelContext, adoptSlot: Bool = false) {
        Task { await run(meal, context: context, adoptSlot: adoptSlot) }
    }

    func run(_ meal: Meal, context: ModelContext, adoptSlot: Bool = false) async {
        let id = meal.id, text = meal.title
        let numbers = meal.nutrition, slot = meal.slot
        guard !working.contains(id), !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        working.insert(id)
        failed[id] = nil
        defer { working.remove(id) }
        do {
            let r = try await ServerAPI.readMeal(text: text)
            // Deleted, renamed or given numbers by hand while waiting: leave it alone.
            guard meal.modelContext != nil, !meal.isDeleted, meal.title == text, meal.nutrition == numbers else { return }
            guard !r.unreadable, !r.items.isEmpty else {
                failed[id] = "Couldn't work out the food from that."
                return
            }
            let read = MealActions.meal(from: r, slot: meal.slot, date: meal.date)
            meal.itemsData = read.itemsData
            meal.nutrition = read.nutrition
            meal.assumed = read.assumed
            if !r.title.isEmpty { meal.title = r.title }
            if adoptSlot, meal.slot == slot, let s = MealSlot(rawValue: r.slot), s != meal.slot {
                meal.date = MealLogic.time(slot: s, day: meal.date)
                meal.slot = s
            }
            try? context.save()
        } catch is CancellationError {
        } catch {
            failed[id] = error.localizedDescription
        }
    }
}
