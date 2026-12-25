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
    private var mirrors = false
    private var imported = false

    /// Whether this device has what the others changed: iCloud's changes came in since you last left
    /// the app. What the app changes by itself waits for that. The last device to save a record
    /// wins all of it, so a day-old copy would take back what you did elsewhere.
    static var caughtUp: Bool { !shared.mirrors || shared.imported }

    /// The app went to the background: by the time it comes back, other devices may have changed things.
    func left() { imported = false }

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

    /// `mirrors`: false when iCloud is off or couldn't open the store. Nothing comes in then.
    func start(_ container: ModelContainer, mirrors: Bool) {
        guard observer == nil else { return }
        self.mirrors = mirrors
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
        imported = true
        // Imports come in bursts; settle once they stop.
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let container else { return }
            let context = container.mainContext
            // A new device waits for your plan to arrive before making the starter one.
            GymSeed.seedPlanIfNeeded(context)
            CaptureLists.seedIfNeeded(context)
            SyncTidy.sameRecords(context: context)
            Reminders.refreshAll(context: context)
            WidgetSync.refresh()
            await DueCalendar.sync(context: context, ask: false)
        }
    }
}

/// Merges records that two devices made for the same thing. Runs after every sync and
/// whenever the app comes forward; it only ever removes true duplicates. On the iPhone only,
/// see `SyncLogic.tidiesHere`.
@MainActor
enum SyncTidy {
    static func run(context: ModelContext) {
        // On every device, unlike the rest: it removes only what was undone, and before copies are compared.
        DoseSync.settle(context: context, imported: false)
        HabitSync.settle(context: context)
        guard SyncLogic.tidiesHere(isPad: Hardware.isPad) else { return }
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
            guard let b = CaptureBucket(rawValue: list.key) else { return 0 }
            return SyncLogic.listScore(renamed: list.name != b.title, newSymbol: list.symbol != b.symbol,
                                       moved: list.order != CaptureBucket.allCases.firstIndex(of: b))
        })

        let cards = (try? context.fetch(FetchDescriptor<EmergencyInfo>())) ?? []
        // What either says is kept: an allergy written on the other card must not go with it.
        if CloudSync.caughtUp, cards.count > 1, let card = EmergencyInfo.merged(cards), let keep = EmergencyInfo.fullest(cards) {
            keep.card = card
            drop(cards.filter { $0 !== keep })
        }

        let eating = (try? context.fetch(FetchDescriptor<MealProfile>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))) ?? []
        let otherEating = !CloudSync.caughtUp ? [] : SyncLogic.extras(eating, key: { _ in "profile" }) { p in
            SyncLogic.filledCount([p.diet, p.dislikes], extra: (p.kcalTarget == nil ? 0 : 1) + (p.proteinTarget == nil ? 0 : 1)
                + (p.people == 1 ? 0 : 1) + (p.planSlotsRaw.isEmpty ? 0 : 1))
        }
        if let profile = eating.first(where: { p in !otherEating.contains { $0 === p } }) { otherEating.forEach(profile.absorb) }
        drop(otherEating)

        let prefs = (try? context.fetch(FetchDescriptor<ExercisePreference>())) ?? []
        drop(SyncLogic.extras(prefs, key: { $0.exerciseID }) { _ in 0 })

        let since = Calendar.current.date(byAdding: .day, value: -14, to: .now) ?? .now
        // The latest stays: an untick from between two, still on its way, must not cover the one that is left.
        let checks = ((try? context.fetch(FetchDescriptor<HabitCheck>(predicate: #Predicate { $0.day >= since }))) ?? [])
            .sorted { ($0.tickedAt ?? .distantPast) > ($1.tickedAt ?? .distantPast) }
        drop(SyncLogic.extras(checks, key: { "\($0.habitID.uuidString)|\(Calendar.current.startOfDay(for: $0.day).timeIntervalSince1970)" }) { _ in 0 })

        removed += DoseSync.oneCopy(since: since, context: context)

        if removed > 0 { try? context.save() }
    }

    /// The very same record twice. A backup made before iCloud was on has no memory of what is in
    /// iCloud, so once restored everything in it is sent up again, beside what was there. The first
    /// one stays: on the restored phone that is what was restored. Runs after changes arrive.
    static func sameRecords(context: ModelContext) {
        DoseSync.settle(context: context, imported: true)
        HabitSync.settle(context: context)
        guard SyncLogic.tidiesHere(isPad: Hardware.isPad) else { return }
        var removed = 0
        func tidy<T: PersistentModel, K: Hashable>(_ type: T.Type, _ id: (T) -> K, score: (T) -> Int = { _ in 0 }) {
            let extras = SyncLogic.extras((try? context.fetch(FetchDescriptor<T>())) ?? [], key: { id($0) }, score: { score($0) })
            for e in extras { context.delete(e) }
            removed += extras.count
        }
        tidy(Medication.self, { $0.id })
        tidy(DoseLog.self, { $0.id }, score: { SyncLogic.doseScore(taken: $0.takenAt != nil, skipped: $0.skipped) })
        tidy(DoseUndo.self, { $0.id })
        tidy(CabinetItem.self, { $0.id })
        tidy(DueItem.self, { $0.id })
        tidy(Habit.self, { $0.id })
        tidy(HabitCheck.self, { $0.id })
        tidy(HabitUndo.self, { $0.id })
        tidy(Countdown.self, { $0.id })
        tidy(Goal.self, { $0.id })
        tidy(CaptureItem.self, { $0.id })
        tidy(CustomExercise.self, { $0.id })
        tidy(LabReport.self, { $0.id })
        tidy(LabResult.self, { $0.id })
        tidy(BodyReading.self, { $0.id })
        tidy(Recipe.self, { $0.id })
        tidy(Meal.self, { $0.id })
        // Its sets go with it. Not while one is open: the screen can't show a deleted one.
        if StaleWorkout.onScreen == nil {
            tidy(WorkoutSession.self, { $0.id }, score: { $0.sets.filter(\.done).count })
        }
        if removed > 0 { try? context.save() }
    }
}

extension ModelContext {
    /// The record a form is about, as it is now. Nil when another device deleted it while the form
    /// was open: writing to it would lose what was typed.
    @MainActor
    func still<T: PersistentModel>(_ item: T?) -> T? {
        guard let item, item.modelContext != nil, !item.isDeleted else { return nil }
        let id = item.persistentModelID
        guard let all = try? fetch(FetchDescriptor<T>()) else { return item }
        return all.first { $0.persistentModelID == id }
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
