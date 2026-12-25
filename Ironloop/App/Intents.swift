import AppIntents
import SwiftData
import SwiftUI

/// Shared store for intents (same database as the app).
@MainActor
enum IntentStore {
    static let container: ModelContainer = AppStore.makeContainer(uiTesting: false)
}

/// Waits for work that may take longer than Siri does. The work itself goes on.
@MainActor
enum Patience {
    private final class Once<T: Sendable> {
        var answer: CheckedContinuation<T?, Never>?
        func give(_ value: T?) {
            answer?.resume(returning: value)
            answer = nil
        }
    }

    /// Nil when the time is up first.
    static func wait<T: Sendable>(_ seconds: Double, for work: Task<T, Never>) async -> T? {
        await withCheckedContinuation { continuation in
            let once = Once<T>()
            once.answer = continuation
            Task { @MainActor in once.give(await work.value) }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(seconds))
                once.give(nil)
            }
        }
    }
}

/// Capture by voice: the same box as in the app. Everything in the sentence is logged, and Siri says
/// what was, and what still needs an answer from you.
struct CaptureIntent: AppIntent {
    static let title: LocalizedStringResource = "Say it once"
    static let description = IntentDescription("Logs everything in one sentence: meals, doses, workouts, readings, habits, bills, shopping and reminders. The rest is kept as a note.")

    @Parameter(title: "Text", requestValueDialog: "What should I log?")
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if CaptureRules.looksLikeCardNumber(t) {
            return .result(dialog: "That looks like a card number, so I didn't save it. Use the Vault's hidden section.")
        }
        guard !t.isEmpty else { return .result(dialog: "I didn't catch that.") }
        let item: CaptureItem
        switch SayEngine.shared.send(t, siri: true) {
        case .answered(let reply):
            return .result(dialog: "\(reply)")
        case .reading(let id):
            // Siri gives up after a while and says it went wrong; the reading itself goes on.
            let reading = Task { await SayEngine.shared.settled(id) }
            _ = await Patience.wait(9, for: reading)
            WidgetSync.refresh()
            let reply = SayEngine.shared.spoken(id)
            guard let note = SayEngine.shared.plainNote(id) else { return .result(dialog: "\(reply)") }
            item = note
        case .note(let note):
            item = note // the app sorts it when it next opens
        }
        // Now, not after the save debounce: the app may be asleep again by then.
        WidgetSync.refresh()
        let key = item.bucketRaw
        let lists = (try? IntentStore.container.mainContext.fetch(FetchDescriptor<CaptureList>())) ?? []
        let dialog = RemindChoice.captureDialog(
            listName: lists.first { $0.key == key }?.name ?? "Inbox",
            remindAt: item.remindAt,
            remindersHere: DeviceSettings.remindersHere,
            syncAvailable: CloudSync.isAvailable
        )
        return .result(dialog: "\(dialog)")
    }
}

struct TookMedsIntent: AppIntent {
    static let title: LocalizedStringResource = "Took my meds"
    static let description = IntentDescription("Marks the doses due now as taken. One you missed earlier is left alone.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // The same rule as the Took my meds widget button: only what is due now, no skipped doses.
        let result = WidgetSync.takeDue(context: IntentStore.container.mainContext)
        WidgetSync.refresh()
        return .result(dialog: "\(MedLogic.spoken(taken: result.taken, missed: result.missed))")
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
        guard HabitSync.set(habit.id, day: .now, done: true, context: ctx) else {
            return .result(dialog: "\(habit.name) couldn't be saved. Open Ironloop and tick it there.")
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
        // Siri gives up after a while and says it went wrong, though the meal is saved: then you
        // would say it again and have it twice. So the answer doesn't wait long for the numbers.
        let estimate = Task { _ = await MealEstimator.shared.run(meal, context: ctx, adoptSlot: true, notify: false, persist: false) }
        let inTime: Void? = await Patience.wait(8, for: estimate)
        WidgetSync.refresh()
        if inTime == nil {
            return .result(dialog: "Logged \(meal.title). The calories will follow in the app.")
        }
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
        let context = IntentStore.container.mainContext, question = self.question
        let asking = Task { () -> String in
            do { return try await AskSource.ask(question, context: context, notify: false, persist: false).answer } catch { return error.localizedDescription }
        }
        guard let answer = await Patience.wait(20, for: asking) else {
            asking.cancel()
            return .result(dialog: "That one takes longer than Siri waits. Ask it in the app, under Ask.")
        }
        return .result(dialog: "\(answer)")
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
        case ask
        case capture
    }

    /// Where to go next; the home screens watch it and clear it once they've gone there.
    var target: Target?
    /// State for links arriving while a workout screen is open.
    private var linkSwitch = WorkoutLinkSwitch<Target>()
    /// State for links arriving while a form with unsaved changes is open.
    private var formLinkSwitch = WorkoutLinkSwitch<Target>()
    /// Link that arrived while a workout is on screen; `WorkoutView` asks before leaving.
    var confirmDuringWorkout: Target? { linkSwitch.confirming }
    /// Link that arrived while an edited form is open; the form asks before discarding.
    var confirmDuringForm: Target? { formLinkSwitch.confirming }
    /// The list Quick capture should open on (from a list widget); it clears it once shown.
    var captureList: String?
    /// Opened from the Control: the keyboard comes up by itself, ready to type or dictate.
    var captureTyping = false
    /// Renewals a link brought, for Dues to show before adding any.
    var dueImport: [DueDraft]?

    static func title(for target: Target) -> String {
        switch target {
        case .module(let m): m.title
        case .ask: "Ask"
        case .capture: "Quick capture"
        }
    }

    static func route(_ target: Target, wouldLeave: Bool = true, navigate: (Target) -> Void) {
        let opensGym = target == .module(.gym)
        let workoutDecision = WorkoutLinkPolicy.decide(
            workoutOnScreen: StaleWorkout.onScreen != nil,
            isLiveWorkout: StaleWorkout.liveOnScreen,
            opensGym: opensGym
        )
        if workoutDecision == .stayInWorkout {
            clearExtras(unlessFor: target)
            return
        }
        if wouldLeave, ModalState.shared.unsavedCount > 0 {
            clearExtras(unlessFor: target)
            shared.formLinkSwitch.ask(target)
            return
        }
        switch workoutDecision {
        case .openNow:
            navigate(target)
        case .stayInWorkout:
            clearExtras(unlessFor: target)
        case .askToLeave:
            clearExtras(unlessFor: target)
            shared.linkSwitch.ask(target)
        }
    }

    private static func clearExtras(unlessFor target: Target) {
        if target != .capture {
            shared.captureList = nil
            shared.captureTyping = false
        }
        if target != .module(.dues) { shared.dueImport = nil }
    }

    private func dropExtras() {
        captureList = nil
        captureTyping = false
        dueImport = nil
    }

    func confirmLeaveDuringWorkout(now: Date = .now) {
        _ = linkSwitch.confirmLeave(now: now)
    }

    func dialogDismissedDuringWorkout() {
        if linkSwitch.dialogDismissed() {
            dropExtras()
        }
    }

    func flushAfterWorkout(now: Date = .now) {
        let result = linkSwitch.flush(now: now)
        if result.expired {
            dropExtras()
        }
        if let next = result.target {
            target = next
        }
    }

    func cancelWorkoutSwitch() {
        _ = linkSwitch.cancel()
        dropExtras()
    }

    func confirmLeaveDuringForm(now: Date = .now) {
        _ = formLinkSwitch.confirmLeave(now: now)
    }

    func dialogDismissedDuringForm() {
        if formLinkSwitch.dialogDismissed() {
            dropExtras()
        }
    }

    func flushAfterForm(now: Date = .now) {
        let result = formLinkSwitch.flush(now: now)
        if result.expired {
            dropExtras()
        }
        if let next = result.target {
            target = next
        }
    }

    func cancelFormSwitch() {
        _ = formLinkSwitch.cancel()
        dropExtras()
    }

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
            shared.captureTyping = key == nil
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
        AppShortcut(intent: CaptureIntent(), phrases: ["Capture in \(.applicationName)", "Note in \(.applicationName)", "Log something in \(.applicationName)", "Tell \(.applicationName)"],
                    shortTitle: "Say it once", systemImageName: "text.bubble.fill")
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
