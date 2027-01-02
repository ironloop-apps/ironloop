import Foundation

/// What the server read in one sentence. It only splits and names; every decision is made here.
struct SayRead: Codable, Equatable {
    var entries: [SayEntry]
}

struct SayEntry: Codable, Equatable {
    enum Kind: String, Codable { case meal, dose, workout, body, habit, bill, shopping, stock, reminder, countdown, note }
    enum Status: String, Codable { case done, skipped, missed, unsure, planned, bought, opened, finished }

    var kind: Kind
    /// The part of the sentence it comes from.
    var said: String = ""
    /// The thing, in the words used for it.
    var name: String = ""
    /// One of the names sent along, or empty.
    var match: String = ""
    var status: Status = .done
    var time_words: String?
    var at: String?
    var slot: String?
    var measure: String?
    var amount: Double?
    var amount2: Double?
    var unit: String?
    var minutes: Double?
    var km: Double?
    var incline: Double?
    var sets: Double?
    var reps: Double?
    var load: Double?
    var load_unit: String?
    var since: Bool?
    var yearly: Bool?
    var list: String?
}

extension SayEntry {
    /// Numbers no one means are left out, before anything is worked out from them.
    var sane: SayEntry {
        var e = self
        e.amount = SafeNumber.sane(amount, in: 0.001...10_000_000)
        e.amount2 = SafeNumber.sane(amount2, in: 0.001...10_000)
        e.minutes = SafeNumber.sane(minutes, in: 0.01...1440)
        e.km = SafeNumber.sane(km, in: 0.001...500)
        e.incline = SafeNumber.sane(incline, in: 0...100)
        e.sets = SafeNumber.sane(sets, in: 1...100)
        e.reps = SafeNumber.sane(reps, in: 1...10_000)
        e.load = SafeNumber.sane(load, in: 0...2000)
        return e
    }
}

extension SayRead {
    static let most = 40

    /// An entry of a kind this version doesn't know is left out, not the whole answer.
    init(from decoder: Decoder) throws {
        struct Maybe: Decodable {
            let entry: SayEntry?
            init(from decoder: Decoder) throws { entry = try? SayEntry(from: decoder) }
        }
        let box = try decoder.container(keyedBy: CodingKeys.self)
        entries = try box.decode([Maybe].self, forKey: .entries).compactMap(\.entry)
    }
}

/// One thing to write, decided to the last detail: whoever carries it out has nothing left to guess.
enum SayAction: Codable, Equatable {
    enum Dose: String, Codable { case take, skip, undo }

    case meal(title: String, slot: MealSlot, date: Date, eaten: Bool)
    /// One that was planned for today.
    case mealEaten(id: UUID)
    case dose(med: UUID, time: Date, at: Date, Dose)
    case workout(SayWorkout)
    case body(BodyKind, Double, Double?, date: Date)
    case habit(id: UUID, day: Date)
    case bill(id: UUID, due: Date, paidAt: Date)
    case shopping(String)
    /// Bought: these entries leave the shopping list.
    case gotIt([UUID])
    case note(text: String, list: String, remindAt: Date?)
    case countdown(title: String, date: Date, since: Bool, yearly: Bool)
    /// A "days since" that starts again.
    case sinceAgain(id: UUID, date: Date)
    case stock(id: UUID, by: Int)
    case refill(med: UUID, by: Int)
}

extension SayAction {
    func moved(_ to: (Date) -> Date) -> SayAction {
        switch self {
        case let .dose(med, time, at, what): .dose(med: med, time: to(time), at: at, what)
        case let .bill(id, due, paidAt): .bill(id: id, due: to(due), paidAt: paidAt)
        default: self
        }
    }
}

extension SayRef {
    func moved(_ to: (Date) -> Date) -> SayRef {
        switch self {
        case let .dose(med, time, what, taken, skipped): .dose(med: med, time: to(time), what, wasTaken: taken, wasSkipped: skipped)
        case let .bill(id, due): .bill(id, due: to(due))
        default: self
        }
    }
}

/// Exercise done, as Gym keeps it.
struct SayWorkout: Codable, Equatable {
    var exerciseID: String
    /// Reps, seconds or minutes, whichever the exercise is measured in.
    var reps: Int
    var sets = 1
    /// In kg, as stored.
    var weight = 0.0
    var km: Double?
    var incline: Double?
    var end: Date
    /// How long it took altogether.
    var duration: TimeInterval
    /// Into the workout that is open now, instead of one of its own.
    var intoOpen = false
}

/// What was written, so Undo finds it again.
enum SayRef: Codable, Equatable {
    case meal(UUID)
    case mealEaten(UUID, was: Date)
    /// With how it was before, so that Undo brings that back and not just an open dose.
    case dose(med: UUID, time: Date, SayAction.Dose, wasTaken: Date?, wasSkipped: Bool)
    /// `took`: how much earlier it made the workout start; nil in an open one, and from before Build 103.
    case workout(UUID, exercise: String, sets: [UUID], took: TimeInterval?)
    case body(UUID)
    case habit(UUID, day: Date)
    case bill(UUID, due: Date)
    case item(UUID)
    case gotIt([UUID])
    case countdown(UUID)
    case sinceAgain(UUID, was: Date)
    case stock(UUID, by: Int)
    case refill(UUID, by: Int)
}

/// One line on the card.
struct SayRow: Codable, Equatable, Identifiable {
    enum State: String, Codable {
        /// Certain, and about to be written. On file before that happens: if iOS closes the app in
        /// between, it is looked up whether it was written, and not written twice.
        case sure
        case logged
        /// Not logged: one of `choices` has to be picked first.
        case asking
        /// Nothing to log, and `detail` says why.
        case nothing
        case undone
        /// Asked, and you said no.
        case left
        case failed
    }

    struct Choice: Codable, Equatable {
        var title: String
        var action: SayAction
        /// What the row says once it is picked.
        var detail: String
        /// When it's about another thing than the row's title says.
        var name: String?
        /// "I've taken it now": the time is that of the tap, whenever that is.
        var atTap = false
        /// "Yes, all of them": these take the place of the row, and `action` isn't used.
        var rows: [SayRow]?

        var chosen: SayAction {
            guard atTap, case let .dose(med, time, _, what) = action else { return action }
            return .dose(med: med, time: time, at: .now, what)
        }
    }

    var id = UUID()
    /// A module's raw value, or "lists".
    var area: String
    var title: String
    var detail = ""
    var state = State.sure
    var action: SayAction?
    var question = ""
    var choices: [Choice] = []
    var ref: SayRef?
    /// The id of the record this makes; its own once it was undone and put back.
    var record: UUID?
    /// How many there were before, for what is only counted.
    var before: Int?
    /// When you took it back on the card. Not when it was undone elsewhere.
    var undone: Date?

    /// Only waiting for your OK because it was said long ago.
    var isHeldBack: Bool { state == .asking && question == Self.stillLog }
    static let stillLog = "Still log this?"

    /// What this row becomes with that answer. Those that are certain are still to be written.
    func answered(_ choice: Choice) -> [SayRow] {
        if let rows = choice.rows { return rows }
        var r = self
        r.action = choice.chosen
        r.detail = choice.detail
        if let name = choice.name { r.title = name }
        if case .note = choice.chosen { r.area = "lists" }
        r.state = .sure
        return [r]
    }

    func moved(_ to: (Date) -> Date) -> SayRow {
        var r = self
        r.action = action?.moved(to)
        r.ref = ref?.moved(to)
        let bill = area == "dues"
        r.detail = SayText.moved(detail, bill: bill, to)
        r.question = SayText.moved(question, bill: bill, to)
        for i in r.choices.indices {
            r.choices[i].title = SayText.moved(choices[i].title, bill: bill, to)
            r.choices[i].detail = SayText.moved(choices[i].detail, bill: bill, to)
            r.choices[i].action = choices[i].action.moved(to)
            r.choices[i].rows = choices[i].rows?.map { $0.moved(to) }
        }
        return r
    }

    /// With its days and times in words, as of now.
    func shown(now: Date = .now) -> SayRow {
        var r = self
        r.detail = SayText.shown(detail, now: now)
        r.question = SayText.shown(question, now: now)
        for i in r.choices.indices {
            r.choices[i].title = SayText.shown(choices[i].title, now: now)
            r.choices[i].detail = SayText.shown(choices[i].detail, now: now)
        }
        return r
    }

    static func sure(_ area: String, _ title: String, _ detail: String, _ action: SayAction) -> SayRow {
        SayRow(area: area, title: title, detail: detail, action: action)
    }

    static func ask(_ area: String, _ title: String, _ question: String, _ choices: [Choice]) -> SayRow {
        SayRow(area: area, title: title, state: .asking, question: question, choices: Array(choices.prefix(3)))
    }

    static func nothing(_ area: String, _ title: String, _ why: String) -> SayRow {
        SayRow(area: area, title: title, detail: why, state: .nothing)
    }
}

/// One sentence, from the moment it is sent until its card is gone. Kept on this device only: what it
/// logs syncs like everything else, and two devices must never both log it.
struct Saying: Codable, Equatable, Identifiable {
    enum Phase: String, Codable {
        case reading
        /// No connection, or a busy server: sent again by itself.
        case waiting
        case done
    }

    var id = UUID()
    var text: String
    var at: Date
    var phase = Phase.reading
    var rows: [SayRow] = []
    var doneAt: Date?
    /// Said so long before it could be read that everything on it asks first.
    var late = false
    /// It couldn't be read, so it became an ordinary note.
    var noteID: UUID?
    /// The answer's id on the server while it is being read, so that after the app was closed the
    /// same answer is found instead of a new one asked for.
    var answerID: String?
    /// The server was reached but busy, rather than out of reach.
    var busy: Bool?
    /// Where the times of its doses and the days of its bills were worked out, see `DayZone`. Nil on cards from older versions.
    var zone: String?

    /// With its doses at the same time on the clock here: a card from before you travelled is still about those.
    func here(_ now: TimeZone = Calendar.current.timeZone) -> Saying {
        guard let zone, zone != now.identifier else { return self }
        var s = self
        s.zone = now.identifier
        s.rows = rows.map { $0.moved { DayZone.here($0, from: zone, to: now) } }
        return s
    }

    var asks: Bool { rows.contains { $0.state == .asking } }
}
