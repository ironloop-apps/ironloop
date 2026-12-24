import AppIntents
import SwiftData
import SwiftUI

/// Shared store for intents (same database as the app).
@MainActor
enum IntentStore {
    static let container: ModelContainer = AppStore.makeContainer(uiTesting: false)
}

struct CaptureIntent: AppIntent {
    static let title: LocalizedStringResource = "Capture a thought"
    static let description = IntentDescription("Drop a note into Ironloop's capture inbox.")

    @Parameter(title: "Text", requestValueDialog: "What should I capture?")
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if CaptureRules.looksLikeCardNumber(t) {
            return .result(dialog: "That looks like a card number, so I didn't save it. Use the Vault's hidden section.")
        }
        let ctx = IntentStore.container.mainContext
        CaptureLists.seedIfNeeded(ctx)
        let lists = (try? ctx.fetch(FetchDescriptor<CaptureList>())) ?? []
        let key = CaptureRules.guessKey(t, available: lists.map(\.key))
        let listName = lists.first { $0.key == key }?.name ?? "Inbox"
        let item = CaptureItem(text: t, list: key)
        item.unsorted = t // the app sorts it when it next opens
        item.remindAt = CaptureRules.remindDate(t)
        if item.remindAt != nil { item.text = CaptureRules.withoutDate(t) }
        ctx.insert(item)
        try ctx.save()
        CaptureNotifier.reschedule(context: ctx)
        // Now, not after the save debounce: the app may be asleep again by then.
        WidgetSync.refresh()
        if let at = item.remindAt {
            return .result(dialog: "Saved to \(listName). I'll remind you \(RemindChoice.spoken(at)).")
        }
        return .result(dialog: "Saved to \(listName).")
    }
}

struct TookMedsIntent: AppIntent {
    static let title: LocalizedStringResource = "Took my meds"
    static let description = IntentDescription("Marks every dose due now or earlier today as taken.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // The same rule as the Took my meds widget button: nothing from before the medicine was added, no skipped doses.
        let marked = WidgetSync.takeDue(context: IntentStore.container.mainContext)
        WidgetSync.refresh()
        if marked.isEmpty { return .result(dialog: "Nothing was due. You're up to date.") }
        return .result(dialog: "Marked \(ListFormatter.localizedString(byJoining: Array(Set(marked)).sorted())) as taken.")
    }
}

struct HabitEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Habit"
    static let defaultQuery = HabitQuery()
    let id: UUID
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct HabitQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [HabitEntity] {
        try await MainActor.run { try Self.all() }.filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [HabitEntity] {
        try await MainActor.run { try Self.all() }
    }

    @MainActor
    private static func all() throws -> [HabitEntity] {
        try IntentStore.container.mainContext.fetch(FetchDescriptor<Habit>())
            .filter { !$0.archived }
            .map { HabitEntity(id: $0.id, name: $0.name) }
    }
}

struct HabitDoneIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark habit done"

    @Parameter(title: "Habit")
    var habit: HabitEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let ctx = IntentStore.container.mainContext
        let today = Calendar.current.startOfDay(for: .now)
        let id = habit.id
        let checks = try ctx.fetch(FetchDescriptor<HabitCheck>(predicate: #Predicate { $0.habitID == id }))
        if !checks.contains(where: { $0.day == today }) {
            ctx.insert(HabitCheck(habitID: id, day: today))
            try ctx.save()
        }
        HabitNotifier.reschedule(context: ctx)
        WidgetSync.refresh()
        return .result(dialog: "\(habit.name): done for today.")
    }
}

/// "Log a meal": saved at once with your words; the estimate follows if the server answers in time.
struct LogMealIntent: AppIntent {
    static let title: LocalizedStringResource = "Log a meal"
    static let description = IntentDescription("Saves what you ate, with estimated calories and protein.")

    @Parameter(title: "What you had", requestValueDialog: "What did you have?")
    var food: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let t = food.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return .result(dialog: "I didn't catch that.") }
        let ctx = IntentStore.container.mainContext
        let meal = Meal(title: t, slot: .at(.now), date: .now)
        ctx.insert(meal)
        try ctx.save()
        await MealEstimator.shared.run(meal, context: ctx, adoptSlot: true)
        WidgetSync.refresh()
        let n = MealLogic.line(meal.nutrition)
        return .result(dialog: "Logged \(meal.title) for \(meal.slot.title.lowercased())\(n.isEmpty ? "" : ", \(n)").")
    }
}

/// "Ask Ironloop": one question over your own entries, spoken back. Never touches the Vault.
struct AskIronloopIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Ironloop"
    static let description = IntentDescription("Answers a question from what you've logged.")

    @Parameter(title: "Question", requestValueDialog: "What do you want to know?")
    var question: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let r = try await AskSource.ask(question, context: IntentStore.container.mainContext)
            return .result(dialog: "\(r.answer)")
        } catch {
            return .result(dialog: "\(error.localizedDescription)")
        }
    }
}

struct OpenGymIntent: AppIntent {
    static let title: LocalizedStringResource = "Open today's workout"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        DeepLink.pending = .gym
        return .result()
    }
}

/// Where an intent asked the app to open.
@MainActor
@Observable
final class DeepLink {
    static let shared = DeepLink()

    enum Target: Equatable {
        case module(Module)
        case capture
    }

    /// Where to go next; the home screens watch it and clear it once they've gone there.
    var target: Target?
    /// The list Quick capture should open on (from a list widget); it clears it once shown.
    var captureList: String?
    /// Renewals a link brought, for Dues to show before adding any.
    var dueImport: [DueDraft]?

    static var pending: Module? {
        get { if case .module(let m) = shared.target { m } else { nil } }
        set { shared.target = newValue.map { .module($0) } }
    }

    /// ironloop://open/<module>, ironloop://capture, ironloop://due/<id> (calendar events),
    /// ironloop://dues/add?items=… (see DueDraft).
    @discardableResult
    static func handle(_ url: URL) -> Bool {
        guard url.scheme == "ironloop", let host = url.host() else { return false }
        switch host {
        case "capture":
            let key = url.pathComponents.dropFirst().first?.removingPercentEncoding
            shared.captureList = key
            shared.target = .capture
        case "due": shared.target = .module(.dues)
        case "dues":
            guard url.lastPathComponent == "add",
                  let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "items" })?.value,
                  let drafts = DueDraft.decode(items) else { return false }
            shared.dueImport = drafts
            shared.target = .module(.dues)
        case "open":
            guard let m = Module(rawValue: url.lastPathComponent), m.isLive else { return false }
            shared.target = .module(m)
        default: return false
        }
        return true
    }

    /// A control or widget in the extension asked to open somewhere while the app wasn't running.
    static func takeFromWidgets() {
        if let url = WidgetStore.takeOpenRequest() { handle(url) }
    }
}

struct IronloopShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TookMedsIntent(), phrases: ["Took my meds in \(.applicationName)", "I took my medicines in \(.applicationName)"],
                    shortTitle: "Took my meds", systemImageName: "pills.fill")
        AppShortcut(intent: CaptureIntent(), phrases: ["Capture in \(.applicationName)", "Note in \(.applicationName)"],
                    shortTitle: "Capture", systemImageName: "tray.and.arrow.down.fill")
        AppShortcut(intent: HabitDoneIntent(), phrases: ["Mark \(\.$habit) done in \(.applicationName)"],
                    shortTitle: "Habit done", systemImageName: "checkmark.seal.fill")
        AppShortcut(intent: OpenGymIntent(), phrases: ["Start my workout in \(.applicationName)", "Open gym in \(.applicationName)"],
                    shortTitle: "Workout", systemImageName: "dumbbell.fill")
        AppShortcut(intent: LogMealIntent(), phrases: ["Log a meal in \(.applicationName)", "Log food in \(.applicationName)"],
                    shortTitle: "Log a meal", systemImageName: "fork.knife")
        AppShortcut(intent: AskIronloopIntent(), phrases: ["Ask \(.applicationName)", "Ask \(.applicationName) a question"],
                    shortTitle: "Ask", systemImageName: "sparkles")
    }
}
