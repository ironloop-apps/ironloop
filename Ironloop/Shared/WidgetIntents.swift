import AppIntents
import Foundation
import WidgetKit

/// Runs a tap on a widget button. These intents are LiveActivityIntents, which the system
/// runs inside the app, so the tap goes straight into the database with the same code as the
/// app's own screens. If the system ever runs one in the widget extension instead, the tap is
/// queued in the App Group and shown at once; the app applies it the next time it comes up.
enum WidgetTap {
    @MainActor
    static func run(_ action: WidgetAction) async {
        #if WIDGET_EXTENSION
        WidgetStore.record(action)
        #else
        WidgetActions.perform(action)
        #endif
        WidgetCenter.shared.reloadAllTimelines()
    }

    @MainActor
    static func open(_ url: URL) {
        #if WIDGET_EXTENSION
        WidgetStore.requestOpen(url)
        #else
        DeepLink.handle(url)
        #endif
    }
}

struct TakeDoseIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Take a dose"
    static let isDiscoverable = false

    @Parameter(title: "Medicine") var medID: String
    @Parameter(title: "Time") var time: Date
    /// Where that time is meant, for a button drawn before you changed time zone.
    @Parameter(title: "Time zone") var zone: String?

    init() {}
    init(_ dose: WidgetSnapshot.Dose) {
        medID = dose.medID.uuidString
        time = dose.time
        zone = DayZone.current
    }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: medID) {
            await WidgetTap.run(.takeDose(medID: id, time: DayZone.here(time, from: zone), at: .now))
        }
        return .result()
    }
}

/// "Took my meds" from a widget or control: every dose due now, never one missed earlier.
struct TakeDueMedsIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Took my meds"
    static let description = IntentDescription("Marks the doses due now as taken.")
    static let isDiscoverable = false

    init() {}

    func perform() async throws -> some IntentResult {
        await WidgetTap.run(.takeDue(at: .now))
        return .result()
    }
}

struct HabitToggleIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Tick a habit"
    static let isDiscoverable = false

    @Parameter(title: "Habit") var habitID: String
    @Parameter(title: "Done") var done: Bool

    init() {}
    init(id: UUID, done: Bool) {
        habitID = id.uuidString
        self.done = done
    }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: habitID) {
            await WidgetTap.run(.habit(id: id, day: .now, done: done))
        }
        return .result()
    }
}

struct ListItemDoneIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Tick off an item"
    static let isDiscoverable = false

    @Parameter(title: "Item") var itemID: String

    init() {}
    init(id: UUID) { itemID = id.uuidString }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: itemID) {
            await WidgetTap.run(.itemDone(id: id))
        }
        return .result()
    }
}

struct MealEatenIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Had a planned meal"
    static let isDiscoverable = false

    @Parameter(title: "Meal") var mealID: String

    init() {}
    init(id: UUID) { mealID = id.uuidString }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: mealID) {
            await WidgetTap.run(.mealEaten(id: id))
        }
        return .result()
    }
}

/// Opens the app somewhere (controls can't use a link). ironloop://capture, ironloop://open/gym ...
struct OpenIronloopIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Ironloop"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    @Parameter(title: "Where") var link: String

    init() {}
    init(_ link: String) { self.link = link }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let url = URL(string: link) { WidgetTap.open(url) }
        return .result()
    }
}

/// Adds time to the running gym rest timer from the Lock Screen or Dynamic Island,
/// updating the same source of truth as the workout screen and moving the local notification.
struct RestAddTimeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Add rest time"
    static let isDiscoverable = false

    @Parameter(title: "Seconds") var seconds: Int

    init() { seconds = 15 }
    init(seconds: Int) { self.seconds = seconds }

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await RestTimer.shared.addTimeFromIntent(seconds: seconds)
        #endif
        return .result()
    }
}

/// Skips or dismisses the running gym rest timer from the Lock Screen or Dynamic Island.
struct RestSkipIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Skip rest"
    static let isDiscoverable = false

    init() {}

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await RestTimer.shared.skipFromIntent()
        #endif
        return .result()
    }
}

// MARK: - Picking a list for the Lists widget

struct WidgetListEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "List"
    static let defaultQuery = WidgetListQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct WidgetListQuery: EntityQuery {
    private func all() -> [WidgetListEntity] {
        (WidgetStore.read()?.lists ?? []).map { WidgetListEntity(id: $0.key, name: $0.name) }
    }

    func entities(for identifiers: [String]) async throws -> [WidgetListEntity] {
        all().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [WidgetListEntity] { all() }

    func defaultResult() async -> WidgetListEntity? {
        let lists = all()
        return lists.first { $0.id == "todo" } ?? lists.first
    }
}

struct PickListIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "List"
    static let description = IntentDescription("Shows one of your Capture lists, such as To-do or Shopping.")

    @Parameter(title: "List") var list: WidgetListEntity?

    init() {}
    init(list: WidgetListEntity?) { self.list = list }
}
