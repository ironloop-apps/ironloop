import Foundation

// What the app's logic asks of Apple's frameworks and of the rest of the app, made for one simulated
// device at a time (`Device.here`). Names in this module win over Foundation's, so `.now`, `UUID()`,
// `Calendar.current` and `UserDefaults.standard` in the app's files are the simulated ones.

// MARK: Time, ids and settings

/// The one clock and the one source of ids of a situation. Everything runs on the main actor.
enum World {
    nonisolated(unsafe) static var seconds: TimeInterval = 0
    nonisolated(unsafe) static var skew: TimeInterval = 0
    nonisolated(unsafe) static var calendar = zoned(.gmt)
    nonisolated(unsafe) static var ids = Dice(seed: 1)

    static func zoned(_ zone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        c.locale = Locale(identifier: "en_US_POSIX")
        return c
    }
}

extension Date {
    init() { self.init(timeIntervalSince1970: World.seconds + World.skew) }
    static var now: Date { Date(timeIntervalSince1970: World.seconds + World.skew) }
}

extension Date {
    /// Only read by people, and there are thousands of them: without the system's formatter.
    func formatted(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> String {
        let s = (Int(timeIntervalSince1970) + World.calendar.timeZone.secondsFromGMT(for: self)) % 86_400
        return "\(s / 3600):\(s / 60 % 60)"
    }
}

extension UUID {
    init() {
        let a = World.ids.next(), b = World.ids.next()
        func byte(_ v: UInt64, _ i: UInt64) -> UInt8 { UInt8(truncatingIfNeeded: v >> (i * 8)) }
        self.init(uuid: (byte(a, 0), byte(a, 1), byte(a, 2), byte(a, 3), byte(a, 4), byte(a, 5), byte(a, 6), byte(a, 7),
                         byte(b, 0), byte(b, 1), byte(b, 2), byte(b, 3), byte(b, 4), byte(b, 5), byte(b, 6), byte(b, 7)))
    }
}

extension Calendar { static var current: Calendar { World.calendar } }

extension Bundle { static var module: Bundle { .main } }

final class UserDefaults {
    nonisolated(unsafe) static var standard = UserDefaults()
    var all: [String: Any] = [:]
    func object(forKey k: String) -> Any? { all[k] }
    func dictionary(forKey k: String) -> [String: Any]? { all[k] as? [String: Any] }
    func stringArray(forKey k: String) -> [String]? { all[k] as? [String] }
    func string(forKey k: String) -> String? { all[k] as? String }
    func bool(forKey k: String) -> Bool { all[k] as? Bool ?? false }
    func integer(forKey k: String) -> Int { all[k] as? Int ?? 0 }
    func double(forKey k: String) -> Double { all[k] as? Double ?? 0 }
    func set(_ v: Any?, forKey k: String) { all[k] = v }
    func removeObject(forKey k: String) { all[k] = nil }
}

enum ListFormatter { static func localizedString(byJoining s: [String]) -> String { s.joined(separator: ", ") } }

// MARK: Notifications

class UNNotificationContent: @unchecked Sendable {
    var title = "", body = "", threadIdentifier = "", categoryIdentifier = ""
    var userInfo: [AnyHashable: Any] = [:]
    var sound: Sound?
    enum Sound { case `default` }
}
final class UNMutableNotificationContent: UNNotificationContent, @unchecked Sendable {}

class UNNotificationTrigger {}
final class UNCalendarNotificationTrigger: UNNotificationTrigger {
    let dateMatching: DateComponents
    /// iOS keeps the clock time, not the moment: in another time zone it rings at another one.
    init(dateMatching: DateComponents, repeats: Bool) { self.dateMatching = dateMatching }
    func nextTriggerDate() -> Date? { World.calendar.date(from: dateMatching) }
}
final class UNTimeIntervalNotificationTrigger: UNNotificationTrigger {
    let at: Date
    init(timeInterval: TimeInterval, repeats: Bool) { at = Date.now.addingTimeInterval(timeInterval) }
    func nextTriggerDate() -> Date? { at }
}

final class UNNotificationRequest: @unchecked Sendable {
    let identifier: String, content: UNNotificationContent, trigger: UNNotificationTrigger?
    init(identifier: String, content: UNNotificationContent, trigger: UNNotificationTrigger?) {
        self.identifier = identifier
        self.content = content
        self.trigger = trigger
    }
    var fireAt: Date {
        if let t = trigger as? UNCalendarNotificationTrigger { return t.nextTriggerDate() ?? .distantFuture }
        if let t = trigger as? UNTimeIntervalNotificationTrigger { return t.at }
        return .distantPast
    }
}
struct UNNotification { let request: UNNotificationRequest }
let UNNotificationDefaultActionIdentifier = "default"
struct UNNotificationAction { struct Options: OptionSet { let rawValue: Int; static let destructive = Options(rawValue: 1) }
    init(identifier: String, title: String, options: Options) {} }
struct UNNotificationCategory { init(identifier: String, actions: [UNNotificationAction], intentIdentifiers: [String]) {} }
struct UNAuthorizationOptions: OptionSet { let rawValue: Int
    static let alert = UNAuthorizationOptions(rawValue: 1), sound = UNAuthorizationOptions(rawValue: 2), badge = UNAuthorizationOptions(rawValue: 4) }

/// iOS's side: at most 64 waiting, the ones that rang stay on the lock screen until cleared.
final class UNUserNotificationCenter: @unchecked Sendable {
    nonisolated(unsafe) static var shared = UNUserNotificationCenter()
    static func current() -> UNUserNotificationCenter { shared }
    var pending: [UNNotificationRequest] = []
    var delivered: [UNNotificationRequest] = []

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool { true }
    func pendingNotificationRequests() async -> [UNNotificationRequest] { pending }
    func removePendingNotificationRequests(withIdentifiers ids: [String]) { pending.removeAll { ids.contains($0.identifier) } }
    func removeDeliveredNotifications(withIdentifiers ids: [String]) { delivered.removeAll { ids.contains($0.identifier) } }
    func getDeliveredNotifications(_ done: ([UNNotification]) -> Void) { done(delivered.map(UNNotification.init)) }
    func setNotificationCategories(_ c: Set<Int>) {}
    func setNotificationCategories(_ c: [UNNotificationCategory]) {}
    private func put(_ r: UNNotificationRequest) {
        pending.removeAll { $0.identifier == r.identifier }
        if r.trigger == nil { delivered.append(r) } else if r.fireAt > .now, pending.count < 64 { pending.append(r) }
    }
    func add(_ r: UNNotificationRequest, withCompletionHandler done: (Error?) -> Void) { put(r); done(nil) }
    func add(_ r: UNNotificationRequest) async throws { put(r) }

    /// What rings by now, by the clock of the device it is on.
    func ring(_ now: Date) {
        for r in pending.filter({ $0.fireAt <= now }).sorted(by: { $0.fireAt < $1.fireAt }) {
            delivered.removeAll { $0.identifier == r.identifier }
            delivered.append(r)
        }
        pending.removeAll { $0.fireAt <= now }
    }
}

final class BGAppRefreshTaskRequest { init(identifier: String) {}; var earliestBeginDate: Date? }
struct BGTaskScheduler { static let shared = BGTaskScheduler(); func submit(_ r: BGAppRefreshTaskRequest) throws {} }

@MainActor final class UIApplication {
    static let shared = UIApplication()
    enum State { case active, background }
    var applicationState = State.active
}

// MARK: The rest of the app

@MainActor final class BackgroundHold { init(_ name: String, onExpire: (@MainActor @Sendable () -> Void)? = nil) {}; func end() {} }
@MainActor final class Permissions { static let shared = Permissions(); func refresh() {} }
@MainActor enum RestNotifier { nonisolated static let id = "rest" }
@MainActor enum HabitNotifier { static func reschedule(context: ModelContext, rebalanceCapture: Bool = true) {} }
@MainActor enum CabinetNotifier { static func reschedule(context: ModelContext, rebalanceCapture: Bool = true) {} }
@MainActor enum WeekNotifier { nonisolated static let prefix = "week-"; static func reschedule() {} }
@MainActor enum RestLive { static func end() {} }
@MainActor enum IntentStore { static var container: IntentStore.Box { Box() }; @MainActor struct Box { var mainContext: ModelContext { Device.here.context } } }
extension WidgetSync { static func refresh() {} }
@MainActor final class DeepLink { static let shared = DeepLink(); enum Target { case capture, ask, module(Module) }; var target: Target? }
enum Module: String { case gym, meds, habits, dues, meals, health, vault, medCabinet, homeCabinet, recipes, emergency, goals, countdowns, week, air }
extension CountdownLogic { static func rollYearly(context: ModelContext) {} }
@MainActor enum MealHealth { static func remove(id: UUID) {} }
@MainActor enum HealthWorkouts {
    struct Item { let id: UUID }
    static func item(for s: WorkoutSession, days: [ProgramDay], context: ModelContext) -> Item? { s.finishedAt == nil ? nil : Item(id: s.id) }
    static func save(_ i: Item) {}
    static func replace(_ i: Item) {}
    static func remove(id: UUID) {}
}
@MainActor final class PutOffExercises { static let shared = PutOffExercises(); func set(_ ids: [String], of session: UUID) {} }

enum Hardware {
    nonisolated(unsafe) static var isPad = false
    static var deviceWord: String { SyncLogic.deviceWord(isPad: isPad) }
}
@MainActor enum CloudSync { static var caughtUp: Bool { Device.here.watch.caughtUp(.now) }; static var mirrors: Bool { Device.here.watch.mirrors } }
enum ServerAPI {
    struct LabScan {
        struct Test { var name: String, key: String, value: Double?, text: String, unit: String, low: Double?, high: Double?, flag: String, section: String }
        var lab: String, date: String?, tests: [Test], remarks: String?, unreadable: Bool
    }
}
