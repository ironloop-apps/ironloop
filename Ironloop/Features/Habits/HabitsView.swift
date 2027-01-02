import SwiftData
import SwiftUI
import UserNotifications

struct HabitsView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Habit> { !$0.archived }, sort: \Habit.createdAt) private var habits: [Habit]
    @Query private var checks: [HabitCheck]
    @Query private var undos: [HabitUndo]
    @State private var adding = false
    @State private var editing: Habit?
    @State private var isFront = false

    private let tint = Module.habits.tint
    private var today: Date { Calendar.current.startOfDay(for: .now) }

    private func done(_ habit: Habit) -> Set<Date> {
        Set(HabitCheck.standing(checks.filter { $0.habitID == habit.id }, undos).map(\.day))
    }

    private var dueToday: [Habit] { habits.filter { HabitLogic.isScheduled($0.weekdays, on: today) } }

    var body: some View {
        let _ = DayClock.shared.now
        ScrollView {
            VStack(spacing: 18) {
                RemindersOffNote()
                if habits.isEmpty {
                    emptyState
                } else {
                    if habits.contains(where: { $0.reminder != nil }) { PermissionNote(kind: .notifications) }
                    summary
                    SideBySide(spacing: 12) {
                        let ordered = HabitLogic.ordered(habits, weekdays: \.weekdays, isDoneToday: { done($0).contains(today) }, today: today)
                        ForEach(ordered) { habit in
                            HabitCard(habit: habit, done: done(habit), today: today, tint: tint,
                                      onToggle: { toggle(habit) }, onEdit: { editing = habit },
                                      onToggleDay: { toggle(habit, day: $0) })
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableColumn()
        }
        .moduleBackground()
        .navigationTitle("Habits")
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { adding = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add habit")
                    .accessibilityIdentifier("habits.add")
            }
        }
        .sheet(isPresented: $adding) { HabitEditView(habit: nil) }
        .sheet(item: $editing) { HabitEditView(habit: $0) }
        .onAppear { isFront = true }
        .onDisappear { isFront = false }
        .focusedSceneValue(
            \.newItemAction,
            isFront && !adding && editing == nil
                ? CommandAction(title: "New habit") { adding = true }
                : nil
        )
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            IconBadge(symbol: Module.habits.symbol, tint: tint, size: 72)
            Text("Build a habit").font(.title2.bold())
            Text("Pick a few small things to do daily — drink water, stretch, read 10 pages — and tick them off.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button { adding = true } label: {
                Text("Add a habit").font(.headline).padding(.horizontal, 24).padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
        }
        .padding(.top, 60)
    }

    private var summary: some View {
        let doneToday = dueToday.filter { done($0).contains(today) }.count
        return HStack(spacing: 18) {
            ZStack {
                Circle().stroke(.white.opacity(0.25), lineWidth: 9)
                Circle()
                    .trim(from: 0, to: dueToday.isEmpty ? 1 : CGFloat(doneToday) / CGFloat(dueToday.count))
                    .stroke(.white, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(doneToday)/\(dueToday.count)").font(.headline.monospacedDigit())
            }
            .frame(width: 74, height: 74)
            VStack(alignment: .leading, spacing: 4) {
                Text("TODAY").font(.caption.weight(.bold)).opacity(0.8)
                Text(doneToday == dueToday.count ? "All done" : "\(dueToday.count - doneToday) to go")
                    .font(.title2.bold())
                if let best = habits.map({ HabitLogic.streak(done: done($0), weekdays: $0.weekdays, created: $0.createdAt) }).max(), best > 1 {
                    Text("Best streak running: \(best) days").font(.subheadline).opacity(0.85)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(22)
        .background(
            LinearGradient(colors: [tint, .mint.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 28, style: .continuous)
        )
    }

    /// Ticks (or unticks) a day; past days can be fixed from the week strip.
    private func toggle(_ habit: Habit, day: Date? = nil) {
        let day = day ?? today
        guard day <= today else { return }
        withAnimation(.snappy) {
            HabitSync.set(habit.id, day: day, done: !done(habit).contains(day), context: context)
        }
        HabitNotifier.reschedule(context: context)
    }
}

private struct HabitCard: View {
    let habit: Habit
    let done: Set<Date>
    let today: Date
    let tint: Color
    let onToggle: () -> Void
    let onEdit: () -> Void
    var onToggleDay: (Date) -> Void = { _ in }

    private var isDone: Bool { done.contains(today) }
    private var scheduledToday: Bool { HabitLogic.isScheduled(habit.weekdays, on: today) }
    private var streak: Int { HabitLogic.streak(done: done, weekdays: habit.weekdays, created: habit.createdAt, today: today) }

    var body: some View {
        let _ = DayClock.shared.now
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Button(action: onEdit) { IconBadge(symbol: habit.symbol, tint: tint, size: 44) }
                    .buttonStyle(.plain)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Button(action: onEdit) {
                        HStack(spacing: 4) {
                            Text(habit.name).font(.headline).foregroundStyle(.primary)
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Edits this habit")
                    BreakdownButton(make: {
                        HabitLogic.breakdown(name: habit.name, done: done, weekdays: habit.weekdays, created: habit.createdAt, today: today)
                    }, tint: tint, id: "habit.streak.\(habit.name)") {
                        HStack(spacing: 4) {
                            Image(systemName: "flame.fill").foregroundStyle(streak > 0 ? .orange : .secondary)
                            Text(streak == 1 ? "1 day" : "\(streak) days")
                            if !scheduledToday { Text("· rest day") }
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                        }
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.top, 3)
                        .padding(.bottom, 8)
                        .padding(.trailing, 16)
                    }
                }
                Button(action: onToggle) {
                    Image(systemName: "checkmark")
                        .font(.title3.weight(.bold))
                        .frame(width: 48, height: 48)
                        .background(isDone ? tint : Color(.tertiarySystemFill), in: Circle())
                        .foregroundStyle(isDone ? .white : .secondary)
                }
                .buttonStyle(.plain)
                .sensoryFeedback(.success, trigger: isDone)
                .accessibilityLabel(isDone ? "Done today, tap to undo" : "Mark done today")
                .accessibilityIdentifier("habit.\(habit.name)")
            }
            WeekStrip(done: done, weekdays: habit.weekdays, today: today, tint: tint, name: habit.name, onTap: onToggleDay)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// Last seven days as dots: filled when done, ring when scheduled but missed, faint when off.
/// Tap a day to fix it when you forgot to tick it.
private struct WeekStrip: View {
    let done: Set<Date>
    let weekdays: [Int]
    let today: Date
    let tint: Color
    var name = ""
    var onTap: (Date) -> Void = { _ in }

    var body: some View {
        let _ = DayClock.shared.now
        let cal = Calendar.current
        let days = (0..<7).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
        HStack(spacing: 0) {
            ForEach(days, id: \.self) { day in
                let scheduled = HabitLogic.isScheduled(weekdays, on: day)
                let hit = done.contains(day)
                Button { onTap(day) } label: {
                    VStack(spacing: 5) {
                        Text(day.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(day == today ? tint : .secondary)
                        Circle()
                            .fill(hit ? tint : .clear)
                            .overlay(Circle().stroke(hit ? tint : (scheduled ? Color.secondary.opacity(0.4) : Color.secondary.opacity(0.12)), lineWidth: 2))
                            .frame(width: 18, height: 18)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .sensoryFeedback(.selection, trigger: hit)
                .accessibilityLabel(day.formatted(.dateTime.weekday(.wide)) + (hit ? ", done" : ", not done"))
                .accessibilityIdentifier("habitday.\(name).\(cal.dateComponents([.day], from: today, to: day).day ?? 0)")
            }
        }
    }
}

struct HabitEditView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let habit: Habit?

    @State private var name = ""
    @State private var symbol = "drop.fill"
    @State private var everyDay = true
    @State private var weekdays: Set<Int> = []
    @State private var remind = false
    @State private var reminder = MedEditView.date(minutes: 20 * 60)
    @State private var confirmDelete = false
    @State private var confirmDiscard = false
    @State private var saving = false
    @State private var loaded = false
    @State private var initial: Snapshot?

    private struct Snapshot: Equatable {
        let name: String
        let symbol: String
        let everyDay: Bool
        let weekdays: Set<Int>
        let remind: Bool
        let reminderMinutes: Int?
    }

    private var currentSnapshot: Snapshot {
        Snapshot(
            name: name,
            symbol: symbol,
            everyDay: everyDay,
            weekdays: weekdays,
            remind: remind,
            reminderMinutes: remind ? MedEditView.minutes(of: reminder) : nil
        )
    }

    private var hasChanges: Bool { initial.map { currentSnapshot != $0 } ?? false }

    private let symbols = ["drop.fill", "figure.walk", "figure.cooldown", "book.fill", "bed.double.fill", "leaf.fill",
                           "sun.max.fill", "brain.head.profile", "iphone.slash", "fork.knife", "pencil", "music.note"]
    private var tint: Color { Module.habits.tint }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("e.g. Drink 3 litres of water", text: $name)
                        .font(.title3.weight(.semibold))
                        .accessibilityIdentifier("habit.name")
                }
                Section("Icon") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 10) {
                        ForEach(symbols, id: \.self) { s in
                            Button { symbol = s } label: {
                                Image(systemName: s)
                                    .frame(width: 40, height: 40)
                                    .background(symbol == s ? tint : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .foregroundStyle(symbol == s ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("When") {
                    Toggle("Every day", isOn: $everyDay)
                    if !everyDay { WeekdayPicker(selection: $weekdays, tint: tint) }
                    Toggle("Remind me", isOn: $remind)
                    if remind { DatePicker("At", selection: $reminder, displayedComponents: .hourAndMinute) }
                }
                if habit != nil {
                    Section {
                        Button("Delete habit", role: .destructive) { confirmDelete = true }
                            .confirmationDialog("Delete \(name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) {
                                    if let habit {
                                        let id = habit.id
                                        try? context.delete(model: HabitCheck.self, where: #Predicate { $0.habitID == id })
                                        try? context.delete(model: HabitUndo.self, where: #Predicate { $0.habitID == id })
                                        context.delete(habit)
                                    }
                                    try? context.save()
                                    HabitNotifier.reschedule(context: context)
                                    dismiss()
                                }
                            } message: { Text("Its history is deleted too.") }
                    }
                }
            }
            .tint(tint)
            .navigationTitle(habit == nil ? "New habit" : "Edit habit")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(hasChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorCancelButton(hasChanges: hasChanges, confirming: $confirmDiscard, shortcutActive: !confirmDelete) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || (!everyDay && weekdays.isEmpty))
                        .shortcut(.save, when: !confirmDelete && !confirmDiscard)
                        .accessibilityIdentifier("habit.save")
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if let habit {
                    name = habit.name
                    symbol = habit.symbol
                    everyDay = habit.weekdays.isEmpty
                    weekdays = Set(habit.weekdays)
                    remind = habit.reminder != nil
                    if let r = habit.reminder { reminder = MedEditView.date(minutes: r) }
                }
                initial = currentSnapshot
            }
        }
        .unsavedFormGuard(hasChanges, canAsk: !confirmDelete && !confirmDiscard) { dismiss() }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        let live = context.still(habit)
        // Deleted on another device, and nothing changed here: it stays deleted.
        if habit != nil, live == nil, !hasChanges { return dismiss() }
        let edits = FormEdits(was: live == nil ? nil : initial, now: currentSnapshot)
        let target = live ?? {
            let h = Habit(name: name)
            context.insert(h)
            return h
        }()
        if edits.changed(\.name) { target.name = name.trimmingCharacters(in: .whitespaces) }
        if edits.changed(\.symbol) { target.symbol = symbol }
        if edits.changed(\.everyDay) || edits.changed(\.weekdays) { target.weekdays = everyDay ? [] : weekdays.sorted() }
        if edits.changed(\.remind) || edits.changed(\.reminderMinutes) { target.reminder = remind ? MedEditView.minutes(of: reminder) : nil }
        try? context.save()
        HabitNotifier.reschedule(context: context)
        dismiss()
    }
}

/// One-off nudges for the next week, only on the habit's days, with a Done button.
/// Today's nudge is dropped once the habit is ticked off.
enum HabitNotifier {
    private static let prefix = "habit-"
    static let budget = 12

    @MainActor
    static func reschedule(context: ModelContext, rebalanceCapture: Bool = true) {
        guard !ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return }
        // Reminders come from one device; the others stay quiet.
        guard DeviceSettings.remindersHere else { return Reminders.clearScheduled() }
        let habits = ((try? context.fetch(FetchDescriptor<Habit>())) ?? []).filter { !$0.archived && $0.reminder != nil }
        let today = Calendar.current.startOfDay(for: .now)
        let checks = HabitCheck.standing(from: today, context: context)
        let byID = Dictionary(habits.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let plan = ReminderPlan.habits(
            habits.map { .init(id: $0.id, weekdays: $0.weekdays, reminder: $0.reminder ?? 0) },
            doneToday: Set(checks.filter { $0.day == today }.map(\.habitID)), now: .now, budget: budget)
        let requests: [UNNotificationRequest] = plan.compactMap { item in
            let content = UNMutableNotificationContent()
            content.sound = .default
            content.threadIdentifier = "habits"
            if item.kind == .keepGoing {
                content.title = "Open Ironloop for more habit reminders"
                content.body = "Your habit reminders have reached the end of this batch. Open the app once to keep them coming."
            } else {
                guard let id = item.subject, let h = byID[id] else { return nil }
                content.title = h.name
                content.body = "Done? Tap and hold to tick it off."
                content.categoryIdentifier = Reminders.habitCategory
                // The day it's for, so "Done" tapped after midnight still ticks that day.
                content.userInfo = ["habit": id.uuidString, "slot": (item.slot ?? item.fireAt).timeIntervalSince1970, "zone": DayZone.current]
            }
            let fire = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: item.fireAt)
            return UNNotificationRequest(identifier: item.id, content: content,
                                         trigger: UNCalendarNotificationTrigger(dateMatching: fire, repeats: false))
        }
        PendingReminders.replace(prefix: prefix, with: requests)
        if rebalanceCapture { CaptureNotifier.reschedule(context: context) }
    }
}
