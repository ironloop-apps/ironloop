import Foundation
import Observation
import SwiftData

/// Fills in calories and protein after a meal is saved, so logging never waits for the server.
/// Without a server the meal simply stays without numbers. Offline, or when the app is closed
/// before the answer comes, it is asked again the next time the app opens.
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

    /// For a meal had again: the numbers come along, unless the first one never got any.
    func fillIn(_ meal: Meal, context: ModelContext) {
        guard ServerConfig.isConfigured, meal.nutrition == MealNutrition() else { return }
        estimate(meal, context: context)
    }

    /// Returns what went wrong on the way to the server, if anything.
    @discardableResult
    func run(_ meal: Meal, context: ModelContext, adoptSlot: Bool = false, notify: Bool = true, persist: Bool = true) async -> Error? {
        let id = meal.id, text = meal.title
        let numbers = meal.nutrition, slot = meal.slot, date = meal.date
        guard !working.contains(id), !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        working.insert(id)
        failed[id] = nil
        // Remembered until there is an answer. One that has numbers already only asked to be redone.
        if ServerConfig.isConfigured, numbers == MealNutrition() { remember(meal, adoptSlot: adoptSlot) }
        defer { working.remove(id) }
        do {
            let r = try await ServerAPI.readMeal(text: text, notify: notify, persist: persist)
            // Deleted or given numbers by hand while waiting: leave it alone.
            guard meal.modelContext != nil, !meal.isDeleted, meal.nutrition == numbers else {
                forget(id)
                return nil
            }
            // Renamed meanwhile: these are the old food's numbers. The new name is asked next time.
            guard meal.title == text else { return nil }
            forget(id)
            guard !r.unreadable, !r.items.isEmpty else {
                failed[id] = "Couldn't work out the food from that."
                return nil
            }
            let read = MealActions.meal(from: r, slot: meal.slot, date: meal.date)
            meal.itemsData = read.itemsData
            meal.nutrition = read.nutrition
            meal.assumed = read.assumed
            if !r.title.isEmpty { meal.title = r.title }
            if adoptSlot, MealLogic.mayMove(slot: meal.slot, date: meal.date, loggedSlot: slot, loggedDate: date),
               let s = MealSlot(rawValue: r.slot), s != meal.slot {
                meal.date = MealLogic.adoptedTime(slot: s, date: meal.date, created: meal.createdAt)
                meal.slot = s
            }
            try? context.save()
            return nil
        } catch is CancellationError {
            return CancellationError()
        } catch {
            failed[id] = error.localizedDescription
            return error
        }
    }

    // MARK: Waiting for an answer

    private struct Waiting: Codable {
        var adoptSlot: Bool
        var since: Date
        /// Answers from the server that were no use.
        var tries: Int?
        /// Where it was logged: changed since then, it is yours to place.
        var slot: MealSlot?
        var date: Date?
    }

    private static let key = "meals.waiting"
    /// After this long, "Estimate" on the meal is still there.
    private static let keep: TimeInterval = 3 * 86400

    private var waiting: [String: Waiting] {
        get { UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: Waiting].self, from: $0) } ?? [:] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: Self.key) }
    }

    private func remember(_ meal: Meal, adoptSlot: Bool) {
        // Asked again: the first time counts, for all of it.
        guard waiting[meal.id.uuidString] == nil else { return }
        waiting[meal.id.uuidString] = Waiting(adoptSlot: adoptSlot, since: .now, slot: meal.slot, date: meal.date)
    }

    private func forget(_ id: UUID) { waiting[id.uuidString] = nil }

    /// Asks again for meals that never got their answer. Runs when the app comes to the front.
    func retryWaiting(context: ModelContext) async {
        guard ServerConfig.isConfigured else { return }
        var busy = 0
        for (key, entry) in waiting.sorted(by: { $0.value.since < $1.value.since }).prefix(10) {
            guard let id = UUID(uuidString: key), Date.now.timeIntervalSince(entry.since) < Self.keep,
                  let meal = (try? context.fetch(FetchDescriptor<Meal>(predicate: #Predicate { $0.id == id })))?.first,
                  meal.nutrition == MealNutrition() else {
                waiting[key] = nil
                continue
            }
            guard !working.contains(id) else { continue }
            let adopt = entry.adoptSlot
                && MealLogic.mayMove(slot: meal.slot, date: meal.date, loggedSlot: entry.slot, loggedDate: entry.date)
            guard let problem = await run(meal, context: context, adoptSlot: adopt, notify: false, persist: false) else { continue }
            switch problem as? ServerAPI.Failure {
            case .busy?:
                // One slow meal doesn't hold up the others; a busy server does.
                busy += 1
                if busy == 2 { return }
            case .oddAnswer?, .pageUnreadable?:
                // This one's own trouble: three times is enough, "Estimate" on the meal is still there.
                let tries = (waiting[key]?.tries ?? 0) + 1
                if tries >= 3 { waiting[key] = nil } else { waiting[key]?.tries = tries }
            default: return // no server just now: they all wait
            }
        }
    }
}
