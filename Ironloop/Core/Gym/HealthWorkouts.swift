import Foundation
import HealthKit
import SwiftData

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
            try await store.requestAuthorization(toShare: [HKObjectType.workoutType(), energyType],
                                                 read: [HKObjectType.workoutType(), weightType])
        } catch {
            // Most likely this install was signed without the Health capability.
            return "Apple Health isn't set up for this install yet."
        }
        guard store.authorizationStatus(for: .workoutType()) == .sharingAuthorized else {
            return "Allow Ironloop to write workouts in the Health app: Sharing > Apps > Ironloop."
        }
        return nil
    }

    private static let energyType = HKQuantityType(.activeEnergyBurned)
    private static let weightType = HKQuantityType(.bodyMass)

    struct Item {
        let id: UUID
        let title: String
        let start: Date
        let end: Date
        /// Body weight near the workout, from Body; Health's own weight is used when missing.
        var weightKg: Double?
    }

    /// Your weight from Body: the last reading on or before the day, else the first after it.
    static func weight(near date: Date, context: ModelContext) -> Double? {
        let kind = BodyKind.weight.rawValue
        let all = (try? context.fetch(FetchDescriptor<BodyReading>(predicate: #Predicate { $0.kindRaw == kind },
                                                                  sortBy: [SortDescriptor(\.date)]))) ?? []
        let cutoff = Calendar.current.startOfDay(for: date).addingTimeInterval(86400)
        return (all.last { $0.date < cutoff } ?? all.first)?.value
    }

    /// Saves one finished workout. Quietly does nothing when turned off; failures are dropped,
    /// since the workout itself is already safe in Ironloop.
    static func save(id: UUID, title: String, start: Date, end: Date, weightKg: Double?) {
        guard isOn else { return }
        Task { _ = await write(Item(id: id, title: title, start: start, end: end, weightKg: weightKg)) }
    }

    /// Takes a deleted workout (and the calories saved with it) out of Health. Quietly does
    /// nothing when turned off or when it was never saved there.
    static func remove(id: UUID) {
        guard isOn else { return }
        Task { await delete(id: id) }
    }

    /// Saves a workout again after its date or time changed: the old entry goes, the new one comes.
    static func replace(id: UUID, title: String, start: Date, end: Date, weightKg: Double?) {
        guard isOn else { return }
        Task {
            await delete(id: id)
            _ = await write(Item(id: id, title: title, start: start, end: end, weightKg: weightKg))
        }
    }

    private static func delete(id: UUID) async {
        let found: [HKWorkout] = await withCheckedContinuation { cont in
            let query = HKSampleQuery(sampleType: .workoutType(),
                                      predicate: HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [id.uuidString]),
                                      limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                cont.resume(returning: (samples ?? []).compactMap { $0 as? HKWorkout })
            }
            store.execute(query)
        }
        for workout in found {
            // The calories saved with it go first, then the workout itself.
            _ = try? await store.deleteObjects(of: energyType, predicate: HKQuery.predicateForObjects(from: workout))
            try? await store.delete(workout)
        }
    }

    /// The latest weight in Health, for when Body has none.
    private static func healthWeight() async -> Double? {
        await withCheckedContinuation { cont in
            let query = HKSampleQuery(sampleType: weightType, predicate: nil, limit: 1,
                                      sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]) { _, samples, _ in
                cont.resume(returning: (samples?.first as? HKQuantitySample)?.quantity.doubleValue(for: .gramUnit(with: .kilo)))
            }
            store.execute(query)
        }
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
        var weight = item.weightKg
        if weight == nil { weight = await healthWeight() }
        let kcal = StrengthCalories.active(minutes: item.end.timeIntervalSince(item.start) / 60, weightKg: weight)
        do {
            try await builder.beginCollection(at: item.start)
            if let kcal, store.authorizationStatus(for: energyType) == .sharingAuthorized {
                // Estimated, so it fills the Move ring without claiming to be measured.
                try await builder.addSamples([HKQuantitySample(type: energyType, quantity: HKQuantity(unit: .kilocalorie(), doubleValue: kcal),
                                                               start: item.start, end: item.end)])
            }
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
