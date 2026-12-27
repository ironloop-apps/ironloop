import SwiftData
import SwiftUI

/// Type it, repeat something you have often, or pick a recipe. Saving is instant; the estimate
/// arrives afterwards. On a future day the same sheet plans instead of logging.
struct MealAddSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var recent: [Meal]
    @Query(sort: \Recipe.title) private var recipes: [Recipe]
    @Query private var profiles: [MealProfile]

    @State private var text = ""
    @State private var slot: MealSlot
    @State private var slotPicked = false
    /// Your own answer to "had it or planning it", when it could be either.
    @State private var had: Bool?
    @State private var confirmDiscard = false
    @State private var saving = false
    @FocusState private var focused: Bool

    private var hasChanges: Bool {
        !typed.isEmpty || slot != initialSlot || planning != initialPlanning
    }

    private let day: Date
    private let initialSlot: MealSlot
    private let initialPlanning: Bool
    private let tint = Module.meals.tint

    init(place: MealLogic.Place) {
        day = place.day
        initialSlot = place.slot
        initialPlanning = MealLogic.intent(slot: place.slot, day: place.day).planned
        _slot = State(initialValue: place.slot)
        let from = Date.now.addingTimeInterval(-90 * 86400)
        _recent = Query(filter: #Predicate<Meal> { $0.eaten && $0.date >= from }, sort: \Meal.date, order: .reverse)
    }

    /// Planned: a later day, or a meal later today unless you already had it.
    private var planning: Bool {
        let guess = MealLogic.intent(slot: slot, day: day)
        return guess.unsure ? !(had ?? !guess.planned) : guess.planned
    }

    /// A meal you had was not in the future, whatever its usual hour.
    private var date: Date {
        let at = MealLogic.time(slot: slot, day: day)
        return planning ? at : min(at, .now)
    }
    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var matches: [Recipe] {
        let found = typed.isEmpty ? recipes.filter { $0.favourite || $0.timesCooked > 0 } : recipes.filter { $0.title.localizedCaseInsensitiveContains(typed) }
        return Array((found.isEmpty && typed.isEmpty ? recipes : found).prefix(6))
    }

    private var repeats: [MealLogic.Repeat] {
        let facts = recent.map(\.facts)
        var all = MealLogic.repeats(facts, slot: slot, limit: typed.isEmpty ? 8 : 40)
        // Nothing for this meal yet, or you're searching: any other time of day will do.
        if all.isEmpty || !typed.isEmpty {
            var known = Set(all.map { MealLogic.key($0.latest.title) })
            all += MealSlot.allCases.filter { $0 != slot }.flatMap { MealLogic.repeats(facts, slot: $0, limit: typed.isEmpty ? 2 : 40) }
                .filter { known.insert(MealLogic.key($0.latest.title)).inserted }
        }
        return typed.isEmpty ? all : Array(all.filter { $0.latest.title.localizedCaseInsensitiveContains(typed) }.prefix(5))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(planning ? "What will you have?" : "What did you have?", text: $text, axis: .vertical)
                        .lineLimit(1...4)
                        .focused($focused)
                        .accessibilityIdentifier("meal.text")
                    Picker("Meal", selection: Binding(get: { slot }, set: { slot = $0; slotPicked = true })) {
                        ForEach(MealSlot.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowSeparator(.hidden)
                    if MealLogic.intent(slot: slot, day: day).unsure {
                        Picker("Had it or planning it", selection: Binding(get: { !planning }, set: { had = $0 })) {
                            Text("Had it").tag(true)
                            Text("Planning it").tag(false)
                        }
                        .pickerStyle(.segmented)
                        .listRowSeparator(.hidden)
                        .accessibilityIdentifier("meal.had")
                    }
                } header: {
                    Text(day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                } footer: {
                    Text(ServerConfig.isConfigured
                        ? "Amounts help: \"2 parathas, a bowl of curd\". Calories and protein are estimated by Claude after you save."
                        : "Connect your server in Settings to get calorie and protein estimates.")
                }
                let again = repeats
                if !again.isEmpty {
                    Section("Have often") {
                        ForEach(again) { r in
                            Button { repeatMeal(r) } label: { row(r.latest.title, MealLogic.line(r.latest.nutrition), "arrow.counterclockwise") }
                                .accessibilityIdentifier("meal.repeat.\(r.latest.title)")
                        }
                    }
                }
                if !matches.isEmpty {
                    Section("Recipes") {
                        ForEach(matches) { r in
                            Button { use(r) } label: { row(r.title, RecipeLogic.duration(r.minutes), "book.closed") }
                                .accessibilityIdentifier("meal.recipe.\(r.title)")
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .tint(tint)
            .navigationTitle(planning ? "Plan a meal" : "Log a meal")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(hasChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorCancelButton(hasChanges: hasChanges, confirming: $confirmDiscard) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(planning ? "Plan" : "Log") { save() }
                        .fontWeight(.semibold)
                        .disabled(typed.isEmpty)
                        .shortcut(.save, when: !confirmDiscard)
                        .accessibilityIdentifier("meal.save")
                }
            }
            .onAppear {
                if repeats.isEmpty { focused = true }
            }
        }
        .unsavedFormGuard(hasChanges, canAsk: !confirmDiscard) { dismiss() }
    }

    private func row(_ title: String, _ sub: String, _ symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).foregroundStyle(Color.primary)
                if !sub.isEmpty { Text(sub).font(.footnote).foregroundStyle(Color.secondary) }
            }
            Spacer()
        }
        .contentShape(Rectangle())
    }

    private func save() {
        guard !saving, !typed.isEmpty else { return }
        saving = true
        let m = Meal(title: typed, slot: slot, date: date, eaten: !planning)
        m.servings = max(1, profiles.first?.people ?? 1)
        context.insert(m)
        try? context.save()
        if ServerConfig.isConfigured { MealEstimator.shared.estimate(m, context: context, adoptSlot: !slotPicked && !planning) }
        dismiss()
    }

    private func repeatMeal(_ r: MealLogic.Repeat) {
        guard !saving, let old = recent.first(where: { $0.id == r.latest.id }) else { return }
        saving = true
        let m = old.copy(slot: slot, date: date, eaten: !planning)
        context.insert(m)
        try? context.save()
        MealEstimator.shared.fillIn(m, context: context)
        dismiss()
    }

    private func use(_ r: Recipe) {
        guard !saving else { return }
        saving = true
        // Numbers from the last time you had it, if there are any.
        let last = recent.first { $0.recipeID == r.id && $0.kcal != nil }
        let m = Meal(title: r.title, slot: slot, date: date, eaten: !planning)
        m.recipeID = r.id
        m.minutes = r.minutes
        m.servings = max(1, profiles.first?.people ?? 1)
        if let last {
            m.nutrition = last.nutrition
            m.itemsData = last.itemsData
        }
        context.insert(m)
        try? context.save()
        if last == nil, ServerConfig.isConfigured { MealEstimator.shared.estimate(m, context: context) }
        dismiss()
    }
}

/// From a recipe: pick the day and the meal.
struct PlanRecipeSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let recipe: Recipe
    @State var servings: Int
    @State private var day = Date.now
    @State private var slot = MealSlot.dinner
    @State private var confirmDiscard = false
    @State private var saving = false
    @State private var loaded = false
    @State private var initial: Snapshot?

    private struct Snapshot: Equatable {
        let day: Date
        let slot: MealSlot
        let servings: Int
    }

    private var currentSnapshot: Snapshot {
        Snapshot(day: Calendar.current.startOfDay(for: day), slot: slot, servings: servings)
    }

    private var hasChanges: Bool { initial.map { currentSnapshot != $0 } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Day", selection: $day, in: Date.now..., displayedComponents: .date)
                Picker("Meal", selection: $slot) {
                    ForEach(MealSlot.allCases) { Text($0.title).tag($0) }
                }
                Stepper("Serves \(servings)", value: $servings, in: 1...40)
            }
            .navigationTitle("Plan \(recipe.title)")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(hasChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorCancelButton(hasChanges: hasChanges, confirming: $confirmDiscard) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Plan") { save() }
                        .fontWeight(.semibold)
                        .shortcut(.save, when: !confirmDiscard)
                        .accessibilityIdentifier("recipe.plan.save")
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                initial = currentSnapshot
            }
        }
        .unsavedFormGuard(hasChanges, canAsk: !confirmDiscard) { dismiss() }
        .tint(Module.meals.tint)
    }

    private func save() {
        guard !saving else { return }
        saving = true
        let m = Meal(title: recipe.title, slot: slot, date: MealLogic.time(slot: slot, day: day), eaten: false)
        m.recipeID = recipe.id
        m.minutes = recipe.minutes
        m.servings = servings
        context.insert(m)
        try? context.save()
        if ServerConfig.isConfigured { MealEstimator.shared.estimate(m, context: context) }
        dismiss()
    }
}
