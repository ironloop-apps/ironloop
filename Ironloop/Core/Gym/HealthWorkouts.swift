import Foundation
import HealthKit

/// Saves finished gym workouts to Apple Health as strength training, when turned on in
/// Settings. Only the device that finishes a workout saves it, so synced devices don't
/// add it twice.
@MainActor
enum HealthWorkouts {
    static let enabledKey = "health.saveWorkouts"
    private static let store = HKHealthStore()

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    static var isOn: Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
            && isAvailable
            && store.authorizationStatus(for: .workoutType()) == .sharingAuthorized
    }

    /// Asks for permission to save workouts, and to read back the ones Ironloop saved (so
    /// earlier workouts are never added twice). Nil when allowed, otherwise what to tell the person.
    static func turnOn() async -> String? {
        guard isAvailable else { return "Apple Health isn't available on this device." }
        do {
            try await store.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [HKObjectType.workoutType()])
        } catch {
            // Most likely this install was signed without the Health capability.
            return "Apple Health isn't set up for this install yet."
        }
        guard store.authorizationStatus(for: .workoutType()) == .sharingAuthorized else {
            return "Allow Ironloop to write workouts in the Health app: Sharing > Apps > Ironloop."
        }
        return nil
    }

    struct Item {
        let id: UUID
        let title: String
        let start: Date
        let end: Date
    }

    /// Saves one finished workout. Quietly does nothing when turned off; failures are dropped,
    /// since the workout itself is already safe in Ironloop.
    static func save(id: UUID, title: String, start: Date, end: Date) {
        guard isOn else { return }
        Task { _ = await write(Item(id: id, title: title, start: start, end: end)) }
    }

    /// Adds earlier workouts that aren't in Health yet. Returns how many were added.
    static func addEarlier(_ items: [Item]) async -> Int {
        guard isOn else { return 0 }
        let already = await savedIDs()
        var added = 0
        for item in items where !already.contains(item.id.uuidString) {
            if await write(item) { added += 1 }
        }
        return added
    }

    /// Ironloop workouts already in Health, by the id stored with each.
    private static func savedIDs() async -> Set<String> {
        await withCheckedContinuation { cont in
            let query = HKSampleQuery(sampleType: .workoutType(), predicate: HKQuery.predicateForObjects(from: .default()),
                                      limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                let ids = (samples ?? []).compactMap { $0.metadata?[HKMetadataKeyExternalUUID] as? String }
                cont.resume(returning: Set(ids))
            }
            store.execute(query)
        }
    }

    private static func write(_ item: Item) async -> Bool {
        guard item.end > item.start else { return false }
        let config = HKWorkoutConfiguration()
        config.activityType = .traditionalStrengthTraining
        config.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: config, device: .local())
        do {
            try await builder.beginCollection(at: item.start)
            try await builder.addMetadata([
                HKMetadataKeyExternalUUID: item.id.uuidString,
                // Health keeps one copy per sync id, so the same workout saved from the
                // iPhone and the iPad, or twice, stays one workout.
                HKMetadataKeySyncIdentifier: item.id.uuidString,
                HKMetadataKeySyncVersion: 1,
                HKMetadataKeyWorkoutBrandName: item.title,
                HKMetadataKeyIndoorWorkout: true,
            ])
            try await builder.endCollection(at: item.end)
            _ = try await builder.finishWorkout()
            return true
        } catch {
            builder.discardWorkout()
            return false
        }
    }
}
