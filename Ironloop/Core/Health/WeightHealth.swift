import Foundation
import HealthKit
import SwiftData
import UIKit

/// Keeps weight in step with Apple Health, when turned on in Settings: weights logged in Body
/// go to Health, and weights other apps or a smart scale put in Health appear in Body. Only
/// the iPhone does this; the iPad gets them through iCloud.
@MainActor
enum WeightHealth {
    static let enabledKey = "health.syncWeight"
    private static let sentKey = "health.sentWeights"
    private static let seenKey = "health.seenWeights"
    private static let store = HKHealthStore()
    private static let type = HKQuantityType(.bodyMass)
    private static let kg = HKUnit.gramUnit(with: .kilo)
    private static var container: ModelContainer?
    private static var observers: [NSObjectProtocol] = []
    private static var pending: Task<Void, Never>?
    private static var running = false
    /// Something changed while a pass was running: one more goes after it.
    private static var again = false

    static var isOn: Bool {
        UserDefaults.standard.bool(forKey: enabledKey)
            && HKHealthStore.isHealthDataAvailable()
            && !Hardware.isPad
            && store.authorizationStatus(for: type) == .sharingAuthorized
    }

    /// Nil when allowed, otherwise what to tell the person.
    static func turnOn() async -> String? {
        guard HKHealthStore.isHealthDataAvailable() else { return "Apple Health isn't available on this device." }
        guard !Hardware.isPad else { return "Weight syncs with Health from your iPhone." }
        do {
            try await store.requestAuthorization(toShare: [type], read: [type])
        } catch {
            return "Apple Health isn't set up for this install yet."
        }
        guard store.authorizationStatus(for: type) == .sharingAuthorized else {
            return "Allow Ironloop to read and write Weight in the Health app: Sharing > Apps > Ironloop."
        }
        return nil
    }

    /// Runs after each save here, and on opening the app for weigh-ins made elsewhere.
    static func start(container: ModelContainer) {
        self.container = container
        guard observers.isEmpty, !ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return }
        observers = [ModelContext.didSave, UIApplication.didBecomeActiveNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { soon() }
            }
        }
    }

    private static func soon() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            _ = await sync()
        }
    }

    /// Both directions. Returns how many were added to Body and sent to Health.
    @discardableResult
    static func sync() async -> (added: Int, sent: Int) {
        guard !running else { again = true; return (0, 0) }
        guard isOn, let ctx = container?.mainContext else { return (0, 0) }
        running = true
        defer {
            running = false
            if again { again = false; soon() }
        }
        let defaults = UserDefaults.standard

        let found = await otherWeights()
        var seen = Set(defaults.stringArray(forKey: seenKey) ?? [])
        // Read Body after the wait above, so a weight logged meanwhile is counted.
        let new = BodyLogic.weightsToAdd(found, existing: facts(ctx), seen: seen)
        for w in new {
            let r = BodyReading(kind: .weight, value: w.kg, date: w.date)
            r.note = BodyLogic.healthNote
            ctx.insert(r)
        }
        if !new.isEmpty {
            do { try ctx.save() } catch { return (0, 0) }
        }
        seen.formUnion(found.map(\.id))
        defaults.set(seen.sorted(), forKey: seenKey)

        var sent = Set(defaults.stringArray(forKey: sentKey) ?? [])
        let plan = BodyLogic.weightsToSend(facts(ctx), sent: sent)
        var saved = 0
        for w in plan.save {
            if await write(w) {
                sent.insert(w.id)
                saved += 1
            }
        }
        for id in plan.remove {
            if await remove(id) { sent.remove(id) }
        }
        defaults.set(sent.sorted(), forKey: sentKey)
        return (new.count, saved)
    }

    private static func facts(_ ctx: ModelContext) -> [WeightFact] {
        let kind = BodyKind.weight.rawValue
        let all = (try? ctx.fetch(FetchDescriptor<BodyReading>(predicate: #Predicate { $0.kindRaw == kind }))) ?? []
        return all.map { WeightFact(id: $0.id.uuidString, date: $0.date, kg: $0.value, fromHealth: $0.note == BodyLogic.healthNote) }
    }

    /// The last year's weights in Health that Ironloop didn't write.
    private static func otherWeights() async -> [WeightFact] {
        let since = Calendar.current.date(byAdding: .year, value: -1, to: .now)
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: since, end: nil),
            NSCompoundPredicate(notPredicateWithSubpredicate: HKQuery.predicateForObjects(from: .default())),
        ])
        let unit = kg
        return await withCheckedContinuation { cont in
            store.execute(HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                cont.resume(returning: (samples ?? []).compactMap { s in
                    guard let q = s as? HKQuantitySample else { return nil }
                    return WeightFact(id: q.uuid.uuidString, date: q.startDate, kg: q.quantity.doubleValue(for: unit), fromHealth: true)
                })
            })
        }
    }

    private static func write(_ w: WeightFact) async -> Bool {
        let sample = HKQuantitySample(type: type, quantity: HKQuantity(unit: kg, doubleValue: w.kg), start: w.date, end: w.date,
                                      metadata: [HKMetadataKeySyncIdentifier: w.id, HKMetadataKeySyncVersion: 1,
                                                 HKMetadataKeyWasUserEntered: true])
        do { try await store.save(sample); return true } catch { return false }
    }

    private static func remove(_ id: String) async -> Bool {
        do {
            _ = try await store.deleteObjects(of: type, predicate: HKQuery.predicateForObjects(
                withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [id]))
            return true
        } catch { return false }
    }
}
