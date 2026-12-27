import CoreData
import Foundation
import Network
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
    private let network = NWPathMonitor()
    private var watch = ImportWatch()
    /// Waits for iCloud to stay silent, see `ImportWatch.quiet`.
    private var silence: Task<Void, Never>?
    /// What waited has been done since the app came to the front.
    private var released = false

    /// Whether this device has what the others changed, see `ImportWatch`.
    static var caughtUp: Bool { shared.watch.caughtUp(.now) }

    /// Whether other devices get what is written here.
    static var mirrors: Bool { shared.watch.mirrors }

    /// Since when the app is in front. What is newer was written here just now.
    static var inFront: Date? { shared.watch.inFront }

    /// Before anything is refreshed: other devices may have changed things while it was away.
    func cameToFront() {
        guard watch.inFront == nil else { return }
        watch.cameToFront(.now)
        released = false
        guard watch.mirrors else { return }
        silence = Task { [weak self] in
            while let self, !self.released {
                try? await Task.sleep(for: .seconds(ImportWatch.quiet / 4))
                guard !Task.isCancelled else { return }
                if !self.released, Self.caughtUp { self.settle() }
            }
        }
    }

    func left() {
        watch.left()
        silence?.cancel()
        silence = nil
    }

    /// Everything that follows from what the other devices changed.
    private func settle() {
        guard let context = container?.mainContext else { return }
        SyncTidy.sameRecords(context: context)
        Reminders.refreshAll(context: context)
        WidgetSync.refresh()
        guard watch.inFront != nil, Self.caughtUp, !released else { return }
        released = true
        Task { await CaptureSorter.run(context: context) }
    }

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

    /// `mirrors`: see `ImportWatch`.
    func start(_ container: ModelContainer, mirrors: Bool) {
        guard observer == nil else { return }
        watch.mirrors = mirrors
        self.container = container
        network.pathUpdateHandler = { path in
            let up = path.status == .satisfied
            MainActor.assumeIsolated { CloudSync.shared.watch.network(up: up, .now) }
        }
        network.start(queue: .main)
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main
        ) { note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event else { return }
            guard event.endDate != nil else {
                if event.type == .import { MainActor.assumeIsolated { CloudSync.shared.watch.importStarted() } }
                return
            }
            let type = event.type, ok = event.succeeded, message = event.error?.localizedDescription
            MainActor.assumeIsolated { CloudSync.shared.finished(type: type, succeeded: ok, error: message) }
        }
    }

    private func finished(type: NSPersistentCloudKitContainer.EventType, succeeded: Bool, error: String?) {
        guard type == .import || type == .export else { return }
        if type == .import { watch.importEnded(succeeded, .now) }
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
            CaptureLists.seedIfNeeded(context)
            settle()
            await DueCalendar.sync(context: context, ask: false)
        }
    }
}

/// Merges records that two devices made for the same thing. Runs after every sync and
/// whenever the app comes forward; it only ever removes true duplicates. On the iPhone only,
/// see `SyncLogic.tidiesHere`.
@MainActor
enum SyncTidy {
    /// What was looked through to the end without telling where home is.
    private struct Searched: Equatable {
        let zone: String, last: Date, ticks: Int, doses: Int
    }
    /// Until the app starts again, or one of those numbers changes: it reads thousands, and this runs all the time.
    private static var inVain: Searched?

    /// Which time zone records from before they kept one were made in: this one, while you are at home. See `DayZone`.
    private static func learnZone(_ context: ModelContext) {
        // Learnt from less than all of them, before iCloud had brought the rest, it can still turn out to be this one.
        guard DayZone.home != DayZone.current else { return }
        func rows<T: PersistentModel>(_ filter: Predicate<T>, by key: SortDescriptor<T>, _ limit: Int) -> [T] {
            var d = FetchDescriptor<T>(predicate: filter, sortBy: [key])
            d.fetchLimit = limit
            return (try? context.fetch(d)) ?? []
        }
        func doses(_ order: SortOrder, _ limit: Int) -> [DoseLog] { rows(#Predicate { $0.zone == nil }, by: SortDescriptor(\.scheduledFor, order: order), limit) }
        var old = doses(.reverse, 300)
        let bills = ((try? context.fetch(FetchDescriptor<DueItem>())) ?? []).filter { $0.zone == nil }
        // Ticks keep no zone either, so those of a trip after the update look the same: only up to the last old record.
        // Not up to when a bill was paid: that can be on the trip too, and its zone is still open then.
        guard let last = (old.map { $0.loggedAt ?? $0.takenAt ?? $0.scheduledFor } + bills.map(\.createdAt)).max() else { return }
        func ticks(_ order: SortOrder, _ limit: Int) -> [Date] { rows(#Predicate<HabitCheck> { $0.day <= last }, by: SortDescriptor(\.day, order: order), limit).map(\.day) }
        let times = Dictionary(((try? context.fetch(FetchDescriptor<Medication>())) ?? []).map { ($0.id, $0.times) }, uniquingKeysWith: { a, _ in a })
        func timed(_ logs: [DoseLog]) -> [(at: Date, times: [Int])] { logs.compactMap { l in times[l.medicationID].map { (l.scheduledFor, $0) } } }
        // Without those paid while it was open, see `DayZone.day`.
        let paid = bills.compactMap(\.paidCycle).filter { $0.timeIntervalSince1970.truncatingRemainder(dividingBy: 60) == 0 }
        // A bill keeps only its last payment, so a trip of a month can be all of them: they never decide by themselves.
        // Left open, a bill's day is taken as it is until it is paid the next time.
        func days(_ limit: Int) -> [Date] {
            let recent = ticks(.reverse, limit)
            return recent.isEmpty ? [] : recent + paid
        }
        // The first ones: the last hundreds can all be from one long trip.
        let first = ticks(.forward, 30)
        guard first.isEmpty ? DayZone.fits(doses: timed(doses(.forward, 30)), days: []) : DayZone.fits(doses: [], days: first) else { return }
        if !DayZone.fits(doses: timed(old), days: days(300)) {
            let searched = Searched(zone: DayZone.current, last: last,
                                    ticks: (try? context.fetchCount(FetchDescriptor<HabitCheck>(predicate: #Predicate { $0.day <= last }))) ?? 0,
                                    doses: (try? context.fetchCount(FetchDescriptor<DoseLog>(predicate: #Predicate { $0.zone == nil }))) ?? 0)
            guard searched != inVain else { return }
            // Just back from that trip: then all of them tell.
            old = doses(.reverse, 3000)
            guard DayZone.fits(doses: timed(old), days: days(3000)) else {
                inVain = searched
                return
            }
        }
        DayZone.remember(DayZone.current)
    }

    static func run(context: ModelContext) {
        learnZone(context)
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
            SyncLogic.filledCount([p.diet, p.dislikes, p.kitchenNotes], extra: (p.kcalTarget == nil ? 0 : 1) + (p.proteinTarget == nil ? 0 : 1)
                + (p.people == 1 ? 0 : 1) + (p.planSlotsRaw.isEmpty ? 0 : 1) + (p.kitchenRaw.isEmpty ? 0 : 1))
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

        // Both noticed that something runs out.
        let open = (try? context.fetch(FetchDescriptor<CaptureItem>(predicate: #Predicate { !$0.done }, sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        drop(SyncLogic.extras(open, key: { ShoppingLogic.lineKey($0.text, list: $0.bucketRaw, remindAt: $0.remindAt) }) { _ in 0 })

        if removed > 0 { try? context.save() }
    }

    /// The very same record twice. A backup made before iCloud was on has no memory of what is in
    /// iCloud, so once restored everything in it is sent up again, beside what was there. The first
    /// one stays: on the restored phone that is what was restored. Runs after changes arrive.
    static func sameRecords(context: ModelContext) {
        // Asked again: the app may have been asleep between the import and this.
        DoseSync.settle(context: context, imported: CloudSync.caughtUp)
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
        tidy(GymWeekRecord.self, { $0.id })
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
    /// The note that they are off was put away, for as long as they stay off.
    static let remindersNoteKey = "device.remindersNoteRead"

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
