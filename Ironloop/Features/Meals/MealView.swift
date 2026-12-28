import SwiftData
import SwiftUI

/// One meal: correct the food, the numbers or when it was.
struct MealView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Bindable var meal: Meal
    @Query private var recipes: [Recipe]
    @State private var deleting = false
    @State private var repeated = false
    @State private var writing = false
    @State private var written: Recipe?
    @State private var recipeError: String?

    private let tint = Module.meals.tint
    private var estimator: MealEstimator { .shared }

    var body: some View {
        let _ = DayClock.shared.now
        let items = meal.items
        Form {
            Section {
                TextField("Meal", text: $meal.title, axis: .vertical)
                    .font(.headline)
                    .accessibilityIdentifier("meal.title")
                Picker("Meal", selection: $meal.slot) {
                    ForEach(MealSlot.allCases) { Text($0.title).tag($0) }
                }
                DatePicker("When", selection: $meal.date)
                Stepper("Cooking for \(meal.servings)", value: Binding(get: { max(1, meal.servings) }, set: cookFor), in: 1...40)
                    .accessibilityIdentifier("meal.servings")
                let time = RecipeLogic.duration(recipes.first { $0.id == meal.recipeID }?.minutes ?? meal.minutes)
                if !meal.eaten, !time.isEmpty {
                    LabeledContent("Takes", value: time).accessibilityIdentifier("meal.time")
                }
                if let r = recipes.first(where: { $0.id == meal.recipeID }) {
                    NavigationLink { RecipeView(recipe: r, cookingFor: max(1, meal.servings)) } label: { Label("Open the recipe", systemImage: "book.closed") }
                        .accessibilityIdentifier("meal.recipe")
                    RewriteRecipeButton(recipe: r, dish: meal.title, people: max(1, meal.servings)) { new in
                        guard meal.modelContext != nil, !meal.isDeleted else { return }
                        meal.recipeID = new.id
                        meal.minutes = new.minutes ?? meal.minutes
                        try? context.save()
                        written = new
                    }
                } else {
                    Button { Task { await writeRecipe() } } label: {
                        HStack {
                            Label(writing ? "Writing a recipe" : "Write me a recipe", systemImage: "book.closed")
                            if writing { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(writing || meal.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("meal.writeRecipe")
                }
            } footer: {
                if writing {
                    CarryOnNote()
                } else if let recipeError {
                    Text(recipeError).foregroundStyle(.orange)
                }
            }
            if !meal.eaten {
                Section {
                    Button("I had this", systemImage: "checkmark.circle.fill") {
                        withAnimation { MealActions.markEaten(meal, context: context) }
                    }
                    .fontWeight(.semibold)
                    .disabled(MealLogic.isAfterToday(meal.date))
                    .accessibilityIdentifier("meal.eaten")
                }
            }
            if !items.isEmpty {
                Section("Food") {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, i in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(i.name)
                                if !i.amount.isEmpty { Text(i.amount).font(.footnote).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 1) {
                                if let k = i.kcal { Text("\(MealLogic.number(k)) kcal").foregroundStyle(Color.secondary).monospacedDigit() }
                                if let p = i.protein { Text("\(MealLogic.number(p)) g protein").font(.footnote).foregroundStyle(Color.secondary).monospacedDigit() }
                            }
                        }
                    }
                    .onDelete { idx in
                        var left = items
                        left.remove(atOffsets: idx)
                        meal.items = left
                        meal.nutrition = .of(left)
                    }
                }
            }
            Section {
                number("Calories", $meal.kcal, "kcal")
                number("Protein", $meal.protein, "g")
                number("Carbs", $meal.carbs, "g")
                number("Fat", $meal.fat, "g")
                if meal.kcal != nil {
                    Menu("Portion was different", systemImage: "chart.pie") {
                        Button("Half of it") { scale(0.5) }
                        Button("One and a half") { scale(1.5) }
                        Button("Double") { scale(2) }
                    }
                }
                Button {
                    estimator.estimate(meal, context: context)
                } label: {
                    HStack {
                        Label(meal.kcal == nil ? "Estimate" : "Estimate again", systemImage: "sparkles")
                        if estimator.working.contains(meal.id) { Spacer(); ProgressView() }
                    }
                }
                .disabled(estimator.working.contains(meal.id) || meal.title.isEmpty)
                .accessibilityIdentifier("meal.estimate")
            } header: {
                Text(meal.eaten ? "Total" : "Per person")
            } footer: {
                if let f = estimator.failed[meal.id] {
                    Text(f).foregroundStyle(.orange)
                } else {
                    Text(meal.assumed.isEmpty ? "Estimates, not measurements. Tap a number to change it." : meal.assumed + " Tap a number to change it.")
                }
            }
            let buy = meal.ingredients
            if !buy.isEmpty {
                Section("Needs") {
                    ForEach(Array(buy.enumerated()), id: \.offset) { _, i in
                        LabeledContent(i.name, value: RecipeLogic.amount(.init(name: i.name, quantity: i.quantity, unit: i.unit, note: ""), base: 1, servings: 1))
                    }
                }
            }
            Section {
                TextField("Notes", text: $meal.notes, axis: .vertical)
                    .accessibilityIdentifier("meal.notes")
            }
            if meal.eaten {
                Section {
                    Button(repeated ? "Logged for today" : "Have it again today", systemImage: repeated ? "checkmark" : "arrow.counterclockwise") {
                        let again = meal.copy(slot: .at(.now), date: .now, eaten: true)
                        context.insert(again)
                        try? context.save()
                        MealEstimator.shared.fillIn(again, context: context)
                        repeated = true
                    }
                    .disabled(repeated)
                }
            }
            Section {
                Button("Delete meal", role: .destructive) { deleting = true }
                    .accessibilityIdentifier("meal.delete")
                    .confirmationDialog("Delete this meal?", isPresented: $deleting, titleVisibility: .visible) {
                        Button("Delete", role: .destructive) { close() }
                    }
            }
        }
        .tint(tint)
        .navigationTitle(meal.eaten ? meal.slot.title : "Planned \(meal.slot.title.lowercased())")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $written) { RecipeView(recipe: $0, cookingFor: max(1, meal.servings)) }
        .onDisappear { try? context.save() }
    }

    /// Deleted only after this screen is gone: reading a deleted meal crashes.
    private func close() {
        let context = self.context, meal = self.meal
        dismiss()
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            context.delete(meal)
            try? context.save()
        }
    }

    /// Saved to Recipes and linked here, so shopping and cook mode work for this meal.
    private func writeRecipe() async {
        let dish = meal.title, linked = meal.recipeID
        writing = true
        recipeError = nil
        defer { writing = false }
        do {
            let r = try await ServerAPI.writeRecipe(dish: dish, people: max(1, meal.servings), context: MealContext.build(context))
            // deleted, renamed, or given a recipe meanwhile
            guard meal.modelContext != nil, !meal.isDeleted, meal.title == dish, meal.recipeID == linked else { return }
            guard !r.unreadable, !r.ingredients.isEmpty else { recipeError = "Couldn't write a recipe for that."; return }
            let recipe = Recipe(title: r.title.isEmpty ? dish : r.title)
            recipe.servings = max(1, r.servings ?? meal.servings)
            MealActions.fill(recipe, from: r)
            recipe.notes = RecipeLogic.notes("Written by Claude for \"\(dish)\". Check it reads right before you cook.", tips: r.tips)
            context.insert(recipe)
            meal.recipeID = recipe.id
            meal.minutes = recipe.minutes ?? meal.minutes
            try? context.save()
            written = recipe
        } catch {
            recipeError = error.localizedDescription
        }
    }

    private func number(_ title: String, _ value: Binding<Double?>, _ unit: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            NumberField("–", value: value, decimals: 0)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 80)
                .accessibilityLabel(title)
            Text(unit).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
        }
    }

    /// What it needs is listed for everyone eating, so it follows the number.
    private func cookFor(_ n: Int) {
        let f = Double(n) / Double(max(1, meal.servings))
        meal.ingredients = meal.ingredients.map { MealIngredient(name: $0.name, quantity: $0.quantity.map { $0 * f }, unit: $0.unit) }
        meal.servings = n
    }

    private func scale(_ f: Double) {
        meal.nutrition = meal.nutrition.scaled(f)
        meal.items = meal.items.map { i in
            let n = MealNutrition(kcal: i.kcal, protein: i.protein, carbs: i.carbs, fat: i.fat).scaled(f)
            return MealItem(name: i.name, amount: i.amount.isEmpty ? "" : "\(RecipeLogic.fraction(f)) × \(i.amount)", kcal: n.kcal, protein: n.protein, carbs: n.carbs, fat: n.fat)
        }
    }
}

/// What suggestions and plans should keep in mind.
struct MealProfileSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [MealProfile]
    @Query private var cards: [EmergencyInfo]

    @State private var diet = ""
    @State private var dislikes = ""
    @State private var people = 1
    @State private var kcal: Int?
    @State private var protein: Int?
    @State private var kitchen: Set<String> = []
    @State private var kitchenNotes = ""
    @State private var confirmDiscard = false
    @State private var saving = false
    @State private var loaded = false
    @State private var initial: Snapshot?

    private struct Snapshot: Equatable {
        let diet: String
        let dislikes: String
        let people: Int
        let kcal: Int?
        let protein: Int?
        let kitchen: Set<String>
        let kitchenNotes: String
    }

    private var currentSnapshot: Snapshot {
        Snapshot(diet: diet, dislikes: dislikes, people: people, kcal: kcal, protein: protein, kitchen: kitchen, kitchenNotes: kitchenNotes)
    }

    private var hasChanges: Bool { initial.map { currentSnapshot != $0 } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    WrapLayout(spacing: 8) {
                        ForEach(Kitchen.choices, id: \.name) { c in chip(c.name, c.symbol) }
                        // From a later version of the app on your other device.
                        ForEach(Kitchen.others(than: initial?.kitchen ?? []), id: \.self) { chip($0, "frying.pan") }
                    }
                    .padding(.vertical, 4)
                    TextField("Cast iron tawa, half an hour at most on weekdays…", text: $kitchenNotes, axis: .vertical)
                        .accessibilityIdentifier("profile.kitchenNotes")
                } header: { Text("Your kitchen") } footer: {
                    Text("Ideas, plans and recipes use only what you have, with its own settings and times.")
                }
                Section {
                    TextField("Vegetarian, no eggs on Tuesdays…", text: $diet, axis: .vertical).accessibilityIdentifier("profile.diet")
                } header: { Text("How you eat") }
                Section("Don't suggest") {
                    TextField("Mushrooms, very spicy food…", text: $dislikes, axis: .vertical)
                }
                Section {
                    Stepper("Cooking for \(people)", value: $people, in: 1...12)
                }
                Section {
                    target("Calories", $kcal, "kcal")
                    target("Protein", $protein, "g")
                } header: { Text("Daily targets") } footer: { Text("Optional. Leave empty to only keep a record.") }
                Section {
                    LabeledContent("Allergies", value: (EmergencyInfo.merged(cards)?.allergies).flatMap { $0.isEmpty ? nil : $0 } ?? "None entered")
                } footer: {
                    Text("From your Emergency card. Claude avoids these and warns about likely sources, but always check labels and ask yourself.")
                }
            }
            .navigationTitle("Kitchen and diet")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(hasChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorCancelButton(hasChanges: hasChanges, confirming: $confirmDiscard) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .fontWeight(.semibold)
                        .shortcut(.save, when: !confirmDiscard)
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if let p = profiles.first {
                    diet = p.diet; dislikes = p.dislikes; people = p.people; kcal = p.kcalTarget; protein = p.proteinTarget
                    kitchen = Set(p.kitchenRaw); kitchenNotes = p.kitchenNotes
                }
                initial = currentSnapshot
            }
        }
        .unsavedFormGuard(hasChanges, canAsk: !confirmDiscard) { dismiss() }
        .tint(Module.meals.tint)
    }

    private func chip(_ name: String, _ symbol: String) -> some View {
        let on = kitchen.contains(name)
        return Button { if on { kitchen.remove(name) } else { kitchen.insert(name) } } label: {
            // The same size on and off: nothing moves under the finger.
            CenteredLabel(title: name, symbol: symbol)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(on ? Color.white : Color.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(on ? AnyShapeStyle(Module.meals.tint) : AnyShapeStyle(Color(.tertiarySystemFill)), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("profile.kitchen.\(name)")
    }

    private func target(_ title: String, _ value: Binding<Int?>, _ unit: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            NumberField("None", value: value).multilineTextAlignment(.trailing).frame(width: 90)
                .accessibilityLabel("\(title) target")
            Text(unit).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
        }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        let p = MealProfile.current(context)
        // Also when yours only arrived from the other device after this opened empty.
        let edits = FormEdits(was: initial, now: currentSnapshot)
        if edits.changed(\.diet) { p.diet = diet.trimmingCharacters(in: .whitespacesAndNewlines) }
        if edits.changed(\.dislikes) { p.dislikes = dislikes.trimmingCharacters(in: .whitespacesAndNewlines) }
        if edits.changed(\.people) { p.people = people }
        if edits.changed(\.kcal) { p.kcalTarget = kcal.flatMap { $0 > 0 ? $0 : nil } }
        if edits.changed(\.protein) { p.proteinTarget = protein.flatMap { $0 > 0 ? $0 : nil } }
        if edits.changed(\.kitchen) { p.kitchenRaw = Kitchen.sorted(kitchen) }
        if edits.changed(\.kitchenNotes) { p.kitchenNotes = kitchenNotes.trimmingCharacters(in: .whitespacesAndNewlines) }
        p.updatedAt = .now
        try? context.save()
        dismiss()
    }
}
