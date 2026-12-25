import Foundation
import HealthKit

/// Hours asleep from Apple Health, only read and never kept: for the Sunday check-in.
@MainActor
enum SleepHealth {
    enum Access {
        /// Not on this device, or nothing to ask.
        case none
        case canAsk
        /// Health was asked. It never says whether it was allowed: without data there is just no line.
        case asked
    }

    private static let store = HKHealthStore()
    private static let type = HKCategoryType(.sleepAnalysis)
    private static var isTesting: Bool { ProcessInfo.processInfo.arguments.contains("-uiTesting") }

    static func access() async -> Access {
        if isTesting { return .asked }
        guard HKHealthStore.isHealthDataAvailable(),
              let status = try? await store.statusForAuthorizationRequest(toShare: [], read: [type]) else { return .none }
        switch status {
        case .shouldRequest: return .canAsk
        case .unnecessary: return .asked
        default: return .none
        }
    }

    static func ask() async {
        guard !isTesting else { return }
        try? await store.requestAuthorization(toShare: [], read: [type])
    }

    static func nights(from: Date, to: Date) async -> WeekLook.Nights? {
        if isTesting { return WeekSamples.nights(from: from, to: to) }
        guard await access() == .asked else { return nil }
        // The first night began the evening before.
        let predicate = HKQuery.predicateForSamples(withStart: from.addingTimeInterval(-12 * 3600), end: to)
        let asleep: [(start: Date, end: Date)] = await withCheckedContinuation { cont in
            store.execute(HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                let values = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
                cont.resume(returning: (samples ?? []).compactMap { s in
                    guard let c = s as? HKCategorySample, values.contains(c.value) else { return nil }
                    return (start: c.startDate, end: c.endDate)
                })
            })
        }
        let nights = SleepLogic.nights(asleep)
        return nights.isEmpty ? nil : nights
    }
}
