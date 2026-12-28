import SwiftData
import SwiftUI

@Model
final class Countdown {
    var id: UUID = UUID()
    var title: String = ""
    var date: Date = Date()
    /// Counts up from `date` ("days since") instead of down to it.
    var since: Bool = false
    var symbol: String = "star.fill"
    var createdAt: Date = Date()
    /// Birthdays, anniversaries: moves to next year once the day has passed.
    var yearly: Bool = false
    /// Where `date` was written, see `DayZone`. Nil from older versions.
    var zone: String?
    /// 29 February, for a yearly date that began on it, see `CountdownLogic.anchor(of:)`. Nil from older versions.
    var anchor: Int?

    init(title: String, date: Date, since: Bool = false, symbol: String = "star.fill") {
        self.title = title
        self.date = date
        self.since = since
        self.symbol = symbol
        self.zone = DayZone.current
    }

    private var datesIn: String? { zone ?? DayZone.remembered(before: createdAt) }

    /// An old countdown gets its zone when it is written to: the one it was made in, or home if you are there and its
    /// date begins at midnight. Otherwise it is left open until that is known: this can be a trip.
    private func settleZone() {
        guard zone == nil else { return }
        zone = datesIn ?? (DayZone.home == DayZone.current && DayZone.isMidnight(date, in: DayZone.current) ? DayZone.current : nil)
    }

    /// The day in `date`, wherever you are now. What is shown and counted, never `date` itself.
    var day: Date {
        get { DayZone.here(date, from: datesIn) }
        set {
            guard newValue != day else { return }
            settleZone()
            date = DayZone.day(newValue, in: zone)
        }
    }
}

struct CountdownsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Countdown.date) private var items: [Countdown]
    @State private var adding = false
    @State private var editing: Countdown?
    @State private var deleting: Countdown?
    @State private var isFront = false

    private let tint = Module.countdowns.tint
    private var upcoming: [Countdown] { items.filter { !$0.since && CountdownLogic.days(to: $0.day) >= 0 } }
    private var since: [Countdown] { items.filter(\.since).sorted { $0.day > $1.day } }
    private var past: [Countdown] { items.filter { !$0.since && CountdownLogic.days(to: $0.day) < 0 }.reversed() }

    var body: some View {
        let _ = DayClock.shared.now
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if items.isEmpty {
                    emptyState
                } else {
                    if let next = upcoming.first { hero(next) }
                    if upcoming.count > 1 { group("Coming up", Array(upcoming.dropFirst())) }
                    if !since.isEmpty { group("Days since", since) }
                    if !past.isEmpty { group("Done", past) }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableColumn()
        }
        .moduleBackground()
        .navigationTitle("Countdowns")
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .onAppear {
            if CloudSync.caughtUp { CountdownLogic.rollYearly(context: context) }
            isFront = true
        }
        .onDisappear { isFront = false }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { adding = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add countdown")
                    .accessibilityIdentifier("countdowns.add")
            }
        }
        .sheet(isPresented: $adding) { CountdownEditView(item: nil) }
        .sheet(item: $editing) { CountdownEditView(item: $0) }
        .focusedSceneValue(
            \.newItemAction,
            isFront && !adding && editing == nil && deleting == nil
                ? CommandAction(title: "New countdown") { adding = true }
                : nil
        )
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            IconBadge(symbol: Module.countdowns.symbol, tint: tint, size: 72)
            Text("Something to look forward to?").font(.title2.bold())
            Text("Count down to trips and events, or count up from things — days since your last haircut, since you started the gym.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button { adding = true } label: {
                Text("Add one").font(.headline).padding(.horizontal, 24).padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    private func hero(_ c: Countdown) -> some View {
        let days = CountdownLogic.days(to: c.day)
        return Button { editing = c } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: c.symbol).font(.title2)
                    Spacer()
                    Text(c.day, format: .dateTime.day().month(.wide).year()).font(.subheadline.weight(.medium)).opacity(0.85)
                }
                Spacer(minLength: 18)
                Text(days == 0 ? "Today" : "\(days)")
                    .font(.system(size: 72, weight: .bold, design: .rounded))
                    .contentTransition(.numericText())
                Text(days == 0 ? c.title : "day\(days == 1 ? "" : "s") until \(c.title)")
                    .font(.title3.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(22)
            .frame(maxWidth: .infinity, minHeight: 220, alignment: .leading)
            .background(
                LinearGradient(colors: [tint, .pink.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 28, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    private func group(_ title: String, _ list: [Countdown]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.bold()).padding(.leading, 4)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                ForEach(list) { c in
                    Button { editing = c } label: { tile(c) }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if c.since {
                                // "Days since" things repeat: one press instead of editing the date.
                                Button("Did it today", systemImage: "arrow.counterclockwise") {
                                    c.day = Calendar.current.startOfDay(for: .now)
                                    try? context.save()
                                }
                            }
                            Button("Edit", systemImage: "pencil") { editing = c }
                            Button("Delete", systemImage: "trash", role: .destructive) { deleting = c }
                        }
                        .confirmationDialog(
                            "Delete \(c.title)?",
                            isPresented: Binding(
                                get: { deleting === c },
                                set: { if !$0 && deleting === c { deleting = nil } }
                            ),
                            titleVisibility: .visible
                        ) {
                            Button("Delete", role: .destructive) {
                                deleting = nil
                                context.delete(c)
                                try? context.save()
                            }
                        }
                }
            }
        }
    }

    private func tile(_ c: Countdown) -> some View {
        let days = CountdownLogic.days(to: c.day)
        let d = abs(days)
        return VStack(alignment: .leading, spacing: 8) {
            IconBadge(symbol: c.symbol, tint: tint, size: 36)
            Text(c.since ? "\(d)" : (days == 0 ? "Today" : "\(d)"))
                .font(.system(size: 34, weight: .bold, design: .rounded))
            Text(c.title).font(.subheadline.weight(.semibold)).lineLimit(2)
            Text(c.since ? "day\(d == 1 ? "" : "s") since \(c.day.formatted(.dateTime.day().month(.abbreviated)))"
                         : (days < 0 ? CountdownLogic.label(days: days, since: false) : c.day.formatted(.dateTime.day().month(.abbreviated).year())))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct CountdownEditView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let item: Countdown?

    @State private var title = ""
    @State private var date = Calendar.current.date(byAdding: .day, value: 30, to: .now) ?? .now
    @State private var since = false
    @State private var yearly = false
    /// Once you flip the switch yourself, the title stops guessing it.
    @State private var yearlyTouched = false
    @State private var symbol = "airplane"
    @State private var confirmDelete = false
    @State private var confirmDiscard = false
    @State private var saving = false
    @State private var loaded = false
    @State private var initial: Snapshot?

    private struct Snapshot: Equatable {
        let title: String
        let dateDay: Date
        let since: Bool
        let yearly: Bool
        let symbol: String
    }

    private var currentSnapshot: Snapshot {
        Snapshot(
            title: title,
            dateDay: Calendar.current.startOfDay(for: date),
            since: since,
            yearly: yearly,
            symbol: symbol
        )
    }

    private var hasChanges: Bool { initial.map { currentSnapshot != $0 } ?? false }

    private let symbols = ["airplane", "gift.fill", "birthday.cake.fill", "heart.fill", "star.fill", "graduationcap.fill",
                           "scissors", "dumbbell.fill", "car.fill", "house.fill", "party.popper.fill", "calendar"]
    private var tint: Color { Module.countdowns.tint }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("e.g. Goa trip", text: $title)
                        .font(.title3.weight(.semibold))
                        .accessibilityIdentifier("countdown.title")
                    Picker("Type", selection: $since) {
                        Text("Days until").tag(false)
                        Text("Days since").tag(true)
                    }
                    .pickerStyle(.segmented)
                    // "Days since" is always in the past or today.
                    DatePicker(since ? "Since" : "Date", selection: $date,
                               in: Date.distantPast...(since ? Date.now : Date.distantFuture), displayedComponents: .date)
                    if !since {
                        Toggle("Repeats every year", isOn: Binding(get: { yearly }, set: { yearly = $0; yearlyTouched = true }))
                            .accessibilityIdentifier("countdown.yearly")
                    }
                }
                .onChange(of: since) { _, on in
                    if on, date > .now { date = .now }
                }
                .onChange(of: title) { _, t in
                    if !yearlyTouched, item == nil { yearly = CountdownLogic.looksYearly(t) }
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
                if item != nil {
                    Section {
                        Button("Delete", role: .destructive) { confirmDelete = true }
                            .confirmationDialog("Delete \(title)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) {
                                    if let item { context.delete(item) }
                                    try? context.save()
                                    dismiss()
                                }
                            }
                    }
                }
            }
            .tint(tint)
            .navigationTitle(item == nil ? "New countdown" : "Edit")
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
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                        .shortcut(.save, when: !confirmDelete && !confirmDiscard)
                        .accessibilityIdentifier("countdown.save")
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if let item {
                    title = item.title
                    date = item.day
                    since = item.since
                    yearly = item.yearly
                    yearlyTouched = true
                    symbol = item.symbol
                }
                initial = currentSnapshot
            }
        }
        .unsavedFormGuard(hasChanges, canAsk: !confirmDelete && !confirmDiscard) { dismiss() }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        let live = context.still(item)
        // Deleted on another device, and nothing changed here: it stays deleted.
        if item != nil, live == nil, !hasChanges { return dismiss() }
        let edits = FormEdits(was: live == nil ? nil : initial, now: currentSnapshot)
        let target = live ?? {
            let c = Countdown(title: title, date: date)
            context.insert(c)
            return c
        }()
        if edits.changed(\.title) { target.title = title.trimmingCharacters(in: .whitespaces) }
        if edits.changed(\.dateDay) || edits.changed(\.since) || edits.changed(\.yearly) {
            target.day = date
            target.since = since
            target.yearly = yearly && !since
            target.anchor = target.yearly ? CountdownLogic.anchor(of: date) : nil
            if target.yearly { target.day = CountdownLogic.nextYearly(date, anchor: target.anchor) }
        }
        if edits.changed(\.symbol) { target.symbol = symbol }
        try? context.save()
        dismiss()
    }
}

extension CountdownLogic {
    /// Rolls every passed yearly countdown forward. Run when the app comes forward.
    @MainActor
    static func rollYearly(context: ModelContext) {
        let items = (try? context.fetch(FetchDescriptor<Countdown>(predicate: #Predicate { $0.yearly && !$0.since }))) ?? []
        var changed = false
        for c in items {
            let next = nextYearly(c.day, anchor: c.anchor)
            if next != c.day { c.day = next; changed = true }
        }
        if changed { try? context.save() }
    }
}
