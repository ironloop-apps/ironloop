import CoreData
import Foundation
import SwiftData
import UIKit

/// iCloud sync between your devices. SwiftData mirrors the store to your private iCloud
/// database whenever the app is signed with an iCloud container; this watches that mirroring
/// so the app can react when another device's changes arrive.
@MainActor
final class CloudSync: ObservableObject {
    static let shared = CloudSync()

    @Published private(set) var lastSynced: Date? = UserDefaults.standard.object(forKey: "sync.last") as? Date
    @Published private(set) var lastError: String?

    private var observer: NSObjectProtocol?
    private var pending: Task<Void, Never>?
    private weak var container: ModelContainer?

    /// True when this install can sync: signed with iCloud and signed in to an iCloud account.
    ///
    /// Sync is live, although `project.yml` names no iCloud entitlement: builds here are unsigned,
    /// and the entitlement is added when the server signs the app. Don't take its absence from
    /// the project as "no sync".
    static var isAvailable: Bool { FileManager.default.ubiquityIdentityToken != nil }

    var status: String {
        guard Self.isAvailable else { return "Off" }
        return lastError == nil ? "On" : "Paused"
    }

    func start(_ container: ModelContainer) {
        guard observer == nil else { return }
        self.container = container
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main
        ) { note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event,
                  event.endDate != nil else { return }
            let type = event.type, ok = event.succeeded, message = event.error?.localizedDescription
            MainActor.assumeIsolated { CloudSync.shared.finished(type: type, succeeded: ok, error: message) }
        }
    }

    private func finished(type: NSPersistentCloudKitContainer.EventType, succeeded: Bool, error: String?) {
        guard type == .import || type == .export else { return }
        guard succeeded else {
            lastError = error
            return
        }
        lastError = nil
        lastSynced = .now
        UserDefaults.standard.set(lastSynced, forKey: "sync.last")
        guard type == .import else { return }
        // Imports come in bursts; settle once they stop.
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let container else { return }
            let context = container.mainContext
            // A new device waits for your plan to arrive before making the starter one.
            GymSeed.seedPlanIfNeeded(context)
            Reminders.refreshAll(context: context)
            WidgetSync.refresh()
            await DueCalendar.sync(context: context, ask: false)
        }
    }
}

/// Merges records that two devices made for the same thing. Runs after every sync and
/// whenever the app comes forward; it only ever removes true duplicates.
@MainActor
enum SyncTidy {
    static func run(context: ModelContext) {
        var removed = 0
        func drop<T: PersistentModel>(_ extras: [T]) {
            for e in extras { context.delete(e) }
            removed += extras.count
        }

        let templates = Dictionary(BeginnerProgram.days.map { ($0.id, (name: $0.title, exerciseIDs: $0.slots.map(\.exerciseID))) },
                                   uniquingKeysWith: { a, _ in a })
        let days = (try? context.fetch(FetchDescriptor<WorkoutDay>(sortBy: [SortDescriptor(\.order)]))) ?? []
        drop(SyncLogic.extras(days, key: { $0.id }) { day in
            SyncLogic.dayScore(name: day.name, exerciseIDs: day.sortedSlots.map(\.exerciseID), template: templates[day.id])
        })

        let lists = (try? context.fetch(FetchDescriptor<CaptureList>(sortBy: [SortDescriptor(\.order)]))) ?? []
        drop(SyncLogic.extras(lists, key: { $0.key }) { list in
            // A list you renamed wins over a fresh default.
            list.name == (CaptureBucket(rawValue: list.key)?.title ?? list.name) ? 0 : 1
        })

        let cards = (try? context.fetch(FetchDescriptor<EmergencyInfo>())) ?? []
        drop(SyncLogic.extras(cards, key: { _ in "card" }) { c in
            SyncLogic.filledCount([c.fullName, c.bloodGroup, c.allergies, c.conditions, c.doctor, c.insurance, c.notes],
                                  extra: c.contacts.count + c.extraFields.count)
        })

        let eating = (try? context.fetch(FetchDescriptor<MealProfile>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))) ?? []
        drop(SyncLogic.extras(eating, key: { _ in "profile" }) { p in
            SyncLogic.filledCount([p.diet, p.dislikes], extra: (p.kcalTarget == nil ? 0 : 1) + (p.proteinTarget == nil ? 0 : 1)
                + (p.people == 1 ? 0 : 1) + (p.planSlotsRaw.isEmpty ? 0 : 1))
        })

        let prefs = (try? context.fetch(FetchDescriptor<ExercisePreference>())) ?? []
        drop(SyncLogic.extras(prefs, key: { $0.exerciseID }) { _ in 0 })

        let since = Calendar.current.date(byAdding: .day, value: -14, to: .now) ?? .now
        let checks = (try? context.fetch(FetchDescriptor<HabitCheck>(predicate: #Predicate { $0.day >= since }))) ?? []
        drop(SyncLogic.extras(checks, key: { "\($0.habitID.uuidString)|\(Calendar.current.startOfDay(for: $0.day).timeIntervalSince1970)" }) { _ in 0 })

        let doses = (try? context.fetch(FetchDescriptor<DoseLog>(predicate: #Predicate { $0.scheduledFor >= since }))) ?? []
        drop(SyncLogic.extras(doses, key: { "\($0.medicationID.uuidString)|\($0.scheduledFor.timeIntervalSince1970)" }) { d in
            SyncLogic.doseScore(taken: d.takenAt != nil, skipped: d.skipped)
        })

        if removed > 0 { try? context.save() }
    }
}

/// What this one device does, as opposed to the data every device shares.
@MainActor
enum DeviceSettings {
    static let remindersKey = "device.reminders"

    /// Whether this device sends reminders and writes bill events to the calendar. On for an
    /// iPhone, off for an iPad, so alerts don't come twice.
    static var remindersHere: Bool {
        if let set = UserDefaults.standard.object(forKey: remindersKey) as? Bool { return set }
        return defaultRemindersHere
    }

    static var defaultRemindersHere: Bool { SyncLogic.defaultRemindersHere(isPad: Hardware.isPad) }
}

/// The real device, not how the app sees itself. The hardware model is right even for a
/// build that runs on the iPad in iPhone mode, where `userInterfaceIdiom` says `.phone`.
enum Hardware {
    static let isPad: Bool = {
        if let sim = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return sim.hasPrefix("iPad")
        }
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return machine.hasPrefix("iPad")
    }()

    static var deviceWord: String { SyncLogic.deviceWord(isPad: isPad) }
    static var appleDeviceWord: String { SyncLogic.appleDeviceWord(isPad: isPad) }
}
