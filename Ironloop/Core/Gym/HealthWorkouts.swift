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

    /// Asks for permission to save workouts. Nil when allowed, otherwise what to tell the person.
    static func turnOn() async -> String? {
        guard isAvailable else { return "Apple Health isn't available on this device." }
        do {
            try await store.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [])
        } catch {
            // Most likely this install was signed without the Health capability.
            return "Apple Health isn't set up for this install yet."
        }
        guard store.authorizationStatus(for: .workoutType()) == .sharingAuthorized else {
            return "Allow Ironloop to write workouts in the Health app: Sharing > Apps > Ironloop."
        }
        return nil
    }

    /// Saves one workout. Quietly does nothing when turned off; failures are dropped, since
    /// the workout itself is already safe in Ironloop.
    static func save(id: UUID, title: String, start: Date, end: Date) {
        guard isOn, end > start else { return }
        Task {
            let config = HKWorkoutConfiguration()
            config.activityType = .traditionalStrengthTraining
            config.locationType = .indoor
            let builder = HKWorkoutBuilder(healthStore: store, configuration: config, device: .local())
            do {
                try await builder.beginCollection(at: start)
                try await builder.addMetadata([
                    HKMetadataKeyExternalUUID: id.uuidString,
                    HKMetadataKeyWorkoutBrandName: title,
                    HKMetadataKeyIndoorWorkout: true,
                ])
                try await builder.endCollection(at: end)
                _ = try await builder.finishWorkout()
            } catch {
                builder.discardWorkout()
            }
        }
    }
}
