import Foundation

/// One thing that happens, as numbers, so an order of events can be shortened and played again.
struct Step: Codable, Hashable {
    var op: Int
    /// 0: the iPhone, 1: the iPad.
    var dev = 0
    var a = 0
    var b = 0
}

struct Situation: Codable, Hashable {
    var area: Int
    /// How it starts. 0 is the plainest choice everywhere.
    var setup: [Int]
    var steps: [Step]
}

/// A rule that didn't hold.
struct Broken: Codable {
    let key: String, rule: String, expected: String, got: String
    /// The step after which it showed: -1 before the first, the number of steps when it did at the end.
    let step: Int
}

@MainActor
final class Device {
    nonisolated(unsafe) static var here: Device!

    let name: String, isPad: Bool, skew: TimeInterval
    var context = ModelContext()
    let defaults = UserDefaults(), center = UNUserNotificationCenter()
    var watch = ImportWatch()
    var mirror = Mirror()
    /// The workout on its screen.
    var onScreen: UUID?
    var lastSync = 0.0
    /// Something came in that the app hasn't dealt with yet.
    var halfway = false
    /// Only half of what it had to send got out.
    var sentHalf = false
    /// Its last sync brought half of what the other one had.
    var gotHalf = false
    /// Its reminders are planned for the time zone it is in.
    var planned = true

    init(_ name: String, isPad: Bool, skew: TimeInterval) {
        self.name = name
        self.isPad = isPad
        self.skew = skew
        watch.mirrors = true
    }

    func enter() {
        guard Device.here !== self else { return }
        Device.here?.onScreen = StaleWorkout.onScreen
        Device.here = self
        UserDefaults.standard = defaults
        UNUserNotificationCenter.shared = center
        Hardware.isPad = isPad
        World.skew = skew
        StaleWorkout.onScreen = onScreen
    }
}

/// Everything one situation is played on: two devices, iCloud between them and the clock.
@MainActor
final class Stage {
    static let zones = ["Asia/Kolkata", "Europe/London", "America/New_York", "Australia/Lord_Howe"].map { TimeZone(identifier: $0)! }
    static let zoneNames = ["India", "London", "New York", "Lord Howe Island"]

    private(set) var devices: [Device] = []
    var cloud = Cloud()
    /// Off while searching: the texts cost more than the events.
    let tells: Bool
    /// The iPad syncs first at the end instead of the iPhone.
    private var padFirst = false
    private(set) var lines: [String] = []
    var broken: [String: Broken] = [:]
    var step = 0
    private var zone = 0
    private(set) var travelled = false

    init(tells: Bool) { self.tells = tells }

    func begin(zone: Int, day: (Int, Int, Int), minute: Int, skew: TimeInterval, seed: UInt64) {
        self.zone = zone
        World.calendar = World.zoned(Self.zones[zone])
        World.seconds = World.calendar.date(from: DateComponents(year: day.0, month: day.1, day: day.2, hour: minute / 60, minute: minute % 60))!.timeIntervalSince1970
        World.ids = Dice(seed: seed)
        ModelContext.lastRecord = 0
        Device.here = nil
        StaleWorkout.onScreen = nil
        devices = [Device("iPhone", isPad: false, skew: 0), Device("iPad", isPad: true, skew: skew)]
        phone.lastSync = World.seconds
        pad.lastSync = World.seconds
        phone.enter()
    }

    var phone: Device { devices[0] }
    var pad: Device { devices[1] }
    var now: Date { Date(timeIntervalSince1970: World.seconds) }

    // MARK: Telling

    func say(_ d: Device? = nil, _ text: @autoclosure () -> String) {
        guard tells else { return }
        lines.append("\(Self.clock(now))  \(d.map { $0.name + ": " } ?? "")\(text())")
    }

    /// Notes the first time each rule breaks.
    func check(_ key: String, _ ok: Bool, _ rule: @autoclosure () -> String, expected: @autoclosure () -> String, got: @autoclosure () -> String) {
        guard !ok, broken[key] == nil else { return }
        broken[key] = Broken(key: key, rule: rule(), expected: expected(), got: got(), step: step)
    }

    static func clock(_ d: Date) -> String {
        let c = World.calendar.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: d)
        func two(_ n: Int?) -> String { (n ?? 0) < 10 ? "0\(n ?? 0)" : "\(n ?? 0)" }
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        return "\(days[c.weekday! - 1]) \(c.day!) \(months[c.month! - 1]) \(c.year!) \(two(c.hour)):\(two(c.minute))"
    }
    static func day(_ d: Date) -> String { String(clock(d).dropLast(6)) }
    static func time(_ d: Date) -> String { String(clock(d).suffix(5)) }
    static func minutes(_ m: Int) -> String { "\(m / 60):\(m % 60 < 10 ? "0" : "")\(m % 60)" }

    // MARK: Time

    static let waits: [(TimeInterval, String)] = [
        (60, "A minute passes"), (600, "10 minutes pass"), (35 * 60, "35 minutes pass"), (2 * 3600, "2 hours pass"), (5 * 3600, "5 hours pass"),
        (10 * 3600, "10 hours pass"), (86_400, "A day passes"), (3 * 86_400, "3 days pass"), (16 * 86_400, "16 days pass"), (40 * 86_400, "40 days pass"),
    ]

    func pass(_ seconds: TimeInterval) {
        World.seconds += seconds
        for d in devices {
            // The app is long closed by then.
            if seconds >= 300 { d.watch.left() }
            d.center.ring(now.addingTimeInterval(d.skew))
        }
    }

    func travel(to z: Int) {
        zone = z
        travelled = true
        World.calendar = World.zoned(Self.zones[z])
        for d in devices {
            d.watch.left()
            d.planned = false
            d.center.ring(now.addingTimeInterval(d.skew))
        }
        say(nil, "You are in \(Self.zoneNames[z]) now (both devices follow)")
    }

    // MARK: The app coming forward, and iCloud

    func use(_ d: Device) async {
        guard Device.here !== d else { return }
        await PendingReminders.settle()
        d.enter()
    }

    /// As `IronloopApp` does when it becomes active.
    func open(_ d: Device) async {
        await use(d)
        guard d.watch.inFront == nil else { return }
        d.watch.cameToFront(.now)
        Reminders.refreshAll(context: d.context)
        d.planned = true
        await PendingReminders.settle()
    }

    enum Way: Int { case whole, receiveFirst, sendCutOff, receiveCutOff }

    /// iCloud gets through, and then what `CloudSync` does once an import is in.
    func sync(_ d: Device, _ way: Way = .whole) async {
        await use(d)
        d.watch.network(up: true, .now)
        switch way {
        case .whole:
            d.mirror.send(d.context, cloud)
            d.watch.importStarted()
            d.mirror.receive(d.context, cloud)
        case .receiveFirst:
            d.watch.importStarted()
            d.mirror.receive(d.context, cloud)
        case .sendCutOff:
            d.mirror.send(d.context, cloud, share: 0.5)
            d.sentHalf = true
            d.watch.network(up: false, .now)
            return
        case .receiveCutOff:
            d.watch.importStarted()
            d.mirror.receive(d.context, cloud, share: 0.5)
            d.watch.importEnded(false, .now)
            d.watch.network(up: false, .now)
            d.halfway = true
            return
        }
        d.watch.importEnded(true, .now)
        SyncTidy.sameRecords(context: d.context)
        Reminders.refreshAll(context: d.context)
        await PendingReminders.settle()
        d.halfway = false
        d.planned = true
        d.mirror.send(d.context, cloud)
        d.sentHalf = false
        d.gotHalf = devices.contains { $0 !== d && $0.sentHalf }
        d.watch.network(up: false, .now)
        d.lastSync = World.seconds
    }

    /// Both have heard everything from each other.
    func meet() async {
        for d in [phone, pad, phone] { await sync(d) }
    }

    static let ways = ["syncs with iCloud", "syncs with iCloud, receiving first", "starts to sync, but only half of its changes get out",
                       "starts to sync, but only half of what is new comes in"]

    var inStep: Bool { devices.allSatisfy { $0.mirror.isInStep($0.context, cloud) } }

    /// Until neither has anything left to tell the other. Checks that they get there.
    func finish() async {
        for d in devices { d.watch.left() }
        pass(120)
        say(nil, "Later both devices sync, \(padFirst ? "the iPad" : "the iPhone") first")
        for _ in 0..<4 {
            for d in padFirst ? [pad, phone] : [phone, pad] {
                await sync(d)
                pass(20)
            }
            if inStep { break }
        }
        check("sync.rest", inStep, "After both devices have synced a few times, neither has anything left to send",
              expected: "nothing to send", got: "they keep changing the same records")
    }

    /// Everything as it is now, to end it in one way and then in another.
    private struct Moment {
        let seconds: TimeInterval, ids: Dice, record: Int, lines: [String], records: [Int: Cloud.Record], gone: Set<Int>, version: Int
        let devices: [(context: ModelContext, mirror: Mirror, settings: [String: Any], pending: [UNNotificationRequest], delivered: [UNNotificationRequest],
                       watch: ImportWatch, onScreen: UUID?, lastSync: Double, halfway: Bool, planned: Bool)]
    }

    private func moment() -> Moment {
        Device.here.onScreen = StaleWorkout.onScreen
        return Moment(seconds: World.seconds, ids: World.ids, record: ModelContext.lastRecord, lines: lines, records: cloud.records, gone: cloud.gone, version: cloud.version,
                      devices: devices.map { ($0.context.duplicate(), $0.mirror.duplicate(), $0.defaults.all, $0.center.pending, $0.center.delivered, $0.watch, $0.onScreen, $0.lastSync, $0.halfway, $0.planned) })
    }

    private func back(to m: Moment) async {
        await PendingReminders.settle()
        release()
        World.seconds = m.seconds
        World.ids = m.ids
        ModelContext.lastRecord = m.record
        lines = m.lines
        cloud = Cloud()
        (cloud.records, cloud.gone, cloud.version) = (m.records, m.gone, m.version)
        Device.here = nil
        for (d, s) in zip(devices, m.devices) {
            let conflict = d.mirror.onConflict
            (d.context, d.mirror, d.defaults.all, d.center.pending, d.center.delivered) = (s.context, s.mirror, s.settings, s.pending, s.delivered)
            (d.watch, d.onScreen, d.lastSync, d.halfway, d.planned) = (s.watch, s.onScreen, s.lastSync, s.halfway, s.planned)
            d.mirror.onConflict = conflict
        }
        phone.enter()
    }

    /// Ends it with the iPhone syncing first, and then once more from the same point with the iPad
    /// first. Returns how both ended, with what was told and broken by each.
    func endBothWays(_ area: any Area) async -> (ends: [[String: String]], broken: [String: Broken], lines: [String]) {
        await PendingReminders.settle()
        let start = moment(), memory = area.memory
        var ends: [[String: String]] = [], told: [String] = []
        for way in [false, true] {
            padFirst = way
            let before = Set(broken.keys)
            if way {
                await back(to: start)
                area.memory = memory
            }
            await finish()
            ends.append(area.checkEnd())
            if !way || !Set(broken.keys).subtracting(before).isEmpty { told = lines }
        }
        await PendingReminders.settle()
        release()
        Device.here = nil
        return (ends, broken, told)
    }

    /// Workouts and their sets hold each other.
    private func release() {
        for d in devices { for w in d.context.rows(WorkoutSession.self) { w.storedSets = nil } }
    }
}

/// Something you can do, and how often it comes up.
struct Op {
    let name: String, weight: Int
    /// The choices for a step's two numbers.
    var a = 1, b = 1
    /// Events of one kind break a rule for the same cause; empty for what is only background.
    var kind = ""
    /// `a` and `b` say which one it is about, not what happens.
    var choosesFirst = false
}

@MainActor
protocol Area: AnyObject {
    static var title: String { get }
    /// How many choices each value of `Situation.setup` has.
    static var setup: [Int] { get }
    static var ops: [Op] { get }
    init()
    /// Everything up to the end, when both devices sync until neither has anything left to tell.
    func play(_ s: Situation, on stage: Stage) async
    /// How it ended, for comparing with the other order of syncing.
    func checkEnd() -> [String: String]
    /// What it keeps in mind about what should be so.
    var memory: Any { get set }
}
