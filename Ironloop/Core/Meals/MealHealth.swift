import Foundation
import HealthKit
import SwiftData

/// Saves eaten meals to Apple Health as food entries (calories, protein, carbs, fat), when
/// turned on in Settings. Runs after every save: a new or edited meal is written again under
/// the same sync id, so Health replaces it; a deleted or un-ticked meal is removed. Only the
/// iPhone writes, so meals synced to the iPad over iCloud aren't added twice.
@MainActor
enum MealHealth {
    static let enabledKey = "health.saveMeals"
    private static let sentKey = "health.sentMeals"
    private static let store = HKHealthStore()
    private static var container: ModelContainer?
    private static var observer: NSObjectProtocol?
    private static var pending: Task<Void, Never>?
    private static var running = false
    /// Something changed while a pass was running: one more goes after it.
    private static var again = false

    private static let types: [(Nutrient, HKQuantityType, HKUnit)] = [
        (.kcal, HKQuantityType(.dietaryEnergyConsumed), .kilocalorie()),
        (.protein, HKQuantityType(.dietaryProtein), .gram()),
        (.carbs, HKQuantityType(.dietaryCarbohydrates), .gram()),
        (.fat, HKQuantityType(.dietaryFatTotal), .gram()),
    ]
    private static let foodType = HKCorrelationType(.food)

    static var isOn: Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
            && HKHealthStore.isHealthDataAvailable()
            && !Hardware.isPad
            && store.authorizationStatus(for: HKQuantityType(.dietaryEnergyConsumed)) == .sharingAuthorized
    }

    /// Nil when allowed, otherwise what to tell the person.
    static func turnOn() async -> String? {
        guard HKHealthStore.isHealthDataAvailable() else { return "Apple Health isn't available on this device." }
        guard !Hardware.isPad else { return "Meals are saved to Health from your iPhone." }
        do {
            try await store.requestAuthorization(toShare: Set(types.map(\.1)), read: [])
        } catch {
            return "Apple Health isn't set up for this install yet."
        }
        guard store.authorizationStatus(for: HKQuantityType(.dietaryEnergyConsumed)) == .sharingAuthorized else {
            return "Allow Ironloop to write Dietary Energy in the Health app: Sharing > Apps > Ironloop."
        }
        return nil
    }

    static func start(container: ModelContainer) {
        self.container = container
        guard observer == nil, !ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return }
        observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { soon() }
        }
        soon()
    }

    /// Syncs shortly, so a burst of saves (an estimate arriving, say) makes one pass.
    static func soon() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            _ = await sync()
        }
    }

    /// Brings Health in line with your meals. Returns how many were saved.
    @discardableResult
    static func sync() async -> Int {
        guard !running else { again = true; return 0 }
        guard isOn, let ctx = container?.mainContext else { return 0 }
        running = true
        defer {
            running = false
            if again { again = false; soon() }
        }
        let meals = (try? ctx.fetch(FetchDescriptor<Meal>())) ?? []
        var sent = UserDefaults.standard.dictionary(forKey: sentKey) as? [String: String] ?? [:]
        let plan = MealLogic.healthPlan(meals.map(\.facts), sent: sent)
        var saved = 0
        for m in plan.save {
            if await write(m) {
                sent[m.id.uuidString] = MealLogic.healthFingerprint(m)
                saved += 1
            }
        }
        for id in plan.remove {
            if await remove(id) { sent[id] = nil }
        }
        UserDefaults.standard.set(sent, forKey: sentKey)
        return saved
    }

    /// One food entry holding the meal's numbers. A newer sync version replaces the old one.
    private static func write(_ m: MealFacts) async -> Bool {
        let id = m.id.uuidString
        let version = Int(Date().timeIntervalSince1970 * 1000)
        var samples = Set<HKSample>()
        for (n, type, unit) in types {
            guard let v = n.of(m.nutrition), v >= 0 else { continue }
            samples.insert(HKQuantitySample(type: type, quantity: HKQuantity(unit: unit, doubleValue: v),
                                            start: m.date, end: m.date,
                                            metadata: [HKMetadataKeySyncIdentifier: "\(id).\(n.rawValue)",
                                                       HKMetadataKeySyncVersion: version,
                                                       HKMetadataKeyFoodType: m.title]))
        }
        guard !samples.isEmpty else { return false }
        // Numbers the meal no longer has (protein cleared, say) must not linger from last time.
        for (n, type, _) in types where n.of(m.nutrition) == nil {
            _ = try? await store.deleteObjects(of: type, predicate: HKQuery.predicateForObjects(
                withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: ["\(id).\(n.rawValue)"]))
        }
        let food = HKCorrelation(type: foodType, start: m.date, end: m.date, objects: samples,
                                 metadata: [HKMetadataKeySyncIdentifier: id,
                                            HKMetadataKeySyncVersion: version,
                                            HKMetadataKeyExternalUUID: id,
                                            HKMetadataKeyFoodType: m.title])
        do { try await store.save(food); return true } catch { return false }
    }

    /// Takes a meal's entry and its numbers out of Health.
    private static func remove(_ id: String) async -> Bool {
        var ok = true
        for (n, type, _) in types {
            do {
                _ = try await store.deleteObjects(of: type, predicate: HKQuery.predicateForObjects(
                    withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: ["\(id).\(n.rawValue)"]))
            } catch { ok = false }
        }
        _ = try? await store.deleteObjects(of: foodType, predicate: HKQuery.predicateForObjects(
            withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [id]))
        return ok
    }
}
