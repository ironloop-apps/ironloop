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

    init(title: String, date: Date, since: Bool = false, symbol: String = "star.fill") {
        self.title = title
        self.date = date
        self.since = since
        self.symbol = symbol
    }
}

enum CountdownLogic {
    /// Whole days between today and the date: positive in the future.
    static func days(to date: Date, from now: Date = .now, calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }

    /// A yearly date that has passed moves to its next occurrence (29 Feb lands on 28 Feb).
    static func nextYearly(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        var d = date
        var n = 0
        while calendar.startOfDay(for: d) < today, n < 200,
              let next = calendar.date(byAdding: .year, value: 1, to: d) {
            d = next
            n += 1
        }
        return d
    }

    /// Titles that are almost always yearly.
    static func looksYearly(_ title: String) -> Bool {
        let t = title.lowercased()
        return ["birthday", "bday", "anniversary", "diwali", "holi", "christmas", "new year"].contains { t.contains($0) }
    }

    /// Rolls every passed yearly countdown forward. Run when the app comes forward.
    @MainActor
    static func rollYearly(context: ModelContext) {
        let items = (try? context.fetch(FetchDescriptor<Countdown>(predicate: #Predicate { $0.yearly && !$0.since }))) ?? []
        var changed = false
        for c in items {
            let next = nextYearly(c.date)
            if next != c.date { c.date = next; changed = true }
        }
        if changed { try? context.save() }
    }

    static func label(days: Int, since: Bool) -> String {
        if since { return days == 0 ? "Today" : "\(abs(days)) day\(abs(days) == 1 ? "" : "s") ago" }
        switch days {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case ..<0: return "\(-days) day\(days == -1 ? "" : "s") ago"
        default: return "in \(days) days"
        }
    }
}

struct CountdownsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Countdown.date) private var items: [Countdown]
    @State private var adding = false
    @State private var editing: Countdown?

    private let tint = Module.countdowns.tint
    private var upcoming: [Countdown] { items.filter { !$0.since && CountdownLogic.days(to: $0.date) >= 0 } }
    private var since: [Countdown] { items.filter(\.since).sorted { $0.date > $1.date } }
    private var past: [Countdown] { items.filter { !$0.since && CountdownLogic.days(to: $0.date) < 0 }.reversed() }

    var body: some View {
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
        }
        .moduleBackground()
        .navigationTitle("Countdowns")
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .onAppear { CountdownLogic.rollYearly(context: context) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { adding = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add countdown")
                    .accessibilityIdentifier("countdowns.add")
            }
        }
        .sheet(isPresented: $adding) { CountdownEditView(item: nil) }
        .sheet(item: $editing) { CountdownEditView(item: $0) }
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
        let days = CountdownLogic.days(to: c.date)
        return Button { editing = c } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: c.symbol).font(.title2)
                    Spacer()
                    Text(c.date, format: .dateTime.day().month(.wide).year()).font(.subheadline.weight(.medium)).opacity(0.85)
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
                                    c.date = Calendar.current.startOfDay(for: .now)
                                    try? context.save()
                                }
                            }
                            Button("Edit", systemImage: "pencil") { editing = c }
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                context.delete(c)
                                try? context.save()
                            }
                        }
                }
            }
        }
    }

    private func tile(_ c: Countdown) -> some View {
        let days = CountdownLogic.days(to: c.date)
        return VStack(alignment: .leading, spacing: 8) {
            IconBadge(symbol: c.symbol, tint: tint, size: 36)
            Text(c.since ? "\(abs(days))" : (days == 0 ? "Today" : "\(abs(days))"))
                .font(.system(size: 34, weight: .bold, design: .rounded))
            Text(c.title).font(.subheadline.weight(.semibold)).lineLimit(2)
            Text(c.since ? "days since \(c.date.formatted(.dateTime.day().month(.abbreviated)))"
                         : (days < 0 ? CountdownLogic.label(days: days, since: false) : c.date.formatted(.dateTime.day().month(.abbreviated).year())))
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
                    DatePicker(since ? "Since" : "Date", selection: $date, displayedComponents: .date)
                    if !since {
                        Toggle("Repeats every year", isOn: Binding(get: { yearly }, set: { yearly = $0; yearlyTouched = true }))
                            .accessibilityIdentifier("countdown.yearly")
                    }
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
                    Section { Button("Delete", role: .destructive) { confirmDelete = true } }
                }
            }
            .tint(tint)
            .navigationTitle(item == nil ? "New countdown" : "Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("countdown.save")
                }
            }
            .confirmationDialog("Delete \(title)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if let item { context.delete(item) }
                    try? context.save()
                    dismiss()
                }
            }
            .onAppear {
                guard let item else { return }
                title = item.title
                date = item.date
                since = item.since
                yearly = item.yearly
                yearlyTouched = true
                symbol = item.symbol
            }
        }
    }

    private func save() {
        let target = item ?? {
            let c = Countdown(title: title, date: date)
            context.insert(c)
            return c
        }()
        target.title = title.trimmingCharacters(in: .whitespaces)
        target.date = date
        target.since = since
        target.yearly = yearly && !since
        if target.yearly { target.date = CountdownLogic.nextYearly(date) }
        target.symbol = symbol
        try? context.save()
        dismiss()
    }
}
