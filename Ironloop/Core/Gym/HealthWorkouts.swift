import Foundation
import HealthKit
import SwiftData

/// Saves finished gym workouts to Apple Health, when turned on in Settings: the lifting as
/// strength training, and each go on a cardio machine as its own walk, run, ride or row. Only the device that finishes a workout saves it, so synced devices don't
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
            try await store.requestAuthorization(toShare: shareTypes, read: readTypes)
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

    private static var shareTypes: Set<HKSampleType> {
        let distances: [HKSampleType] = WorkoutSplit.Kind.allCases.compactMap { distanceType($0) }
        return Set(distances + [HKObjectType.workoutType(), energyType])
    }
    private static let readTypes: Set<HKObjectType> = [HKObjectType.workoutType(), weightType]

    /// Where a machine's distance counts in Health. Health has none for the elliptical, and none
    /// for rowing before iOS 18; those workouts go in without it.
    private static func distanceType(_ kind: WorkoutSplit.Kind) -> HKQuantityType? {
        switch kind {
        case .walking, .running: return HKQuantityType(.distanceWalkingRunning)
        case .cycling: return HKQuantityType(.distanceCycling)
        case .rowing:
            if #available(iOS 18.0, *) { return HKQuantityType(.distanceRowing) }
            return nil
        case .elliptical, .strength: return nil
        }
    }

    private static func activity(_ kind: WorkoutSplit.Kind) -> HKWorkoutActivityType {
        switch kind {
        case .strength: .traditionalStrengthTraining
        case .walking: .walking
        case .running: .running
        case .cycling: .cycling
        case .rowing: .rowing
        case .elliptical: .elliptical
        }
    }

    /// One gym visit as Health should have it.
    struct Item: Equatable {
        let id: UUID
        let title: String
        let parts: [WorkoutSplit.Part]
        /// Body weight near the workout, from Body; Health's own weight is used when missing.
        var weightKg: Double?

        /// Health keeps one copy per sync id, so the same workout saved from the iPhone and the
        /// iPad, or twice, stays one workout.
        func syncID(_ part: WorkoutSplit.Part) -> String { part.key.isEmpty ? id.uuidString : "\(id.uuidString)/\(part.key)" }
    }

    /// What a finished workout looks like in Health; nil when nothing in it is ticked off.
    static func item(for session: WorkoutSession, days: [ProgramDay], context: ModelContext) -> Item? {
        guard let end = session.finishedAt else { return nil }
        let sets = session.sets.filter(\.done).map { set -> WorkoutSplit.SetInfo in
            let exercise = ExerciseLibrary.exercise(set.exerciseID)
            let machine = exercise.flatMap(CardioMachine.of)
            return .init(id: set.id.uuidString, name: exercise?.name ?? "Cardio", machine: machine,
                         minutes: machine == nil ? 0 : Double(set.reps), km: set.distanceKm, incline: set.incline, at: set.loggedAt,
                         namedRun: exercise.map { $0.name.localizedCaseInsensitiveContains("run") || $0.name.localizedCaseInsensitiveContains("jog") } ?? false)
        }
        let parts = WorkoutSplit.parts(start: session.startedAt, end: end, sets: sets)
        guard !parts.isEmpty else { return nil }
        return Item(id: session.id, title: WorkoutView.title(of: session, days: days), parts: parts,
                    weightKg: weight(near: session.startedAt, context: context))
    }

    /// Your weight from Body: the last reading on or before the day, else the first after it.
    static func weight(near date: Date, context: ModelContext) -> Double? {
        let kind = BodyKind.weight.rawValue
        let all = (try? context.fetch(FetchDescriptor<BodyReading>(predicate: #Predicate { $0.kindRaw == kind },
                                                                  sortBy: [SortDescriptor(\.date)]))) ?? []
        let cutoff = Calendar.current.startOfDay(for: date).addingTimeInterval(86400)
        return (all.last { $0.date < cutoff } ?? all.first)?.value
    }

    /// Changes to Health happen one after the other, so a quick second edit can't cross the first.
    private static var last: Task<Void, Never>?
    private static func inTurn(_ work: @escaping @MainActor () async -> Void) {
        let before = last
        // Finish, then lock the phone: it still gets saved.
        let hold = BackgroundHold("Apple Health")
        last = Task {
            await before?.value
            await work()
            hold.end()
        }
    }

    /// Saves one finished workout. Quietly does nothing when turned off; failures are dropped,
    /// since the workout itself is already safe in Ironloop.
    static func save(_ item: Item) {
        guard isOn else { return }
        inTurn {
            await askForDistance(item)
            _ = await write(item)
        }
    }

    /// Takes a deleted workout (and what was saved with it) out of Health. Quietly does
    /// nothing when turned off or when it was never saved there.
    static func remove(id: UUID) {
        guard isOn else { return }
        inTurn { await delete(id: id) }
    }

    /// Saves a workout again after it changed: the old entries go, the new ones come.
    static func replace(_ item: Item) {
        guard isOn else { return }
        inTurn {
            await askForDistance(item)
            await delete(id: item.id)
            _ = await write(item)
        }
    }

    /// Saving to Health may have been allowed before Ironloop knew distances. Health asks about
    /// those the first time there is one to save; if the answer is no, the workout goes in without.
    private static func askForDistance(_ item: Item) async {
        let types = item.parts.filter { $0.km != nil }.compactMap { distanceType($0.kind) }
        guard types.contains(where: { store.authorizationStatus(for: $0) == .notDetermined }) else { return }
        try? await store.requestAuthorization(toShare: shareTypes, read: readTypes)
    }

    private static func delete(id: UUID) async {
        for workout in await saved(HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [id.uuidString])) {
            // What was saved with it goes first, then the workout itself.
            let mine = HKQuery.predicateForObjects(from: workout)
            let types = Set(WorkoutSplit.Kind.allCases.compactMap { distanceType($0) } + [energyType])
            for type in types where store.authorizationStatus(for: type) == .sharingAuthorized {
                _ = try? await store.deleteObjects(of: type, predicate: mine)
            }
            try? await store.delete(workout)
        }
    }

    private static func saved(_ predicate: NSPredicate) async -> [HKWorkout] {
        await withCheckedContinuation { cont in
            let query = HKSampleQuery(sampleType: .workoutType(), predicate: predicate,
                                      limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                cont.resume(returning: (samples ?? []).compactMap { $0 as? HKWorkout })
            }
            store.execute(query)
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

    /// Adds earlier workouts that aren't in Health yet, and splits the ones that went in as one
    /// strength workout with their cardio inside. Returns how many workouts were added or split.
    static func addEarlier(_ items: [Item]) async -> Int {
        guard isOn else { return 0 }
        // Ironloop workouts already in Health: the sync ids saved for each visit.
        var already: [String: Set<String>] = [:]
        for workout in await saved(HKQuery.predicateForObjects(from: .default())) {
            guard let visit = workout.metadata?[HKMetadataKeyExternalUUID] as? String else { continue }
            already[visit, default: []].insert(workout.metadata?[HKMetadataKeySyncIdentifier] as? String ?? visit)
        }
        var changed = 0
        for item in items {
            if let there = already[item.id.uuidString] {
                guard there != Set(item.parts.map(item.syncID)) else { continue }
                await delete(id: item.id)
            }
            if await write(item) { changed += 1 }
        }
        return changed
    }

    /// Saves every part; true when all went in.
    private static func write(_ item: Item) async -> Bool {
        var weight = item.weightKg
        if weight == nil { weight = await healthWeight() }
        var ok = !item.parts.isEmpty
        for part in item.parts where !(await write(part, of: item, weightKg: weight)) { ok = false }
        return ok
    }

    private static func write(_ part: WorkoutSplit.Part, of item: Item, weightKg: Double?) async -> Bool {
        guard part.end > part.start else { return false }
        let config = HKWorkoutConfiguration()
        config.activityType = activity(part.kind)
        config.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: config, device: .local())
        let kcal = part.kind == .strength ? StrengthCalories.active(minutes: part.minutes, weightKg: weightKg)
            : CardioCalories.active(part, weightKg: weightKg)
        var samples: [HKQuantitySample] = []
        if let kcal, kcal > 0, store.authorizationStatus(for: energyType) == .sharingAuthorized {
            // Estimated, so it fills the Move ring without claiming to be measured.
            samples.append(HKQuantitySample(type: energyType, quantity: HKQuantity(unit: .kilocalorie(), doubleValue: kcal),
                                            start: part.start, end: part.end))
        }
        if let km = part.km, let type = distanceType(part.kind), store.authorizationStatus(for: type) == .sharingAuthorized {
            samples.append(HKQuantitySample(type: type, quantity: HKQuantity(unit: .meterUnit(with: .kilo), doubleValue: km),
                                            start: part.start, end: part.end))
        }
        do {
            try await builder.beginCollection(at: part.start)
            if !samples.isEmpty { try await builder.addSamples(samples) }
            try await builder.addMetadata([
                // The visit, shared by all its parts.
                HKMetadataKeyExternalUUID: item.id.uuidString,
                HKMetadataKeySyncIdentifier: item.syncID(part),
                // 1 was the whole visit as one strength workout.
                HKMetadataKeySyncVersion: 2,
                HKMetadataKeyWorkoutBrandName: part.name ?? item.title,
                HKMetadataKeyIndoorWorkout: true,
            ])
            try await builder.endCollection(at: part.end)
            _ = try await builder.finishWorkout()
            return true
        } catch {
            builder.discardWorkout()
            return false
        }
    }
}
