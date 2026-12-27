import SwiftData
import SwiftUI

/// Claude drafts the empty slots; nothing is planned until you add it.
struct MealPlanSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [MealProfile]
    @Query private var recipes: [Recipe]
    @Query private var upcoming: [Meal]

    private struct Draft: Identifiable {
        let id = UUID()
        var place: MealLogic.Place
        var planned: ServerAPI.PlannedMeal
        var keep = true
        var changing = false
    }

    @State private var start: Date
    @State private var days = 7
    @State private var slots: Set<MealSlot> = [.lunch, .dinner]
    @State private var request = ""
    @State private var drafts: [Draft] = []
    @State private var summary = ""
    @State private var working = false
    @State private var task: Task<Void, Never>?
    @State private var error: String?
    /// Why "Another idea" didn't work, shown where the person is looking.
    @State private var anotherError: String?
    @State private var saving = false
    @State private var isVisible = false
    /// The last day of the plan just added, whose shopping comes next.
    @State private var added: (meals: Int, through: Date)?

    private let tint = Module.meals.tint
    private let cal = Calendar.current

    init(from day: Date) {
        let today = Calendar.current.startOfDay(for: .now)
        _start = State(initialValue: max(day, today))
        _upcoming = Query(filter: #Predicate<Meal> { $0.date >= today })
    }

    private var places: [MealLogic.Place] {
        MealLogic.empty(days: MealLogic.days(days, from: start), slots: MealSlot.allCases.filter(slots.contains), meals: upcoming.map(\.facts))
    }

    var body: some View {
        if let added {
            MealShoppingSheet(planned: added.meals, through: added.through)
        } else {
            planner
        }
    }

    private var planner: some View {
        NavigationStack {
            Form {
                if drafts.isEmpty { setup } else { review }
            }
            .tint(tint)
            .navigationTitle(drafts.isEmpty ? "Plan ahead" : "Draft plan")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(!drafts.isEmpty || working)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { task?.cancel(); dismiss() }
                        .shortcut(.cancelAction, when: anotherError == nil)
                }
                if !drafts.isEmpty {
                    ToolbarItem(placement: .confirmationAction) {
                        let n = drafts.filter(\.keep).count
                        Button("Add \(n)") { add() }
                            .fontWeight(.semibold)
                            .disabled(n == 0 || drafts.contains(where: \.changing))
                            .shortcut(.save, when: anotherError == nil)
                            .accessibilityIdentifier("plan.add")
                    }
                }
            }
            .onAppear {
                isVisible = true
                if let p = profiles.first { slots = Set(p.planSlots) }
                restoreOrResume()
            }
            .onDisappear { isVisible = false }
            .alert("Couldn't find another idea", isPresented: Binding(get: { anotherError != nil }, set: { if !$0 { anotherError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(anotherError ?? "")
            }
        }
        .unsavedFormGuard(!drafts.isEmpty, canAsk: anotherError == nil) { task?.cancel(); dismiss() }
    }

    // MARK: Before

    @ViewBuilder
    private var setup: some View {
        let count = places.count
        Section {
            DatePicker("From", selection: $start, in: cal.startOfDay(for: .now)..., displayedComponents: .date)
            Picker("Days", selection: $days) {
                Text("3 days").tag(3)
                Text("5 days").tag(5)
                Text("Week").tag(7)
            }
            .pickerStyle(.segmented)
        } footer: {
            if let last = MealLogic.days(days, from: start).last {
                Text("Until \(last.formatted(.dateTime.weekday(.wide).day().month(.wide))).").accessibilityIdentifier("plan.until")
            }
        }
        Section {
            ForEach(MealSlot.allCases) { s in
                Toggle(s.title, isOn: Binding(get: { slots.contains(s) }, set: { if $0 { slots.insert(s) } else { slots.remove(s) } }))
            }
        } footer: {
            Text(count == 0 ? "Nothing to fill: those meals are already planned." : "\(count) meal\(count == 1 ? "" : "s") to fill. What you've already planned stays.")
        }
        Section("Anything to keep in mind?") {
            TextField("Quick dinners, eating out on Friday, use up the spinach…", text: $request, axis: .vertical)
                .lineLimit(2...5)
                .accessibilityIdentifier("plan.request")
        }
        Section {
            Button {
                task = Task { await draft() }
            } label: {
                HStack {
                    Spacer()
                    if working {
                        ProgressView().padding(.trailing, 6)
                        Text("Drafting, about 20 seconds")
                    } else {
                        CenteredLabel(title: "Draft a plan", symbol: "sparkles").fontWeight(.semibold)
                    }
                    Spacer()
                }
            }
            .disabled(working || count == 0)
            .accessibilityIdentifier("plan.draft")
        } footer: {
            if working {
                CarryOnNote()
            } else if let error {
                Text(error).foregroundStyle(.orange)
            } else {
                Text("Uses your recipes and kitchen stock first, and avoids what you've had in the last few days. Sends your meals, targets, medicines, allergies and conditions to Claude through your server.")
            }
        }
    }

    // MARK: After

    @ViewBuilder
    private var review: some View {
        Section {
            Text(summary)
        } footer: {
            if let error { Text(error).foregroundStyle(.orange) } else { Text("Untick what you don't want, or ask for another idea.") }
        }
        let grouped = Dictionary(grouping: drafts.indices) { drafts[$0].place.day }
        ForEach(grouped.keys.sorted(), id: \.self) { day in
            Section(day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))) {
                ForEach(grouped[day]!, id: \.self) { i in row(i) }
            }
        }
    }

    private func row(_ i: Int) -> some View {
        let d = drafts[i], p = d.planned
        return HStack(alignment: .top, spacing: 12) {
            Button { drafts[i].keep.toggle() } label: {
                Image(systemName: d.keep ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(d.keep ? tint : .secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    // The row keeps its old size; only the tap area grows.
                    .padding(.horizontal, -10).padding(.vertical, -10)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(d.keep ? "Leave out \(p.title)" : "Keep \(p.title)")
            VStack(alignment: .leading, spacing: 3) {
                Text(d.place.slot.title).font(.caption.weight(.semibold)).foregroundStyle(tint)
                Text(p.title).foregroundStyle(d.keep ? .primary : .secondary)
                let n = MealLogic.line(minutes: p.minutes, MealNutrition(kcal: p.kcal, protein: p.protein_g))
                if !n.isEmpty { Text(n).font(.footnote).foregroundStyle(.secondary) }
                if let ahead = p.ahead, !ahead.isEmpty { Label(ahead, systemImage: "hourglass").font(.footnote).foregroundStyle(.secondary) }
                if !p.note.isEmpty { Text(p.note).font(.footnote).foregroundStyle(.secondary) }
                if !p.caution.isEmpty { Label(p.caution, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange) }
            }
            Spacer(minLength: 4)
            if d.changing {
                ProgressView()
            } else {
                Button { Task { await another(d.id) } } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .padding(.horizontal, -10).padding(.vertical, -10)
                }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Another idea instead of \(p.title)")
            }
        }
    }

    private func draft() async {
        Keyboard.close()
        let wanted = places
        working = true
        error = nil
        defer { working = false }
        let p = MealProfile.current(context)
        p.planSlots = Array(slots)
        try? context.save()
        do {
            let r = try await ServerAPI.planMeals(request: request, context: MealContext.build(context, places: wanted))
            guard isVisible else { return }
            _ = AnswerCenter.shared.takeFinished(kind: .mealPlan)
            let made = wanted.compactMap { place in find(place, r).map { Draft(place: place, planned: $0) } }
            guard !made.isEmpty else { error = "No plan came back. Try again."; return }
            summary = r.summary
            withAnimation { drafts = made }
        } catch {
            guard isVisible else { return }
            self.error = error.localizedDescription
        }
    }

    private func another(_ id: UUID) async {
        guard let i = drafts.firstIndex(where: { $0.id == id }) else { return }
        let place = drafts[i].place
        drafts[i].changing = true
        let others = drafts.map(\.planned.title).joined(separator: ", ")
        do {
            let r = try await ServerAPI.planMeals(
                request: "\(request.prefix(900))\nOne different idea for this slot. Already in the plan, don't repeat: \(others.prefix(500))",
                context: MealContext.build(context, places: [place]),
                restorable: false)
            if let p = find(place, r) {
                if let i = drafts.firstIndex(where: { $0.id == id }) { drafts[i].planned = p; drafts[i].keep = true }
            } else {
                anotherError = "No other idea came back for this slot. Try again."
            }
        } catch {
            anotherError = error.localizedDescription
        }
        if let i = drafts.firstIndex(where: { $0.id == id }) { drafts[i].changing = false }
    }

    private func restoreOrResume() {
        guard drafts.isEmpty, !working else { return }
        if let record = AnswerCenter.shared.takeFinished(kind: .mealPlan),
           let data = record.responseData,
           let r = try? ServerAPI.decodeResponse(data: data, statusCode: 200) as ServerAPI.MealPlanDraft {
            applyRestored(r)
            return
        }
        guard let pending = AnswerCenter.shared.inProgress(kind: .mealPlan) else { return }
        working = true
        error = nil
        task = Task {
            defer { working = false }
            do {
                let data = try await AnswerCenter.shared.resume(record: pending)
                guard isVisible else { return }
                let r: ServerAPI.MealPlanDraft = try ServerAPI.decodeResponse(data: data, statusCode: 200)
                AnswerCenter.shared.consumeFinished(id: pending.id)
                applyRestored(r)
            } catch is CancellationError {
            } catch {
                guard isVisible else { return }
                self.error = error.localizedDescription
            }
        }
    }

    private func applyRestored(_ r: ServerAPI.MealPlanDraft) {
        let made = r.meals.compactMap { p -> Draft? in
            guard !p.title.isEmpty,
                  let slot = MealSlot(rawValue: p.slot),
                  let day = AskStamp.parse(day: p.date) else { return nil }
            return Draft(place: MealLogic.Place(day: day, slot: slot), planned: p)
        }
        guard !made.isEmpty else { error = "No plan came back. Try again."; return }
        summary = r.summary
        withAnimation { drafts = made }
    }

    private func find(_ place: MealLogic.Place, _ r: ServerAPI.MealPlanDraft) -> ServerAPI.PlannedMeal? {
        r.meals.first { $0.slot == place.slot.rawValue && $0.date == AskStamp.day(place.day) && !$0.title.isEmpty }
    }

    private func add() {
        guard !saving else { return }
        saving = true
        let people = profiles.first?.people ?? 1
        var n = 0
        for d in drafts where d.keep {
            guard let m = MealActions.meal(from: d.planned, places: [d.place], people: people, recipes: recipes) else { continue }
            context.insert(m)
            n += 1
        }
        try? context.save()
        guard n > 0, let last = drafts.filter(\.keep).map(\.place.day).max() else { return dismiss() }
        withAnimation { added = (n, last) }
    }
}

/// Everything the coming meals need that isn't in the kitchen or on the list yet.
struct MealShoppingSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var upcoming: [Meal]
    @State private var days = 7
    @State private var skipped: Set<String> = []
    @State private var lines: [MealLogic.ShopLine] = []
    @State private var added: Int?
    /// Opened from a plan just added: how many meals that were, and its last day.
    private let plan: (meals: Int, through: Date)?

    private let tint = Module.meals.tint

    init() { self.init(plan: nil) }
    init(planned meals: Int, through: Date) { self.init(plan: (meals, through)) }

    private init(plan: (meals: Int, through: Date)?) {
        self.plan = plan
        let today = Calendar.current.startOfDay(for: .now)
        _upcoming = Query(filter: #Predicate<Meal> { !$0.eaten && $0.date >= today }, sort: \Meal.date)
    }

    private var planned: [Meal] {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: last) ?? .now
        return upcoming.filter { $0.date < end }
    }

    private var last: Date { plan?.through ?? MealLogic.days(days, from: .now).last ?? .now }

    var body: some View {
        let meals = planned
        NavigationStack {
            List {
                Section {
                    if let plan {
                        Label("\(plan.meals) meal\(plan.meals == 1 ? "" : "s") planned", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .accessibilityIdentifier("shopping.planned")
                    } else {
                        Picker("Days", selection: $days) {
                            Text("3 days").tag(3)
                            Text("Week").tag(7)
                            Text("2 weeks").tag(14)
                        }
                        .pickerStyle(.segmented)
                    }
                } footer: {
                    Text("What \(meals.count) planned meal\(meals.count == 1 ? " needs" : "s need"), from today until \(last.formatted(.dateTime.weekday(.wide).day().month(.wide))).")
                }
                if let added {
                    Section { Label("\(added) added to your Shopping list", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                } else if lines.isEmpty {
                    Section {
                        Text(meals.isEmpty ? "Nothing planned yet." : "You have everything, or it's already on your Shopping list.").foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        ForEach(lines) { l in
                            let on = !skipped.contains(l.id)
                            Button { if on { skipped.insert(l.id) } else { skipped.remove(l.id) } } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? tint : .secondary)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(l.name.prefix(1).uppercased() + l.name.dropFirst()).foregroundStyle(Color.primary)
                                        Text(l.meals.joined(separator: ", ")).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Text(l.amount).foregroundStyle(.secondary).monospacedDigit()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    } footer: {
                        Text("Leaves out what your home cabinet has and what's already on the list.")
                    }
                }
            }
            .tint(tint)
            .navigationTitle("Shopping")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(added == nil && plan == nil ? "Cancel" : "Done") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                if added == nil, !lines.isEmpty {
                    ToolbarItem(placement: .confirmationAction) {
                        let chosen = lines.filter { !skipped.contains($0.id) }
                        Button("Add \(chosen.count)") {
                            added = chosen.filter { Shopping.add($0.entry, context: context) }.count
                        }
                        .fontWeight(.semibold)
                        .disabled(chosen.isEmpty)
                        .keyboardShortcut(.save)
                        .accessibilityIdentifier("shopping.add")
                    }
                }
            }
            .onAppear(perform: refresh)
            .onChange(of: days) { _, _ in added = nil; refresh() }
            .onChange(of: upcoming.count) { _, _ in if added == nil { refresh() } }
        }
    }

    private func refresh() { lines = MealActions.shopping(for: planned, context: context) }
}
