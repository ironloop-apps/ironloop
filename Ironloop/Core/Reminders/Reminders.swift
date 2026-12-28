import BackgroundTasks
import Foundation
import SwiftData
import UIKit
import UserNotifications

/// Logging a dose, shared by the Meds screen and the reminder buttons.
@MainActor
enum MedActions {
    typealias Action = DoseRecords.Action

    /// `when` is the tap itself; a widget's can be handled later. `takenAt` is the time you say you took
    /// it, if not the tap's. Returns whether anything changed.
    @discardableResult
    static func apply(_ action: Action, med: Medication, scheduled: Date, when: Date = .now, takenAt: Date? = nil, context: ModelContext) -> Bool {
        let now = Date()
        // Several for a moment, when both devices logged it offline: a tap is about all of them.
        let (logs, undos) = DoseLog.records(of: med.id, at: scheduled, context: context)
        let before = DoseRecords(marks: logs.map(\.mark), undos: undos.map(\.at))
        guard let after = before.after(action, when: min(when, now), now: now, takenAt: takenAt) else { return false }
        write(after, from: before, logs, undos, med: med, scheduled: scheduled, now: now, context: context)
        return true
    }

    /// Back to the time it was first marked with, when what came after that is taken back.
    static func takenAgain(_ at: Date, med: Medication, scheduled: Date, context: ModelContext) {
        let (logs, undos) = DoseLog.records(of: med.id, at: scheduled, context: context)
        let before = DoseRecords(marks: logs.map(\.mark), undos: undos.map(\.at))
        let now = Date()
        write(before.takenAgain(at, now: now), from: before, logs, undos, med: med, scheduled: scheduled, now: now, context: context)
    }

    /// Sets right when a dose was taken. Not when it was undone on another device meanwhile: it stays undone.
    static func setTime(_ at: Date, med: Medication, scheduled: Date, context: ModelContext) {
        let (logs, undos) = DoseLog.records(of: med.id, at: scheduled, context: context)
        guard DoseRecords(marks: logs.map(\.mark), undos: undos.map(\.at)).isTaken else { return }
        takenAgain(at, med: med, scheduled: scheduled, context: context)
    }

    private static func write(_ after: DoseRecords, from before: DoseRecords, _ logs: [DoseLog], _ undos: [DoseUndo], med: Medication, scheduled: Date, now: Date, context: ModelContext) {
        let had = med.stock
        DoseSync.moveStock(of: med, at: scheduled, from: before, to: after, now: now, context: context)
        DoseSync.replace(logs, undos, with: after, slot: DoseSlot(med: med.id, time: scheduled), context: context)
        // Running out soon: put it on the shopping list once.
        if after.isTaken, med.wentLow(from: had) { Shopping.add(med.name, context: context) }
        try? context.save()
        MedNotifier.reschedule(context: context)
    }

    /// Whatever you added last time for this medicine; packs are usually the same size.
    static func lastRefillKey(_ med: Medication) -> String { "refill.last.\(med.id.uuidString)" }

    /// A new pack. Fewer than none takes one back that was added by mistake.
    static func refill(_ med: Medication, by added: Int, context: ModelContext) {
        DoseSync.refill(med, by: added, context: context)
        if added > 0 {
            UserDefaults.standard.set(added, forKey: lastRefillKey(med))
            Shopping.bought(med.name, context: context)
        }
        try? context.save()
        MedNotifier.reschedule(context: context)
    }
}

/// Notification buttons, so most things can be done from the lock screen without opening the app.
@MainActor
enum Reminders {
    static let medCategory = "MED_DOSE"
    /// Asks which day an old reminder's "Taken" was about.
    static let medLateCategory = "MED_LATE"
    static let habitCategory = "HABIT"
    static let captureCategory = "CAPTURE"
    static let refreshTask = "app.ironloop.refresh"

    private static var isTesting: Bool { ProcessInfo.processInfo.arguments.contains("-uiTesting") }

    static func registerCategories() {
        let taken = UNNotificationAction(identifier: "taken", title: "Taken", options: [])
        let snooze = UNNotificationAction(identifier: "snooze", title: "Remind me in 10 min", options: [])
        let skip = UNNotificationAction(identifier: "skip", title: "Skip this dose", options: [.destructive])
        let takenThen = UNNotificationAction(identifier: "takenthen", title: "Yes, I took that one", options: [])
        let done = UNNotificationAction(identifier: "done", title: "Done", options: [])
        let later = UNNotificationAction(identifier: "later", title: "In an hour", options: [])
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: medCategory, actions: [taken, snooze, skip], intentIdentifiers: []),
            UNNotificationCategory(identifier: medLateCategory, actions: [takenThen], intentIdentifiers: []),
            UNNotificationCategory(identifier: habitCategory, actions: [done], intentIdentifiers: []),
            UNNotificationCategory(identifier: captureCategory, actions: [done, later], intentIdentifiers: []),
        ])
    }

    /// Re-plans everything. Called at launch, when the app comes forward and on background refresh.
    static func refreshAll(context: ModelContext) {
        guard !isTesting else { return }
        SyncTidy.run(context: context)
        StaleWorkout.tidy(context: context)
        // These save whole records nobody touched: not from what this device had before iCloud's changes.
        if CloudSync.caughtUp {
            CountdownLogic.rollYearly(context: context)
            MedLogic.closeEndedCourses(context: context)
            GoalProgress.markCompleted(context)
        }
        scheduleBackgroundRefresh()
        MedNotifier.reschedule(context: context, rebalanceCapture: false)
        HabitNotifier.reschedule(context: context, rebalanceCapture: false)
        CabinetNotifier.reschedule(context: context, rebalanceCapture: false)
        WeekNotifier.reschedule()
        CaptureNotifier.reschedule(context: context)
    }

    /// Reminder prefixes this engine owns. Rest and cooking timers are left alone.
    static let scheduledPrefixes = ["med-", "medsnooze-", "habit-", "cab-", "cap-", WeekNotifier.prefix]

    /// Removes every planned reminder, for a device that has reminders turned off.
    static func clearScheduled() {
        PendingReminders.clear(prefixes: scheduledPrefixes)
    }

    static func scheduleBackgroundRefresh() {
        guard !isTesting else { return }
        let req = BGAppRefreshTaskRequest(identifier: refreshTask)
        req.earliestBeginDate = Date().addingTimeInterval(6 * 3600)
        try? BGTaskScheduler.shared.submit(req)
    }

    static func snoozeID(med: UUID, scheduled: Date) -> String {
        "medsnooze-\(ReminderPlan.doseKey(med, scheduled))"
    }

    /// What a reminder button tap is about, pulled out of the notification.
    struct Tap: Sendable {
        let action: String
        /// Every medicine the reminder covers (several when doses share a time).
        let meds: [UUID]
        let slot: Date?
        let habit: UUID?
        let capture: UUID?
        let title: String
        let body: String
        /// The section it opens when tapped anywhere but on a button.
        let opens: DeepLink.Target?

        init(action: String, content: UNNotificationContent) {
            self.action = action
            let info = content.userInfo
            meds = Self.medIDs(info)
            slot = Self.slot(info)
            habit = (info["habit"] as? String).flatMap(UUID.init(uuidString:))
            capture = (info["capture"] as? String).flatMap(UUID.init(uuidString:))
            title = content.title
            body = content.body
            opens = Self.target(thread: content.threadIdentifier, info: info)
        }

        private static func target(thread: String, info: [AnyHashable: Any]) -> DeepLink.Target? {
            if info["capture"] != nil { return .capture }
            if (info["open"] as? String) == "ask" { return .ask }
            if let m = (info["open"] as? String).flatMap(Module.init(rawValue:)) { return .module(m) }
            switch thread {
            case "meds": return .module(.meds)
            case "habits": return .module(.habits)
            case "capture": return .capture
            default: return info["habit"] != nil ? .module(.habits) : nil
            }
        }

        /// The dose or day it is about, as that is here: planned at home, it rings by the clock wherever you are. One
        /// from an older version has no zone, like its records.
        static func slot(_ info: [AnyHashable: Any]) -> Date? {
            (info["slot"] as? Double).map { DayZone.slot(Date(timeIntervalSince1970: $0), zone: info["zone"] as? String, made: nil) }
        }

        static func medIDs(_ info: [AnyHashable: Any]) -> [UUID] {
            if let all = info["meds"] as? [String] { return all.compactMap(UUID.init(uuidString:)) }
            return [(info["med"] as? String).flatMap(UUID.init(uuidString:))].compactMap { $0 }
        }
    }

    private static func askAboutOld(_ meds: [Medication], scheduled: Date) {
        let names = ListFormatter.localizedString(byJoining: meds.map(\.name))
        let time = scheduled.formatted(date: .omitted, time: .shortened)
        let day = Calendar.current.isDateInToday(scheduled) ? "today" : Calendar.current.isDateInYesterday(scheduled) ? "yesterday"
            : scheduled.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
        let c = MedNotifier.content(title: "Not marked yet", body: "That reminder was for \(day) at \(time): \(names). Did you take that one?",
                                    meds: meds.map(\.id), slot: scheduled)
        c.categoryIdentifier = medLateCategory
        let hold = BackgroundHold("Reminder")
        Task {
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(
                identifier: "medlate-\(ReminderPlan.doseKey(meds[0].id, scheduled))", content: c, trigger: nil))
            hold.end()
        }
    }

    /// Handles a tap on a reminder button. Runs in the background; the app does not open.
    static func handle(_ tap: Tap) {
        if tap.action == UNNotificationDefaultActionIdentifier {
            if let to = tap.opens { DeepLink.shared.target = to }
            return
        }
        let context = IntentStore.container.mainContext
        // Widgets in step right away, not after the save debounce (the app may be suspended again by then).
        defer { WidgetSync.refresh() }
        if let medID = tap.meds.first, let scheduled = tap.slot {
            let ids = tap.meds
            var meds = ((try? context.fetch(FetchDescriptor<Medication>())) ?? []).filter { ids.contains($0.id) }
            // One you already logged, here or on another device, keeps what you logged.
            let logs = DoseLog.standing(from: scheduled, context: context)
            let logged = Set(logs.filter { $0.slot == scheduled && ($0.takenAt != nil || $0.skipped) }.map(\.medicationID))
            meds.removeAll { logged.contains($0.id) }
            switch tap.action {
            case "taken" where DoseWindow.isMissed(scheduled, at: .now):
                // A reminder left on the lock screen since this morning, or yesterday: it reads like
                // the one for tonight, so ask instead of marking a missed dose as taken.
                if !meds.isEmpty { askAboutOld(meds, scheduled: scheduled) }
            case "taken", "takenthen":
                for med in meds { MedActions.apply(.take, med: med, scheduled: scheduled, context: context) }
            case "skip":
                for med in meds { MedActions.apply(.skip, med: med, scheduled: scheduled, context: context) }
            case "snooze":
                // All of it logged meanwhile, here or on another device: nothing left to ask.
                if ids.allSatisfy({ logged.contains($0) }) { break }
                let again = MedNotifier.content(title: tap.title, body: tap.body, meds: ids, slot: scheduled)
                let id = snoozeID(med: medID, scheduled: scheduled)
                // Through the shared swap: Capture may have filled iOS's 64 places, and then the
                // furthest note makes room instead of a medicine reminder getting lost.
                PendingReminders.replace(prefix: id, with: [UNNotificationRequest(
                    identifier: id, content: again,
                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: 600, repeats: false))])
                if DeviceSettings.remindersHere { CaptureNotifier.reschedule(context: context) }
            default: break
            }
            return
        }
        if let captureID = tap.capture {
            guard tap.action == "done" || tap.action == "later",
                  let item = (try? context.fetch(FetchDescriptor<CaptureItem>(predicate: #Predicate { $0.id == captureID })))?.first
            else { return }
            if tap.action == "done" { if !item.done { item.check() } } else {
                item.unsorted = nil // your time stands
                item.remindAt = Date().addingTimeInterval(3600)
            }
            try? context.save()
            CaptureNotifier.reschedule(context: context)
            return
        }
        if tap.action == "done", let habitID = tap.habit {
            // The reminder's own day (older reminders carry none): answering last night's
            // reminder after midnight ticks last night, not today.
            let now = Date()
            HabitSync.set(habitID, day: min(tap.slot ?? now, now), done: true, context: context)
            HabitNotifier.reschedule(context: context)
        }
    }
}

/// Receives reminder button taps and shows reminders while the app is open.
final class ReminderDelegate: NSObject, UNUserNotificationCenterDelegate, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // UI tests never touch notifications (a permission alert would block them).
        guard !ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return true }
        UNUserNotificationCenter.current().delegate = self
        MainActor.assumeIsolated { Reminders.registerCategories() }
        // Silent pushes from iCloud tell the app another device changed something.
        application.registerForRemoteNotifications()
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let tap = Reminders.Tap(action: response.actionIdentifier, content: response.notification.request.content)
        await MainActor.run { Reminders.handle(tap) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
        if identifier == BackupUploader.sessionIdentifier {
            BackupUploader.shared.handleEvents(identifier: identifier, completionHandler: completionHandler)
        } else {
            AnswerBackgroundSession.shared.handleEvents(identifier: identifier, completionHandler: completionHandler)
        }
    }
}
