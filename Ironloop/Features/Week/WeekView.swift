import SwiftData
import SwiftUI

/// The Sunday check-in: one calm page with what the week was and one or two things worth doing next.
/// The numbers are counted here; the assistant only puts them into words, when there is one.
struct WeekView: View {
    @Environment(\.modelContext) private var context
    @State private var monday = WeekLogic.reported(.now)
    @State private var newest = WeekLogic.reported(.now)
    @State private var first: Date?
    @State private var page: WeekPage?
    @State private var words: String?
    @State private var writing = false
    @State private var sleep = SleepHealth.Access.none
    @State private var settingReminder = false
    /// Counted again after coming back from a module, where something may have been put right.
    @State private var visits = 0

    private let tint = Module.week.tint

    private struct Showing: Equatable {
        var monday: Date
        var visits: Int
        var clock: Date
    }

    var body: some View {
        let clock = DayClock.shared.now
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                weekPicker
                if let page { content(page) }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableColumn(720)
        }
        .moduleBackground()
        .navigationTitle(Module.week.title)
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .sheet(isPresented: $settingReminder) {
            WeekReminderSheet().presentationDetents([.medium])
        }
        .onAppear { visits += 1 }
        .onChange(of: clock) { _, now in moveOn(now) }
        .task(id: Showing(monday: monday, visits: visits, clock: clock)) { await count() }
    }

    // MARK: Which week

    private var weekPicker: some View {
        HStack {
            step("chevron.left", "The week before", by: -1).disabled(first.map { monday <= $0 } ?? true)
            Spacer()
            VStack(spacing: 2) {
                Text(WeekLogic.span(monday)).font(.headline)
                Text(caption).font(.footnote).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("week.span")
            Spacer()
            step("chevron.right", "The week after", by: 1).disabled(monday >= newest)
        }
    }

    private var caption: String {
        let weeks = GymCoach.days(from: monday, to: WeekClock.monday(of: .now), .current) / 7
        return weeks <= 0 ? "This week" : weeks == 1 ? "Last week" : "\(weeks) weeks ago"
    }

    private func step(_ symbol: String, _ label: String, by weeks: Int) -> some View {
        Button { withAnimation(.snappy) { monday = WeekClock.after(monday, weeks: weeks) } } label: {
            Image(systemName: symbol).font(.headline).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier(weeks < 0 ? "week.earlier" : "week.later")
    }

    /// Left open over Sunday: the page moves to the new week when it was on the newest one.
    private func moveOn(_ now: Date) {
        let latest = WeekLogic.reported(now)
        guard latest != newest else { return }
        if monday == newest { monday = latest }
        newest = latest
    }

    // MARK: The page

    @ViewBuilder
    private func content(_ page: WeekPage) -> some View {
        if page.isEmpty {
            Text("Nothing is logged for this week.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
                .accessibilityIdentifier("week.empty")
        } else {
            sentences
        }
        if !page.lines.isEmpty { numbers(page) }
        if !page.steps.isEmpty { next(page.steps) }
        if monday == newest { reminderLine }
    }

    @ViewBuilder
    private var sentences: some View {
        if let words, !words.isEmpty {
            Text(words)
                .font(.title3)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
                .transition(.opacity)
                .accessibilityIdentifier("week.sentences")
        } else if writing {
            HStack(spacing: 10) {
                ProgressView()
                Text("Putting it into words").font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
        }
    }

    private func numbers(_ page: WeekPage) -> some View {
        Card(padding: 6) {
            VStack(spacing: 0) {
                ForEach(page.lines) { line in
                    if line.id != page.lines.first?.id { Divider().padding(.leading, 66) }
                    WeekLineRow(line: line)
                }
                if sleep == .canAsk {
                    Divider().padding(.leading, 66)
                    Button { Task { await askSleep() } } label: {
                        Label("Add sleep from Apple Health", systemImage: "bed.double.fill")
                            .font(.subheadline)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 14)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("week.askSleep")
                }
            }
        }
    }

    private func next(_ steps: [WeekStep]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Worth doing next").font(.title3.bold()).padding(.leading, 4)
            Card(padding: 6) {
                VStack(spacing: 0) {
                    ForEach(steps) { s in
                        if s.id != steps.first?.id { Divider().padding(.leading, 66) }
                        WeekStepRow(step: s)
                    }
                }
            }
        }
    }

    private var reminderLine: some View {
        WeekReminderLine { settingReminder = true }
            .frame(maxWidth: .infinity)
    }

    // MARK: Counting

    private func count() async {
        let shown = monday
        writing = false
        var look = WeekSource.look(shown, context: context)
        if first == nil { first = WeekSource.first(context) }
        sleep = await SleepHealth.access()
        look.nights = await SleepHealth.nights(from: WeekClock.after(shown, weeks: -1), to: WeekClock.after(shown))
        guard !Task.isCancelled else { return }
        let new = WeekLogic.page(look)
        page = new
        words = WeekWords.known(new)
        guard shown == newest else { return }
        WeekNotifier.markSeen(shown)
        guard words == nil, !new.isEmpty else { return }
        writing = true
        let text = await WeekWords.write(new)
        guard !Task.isCancelled else { return }
        writing = false
        withAnimation { words = text }
    }

    private func askSleep() async {
        await SleepHealth.ask()
        visits += 1
    }
}

private struct WeekLineRow: View {
    let line: WeekLine

    private var module: Module? { Module(rawValue: line.area) }

    var body: some View {
        if let module {
            NavigationLink { ModuleScreen(module: module) } label: { row(module.symbol, module.tint, opens: true) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("week.line.\(line.area)")
        } else {
            row("bed.double.fill", .indigo, opens: false)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("week.line.\(line.area)")
        }
    }

    private func row(_ symbol: String, _ tint: Color, opens: Bool) -> some View {
        HStack(spacing: 14) {
            IconBadge(symbol: symbol, tint: tint, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(line.title).font(.footnote).foregroundStyle(.secondary)
                Text(line.value).font(.headline)
                if !line.detail.isEmpty { Text(line.detail).font(.footnote).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if opens { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

private struct WeekStepRow: View {
    let step: WeekStep

    var body: some View {
        if let module = Module(rawValue: step.area) {
            NavigationLink { ModuleScreen(module: module) } label: {
                HStack(spacing: 14) {
                    IconBadge(symbol: module.symbol, tint: module.tint, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.title).font(.headline)
                        Text(step.reason).font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens \(module.title)")
            .accessibilityIdentifier("week.step.\(step.area)")
        }
    }
}

// MARK: - The reminder

private struct WeekReminderLine: View {
    @AppStorage(WeekNotifier.onKey) private var on = true
    @AppStorage(WeekNotifier.minutesKey) private var minutes = WeekNotifier.usualMinutes
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(text, systemImage: on ? "bell" : "bell.slash").font(.footnote).frame(minHeight: 44)
        }
        .tint(.secondary)
        .accessibilityHint("Changes the Sunday reminder")
        .accessibilityIdentifier("week.reminder")
    }

    private var text: String { on ? "Sundays at \(MedLogic.timeLabel(minutes: minutes))" : "No Sunday reminder" }
}

/// Switch and time, on the page and in Settings.
struct WeekReminderRows: View {
    @AppStorage(WeekNotifier.onKey) private var on = true
    @AppStorage(WeekNotifier.minutesKey) private var minutes = WeekNotifier.usualMinutes

    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
        } set: { new in
            let c = Calendar.current.dateComponents([.hour, .minute], from: new)
            minutes = (c.hour ?? 19) * 60 + (c.minute ?? 0)
        }
    }

    var body: some View {
        Toggle("Sunday check-in reminder", isOn: $on)
            .accessibilityIdentifier("week.remind")
            .onChange(of: on) { WeekNotifier.reschedule() }
        if on {
            DatePicker("Sundays at", selection: time, displayedComponents: .hourAndMinute)
                .accessibilityIdentifier("week.remindAt")
                .onChange(of: minutes) { WeekNotifier.reschedule() }
        }
    }
}

private struct WeekReminderSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    WeekReminderRows()
                } footer: {
                    Text("One quiet notification without a sound. It doesn't come when you have already looked at the week.")
                }
                if DeviceSettings.remindersHere {
                    PermissionNote(kind: .notifications, plain: true)
                } else {
                    RemindersOffNote(plain: true)
                }
            }
            .navigationTitle("Reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold).keyboardShortcut(.save).accessibilityIdentifier("week.reminder.done")
                }
            }
        }
        .tint(Module.week.tint)
    }
}
