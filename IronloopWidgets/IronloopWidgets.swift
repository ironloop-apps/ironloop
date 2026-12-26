import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct IronloopWidgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        MedsWidget()
        HabitsWidget()
        ListWidget()
        GymWidget()
        DuesWidget()
        CountdownWidget()
        AirWidget()
        MealsWidget()
        RestActivityWidget()
        if #available(iOS 18.0, *) {
            TookMedsControl()
            CaptureControl()
            WorkoutControl()
        }
    }
}

// MARK: - Timeline

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

/// Reads the app's snapshot and redraws at dose times, half an hour after (late) and midnight.
struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry { SnapshotEntry(date: .now, snapshot: .preview) }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: .now, snapshot: WidgetStore.read() ?? .preview))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let now = Date()
        guard let s = WidgetStore.read() else {
            completion(Timeline(entries: [SnapshotEntry(date: now, snapshot: nil)], policy: .after(now.addingTimeInterval(3600))))
            return
        }
        let entries = s.refreshDates(from: now).map { SnapshotEntry(date: $0, snapshot: s) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct ListEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    let listKey: String?
}

struct ListProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ListEntry { ListEntry(date: .now, snapshot: .preview, listKey: "todo") }

    func snapshot(for configuration: PickListIntent, in context: Context) async -> ListEntry {
        ListEntry(date: .now, snapshot: WidgetStore.read() ?? .preview, listKey: configuration.list?.id)
    }

    func timeline(for configuration: PickListIntent, in context: Context) async -> Timeline<ListEntry> {
        let entry = ListEntry(date: .now, snapshot: WidgetStore.read(), listKey: configuration.list?.id)
        return Timeline(entries: [entry], policy: .never)
    }
}

/// Picks the right size from the environment; shows a set-up note until the app has run.
struct SnapshotView<Content: View>: View {
    let entry: SnapshotEntry
    @ViewBuilder let content: (WidgetSnapshot, Date, WidgetFamily) -> Content
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let s = entry.snapshot { content(s, entry.date, family) } else { WidgetSetUpView() }
    }
}

// MARK: - Widgets

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "today", provider: SnapshotProvider()) { e in
            SnapshotView(entry: e) { TodayWidgetView(snapshot: $0, date: $1, family: $2) }
        }
        .configurationDisplayName("Today")
        .description("Meds, workout, habits, bills and lists at a glance.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct MedsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "meds", provider: SnapshotProvider()) { e in
            SnapshotView(entry: e) { MedsWidgetView(snapshot: $0, date: $1, family: $2) }
        }
        .configurationDisplayName("Meds")
        .description("Your next dose. Tick it off without opening the app.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct HabitsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "habits", provider: SnapshotProvider()) { e in
            SnapshotView(entry: e) { HabitsWidgetView(snapshot: $0, date: $1, family: $2) }
        }
        .configurationDisplayName("Habits")
        .description("Today's habits. Tap one to tick it.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct ListWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "list", intent: PickListIntent.self, provider: ListProvider()) { e in
            ListEntryView(entry: e)
        }
        .configurationDisplayName("List")
        .description("To-do, Shopping or any Capture list. Tap the circle when it's done.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct ListEntryView: View {
    let entry: ListEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let s = entry.snapshot { ListWidgetView(snapshot: s, listKey: entry.listKey, family: family) } else { WidgetSetUpView() }
    }
}

struct GymWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "gym", provider: SnapshotProvider()) { e in
            SnapshotView(entry: e) { s, _, family in GymWidgetView(snapshot: s, family: family) }
        }
        .configurationDisplayName("Workout")
        .description("Your next workout, or the one in progress.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

struct DuesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "dues", provider: SnapshotProvider()) { e in
            SnapshotView(entry: e) { DuesWidgetView(snapshot: $0, date: $1, family: $2) }
        }
        .configurationDisplayName("Dues")
        .description("Card bills and renewals coming up.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
    }
}

struct CountdownWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "countdown", provider: SnapshotProvider()) { e in
            SnapshotView(entry: e) { CountdownWidgetView(snapshot: $0, date: $1, family: $2) }
        }
        .configurationDisplayName("Countdown")
        .description("Days to the next thing you're looking forward to.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct AirWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "air", provider: SnapshotProvider()) { e in
            SnapshotView(entry: e) { AirWidgetView(snapshot: $0, date: $1, family: $2) }
        }
        .configurationDisplayName("Air")
        .description("Air quality and weather where you are.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

struct MealsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "meals", provider: SnapshotProvider()) { e in
            SnapshotView(entry: e) { MealsWidgetView(snapshot: $0, date: $1, family: $2) }
        }
        .configurationDisplayName("Meals")
        .description("What's planned next and what you've had today.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

// MARK: - Rest timer Live Activity

struct RestActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestAttributes.self) { ctx in
            RestLockScreenView(workout: ctx.attributes.workout, state: ctx.state, over: ctx.isStale)
                .widgetURL(WidgetLink.open("gym"))
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(ctx.isStale ? "Rest over" : "Rest", systemImage: ctx.isStale ? "bell.fill" : "timer")
                        .font(.headline)
                        .foregroundStyle(.orange)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    restTimer(ctx.state.ends).font(.title2.bold().monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 8) {
                        Text(ctx.state.next).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 4)
                        if !ctx.isStale {
                            Button(intent: RestAddTimeIntent(seconds: 15)) {
                                Text("+15s").font(.caption.weight(.semibold).monospacedDigit())
                            }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .tint(.orange)
                        }
                        Button(intent: RestSkipIntent()) {
                            Text(ctx.isStale ? "Done" : "Skip").font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .tint(.orange)
                    }
                }
            } compactLeading: {
                Image(systemName: "timer").foregroundStyle(.orange)
            } compactTrailing: {
                restTimer(ctx.state.ends).monospacedDigit().frame(maxWidth: 44)
            } minimal: {
                Image(systemName: "timer").foregroundStyle(.orange)
            }
            .widgetURL(WidgetLink.open("gym"))
            .keylineTint(.orange)
        }
    }

    private func restTimer(_ ends: Date) -> Text {
        let now = Date()
        return Text(timerInterval: now...max(ends, now), countsDown: true)
    }
}

// MARK: - Control Center

@available(iOS 18.0, *)
struct TookMedsControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "control.meds") {
            ControlWidgetButton(action: TakeDueMedsIntent()) {
                Label("Took my meds", systemImage: "pills.fill")
            }
        }
        .displayName("Took my meds")
        .description("Marks the doses due now as taken.")
    }
}

@available(iOS 18.0, *)
struct CaptureControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "control.capture") {
            ControlWidgetButton(action: OpenIronloopIntent("ironloop://capture")) {
                Label("Quick capture", systemImage: "plus.circle.fill")
            }
        }
        .displayName("Quick capture")
        .description("Opens Capture with the keyboard up: say what you did and it's logged.")
    }
}

@available(iOS 18.0, *)
struct WorkoutControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "control.workout") {
            ControlWidgetButton(action: OpenIronloopIntent("ironloop://open/gym")) {
                Label("Workout", systemImage: "dumbbell.fill")
            }
        }
        .displayName("Workout")
        .description("Opens today's workout.")
    }
}

// MARK: - Placeholder data for the widget gallery

extension WidgetSnapshot {
    static var preview: WidgetSnapshot {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        func at(_ h: Int, _ m: Int = 0) -> Date { cal.date(bySettingHour: h, minute: m, second: 0, of: today) ?? today }
        var s = WidgetSnapshot()
        s.hasMeds = true
        s.doses = [
            Dose(medID: UUID(), name: "Vitamin D", amount: "1 tablet", time: at(9), taken: true),
            Dose(medID: UUID(), name: "Metformin", amount: "500 mg", time: at(21)),
        ]
        s.gym = Gym(hasPlan: true, title: "Full body A", exercises: ["Goblet Squat", "Dumbbell Bench Press", "Lat Pulldown"], minutes: 40,
                    reason: "Legs and Core not worked in 6 days")
        s.habits = [HabitItem(id: UUID(), name: "Read", symbol: "book.fill", weekdays: [], doneDays: [today]),
                    HabitItem(id: UUID(), name: "Walk", symbol: "figure.walk", weekdays: [], doneDays: [])]
        s.dues = [Due(id: UUID(), name: "Credit card", symbol: "creditcard.fill", due: today.addingTimeInterval(3 * 86400), paid: false, amount: 12000)]
        s.meals = Meals(items: [
            .init(id: UUID(), slot: "Breakfast", title: "Poha", date: at(9), eaten: true, kcal: 310, protein: 7),
            .init(id: UUID(), slot: "Dinner", title: "Dal and rice", date: at(20), eaten: false, kcal: 520, protein: 18),
        ], kcalTarget: 2000)
        s.countdowns = [CountdownItem(id: UUID(), title: "Holiday", symbol: "airplane", date: today.addingTimeInterval(12 * 86400), since: false, yearly: false)]
        s.lists = [ListItems(key: "todo", name: "To-do", symbol: "checklist",
                             items: [.init(id: UUID(), text: "Renew passport"), .init(id: UUID(), text: "Call the bank")])]
        return s
    }
}
