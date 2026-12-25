import SwiftData
import SwiftUI

/// Saved recipes. What you can make with what's in the home cabinet comes first.
struct RecipesView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Recipe.title) private var recipes: [Recipe]
    @Query private var cabinet: [CabinetItem]

    @State private var adding = false
    @State private var search = ""
    @State private var searching = false
    @State private var opened: Recipe?
    @State private var isFront = false

    private let tint = Module.recipes.tint

    private var stock: [String] {
        cabinet.filter { $0.kindRaw == CabinetKind.home.rawValue && $0.quantity > 0 }.map(\.name)
    }

    private var shown: [Recipe] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return recipes }
        return recipes.filter { r in
            r.title.localizedCaseInsensitiveContains(q) || r.ingredients.contains { $0.name.localizedCaseInsensitiveContains(q) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Button { adding = true } label: {
                    Label("Add a recipe", systemImage: "plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(tint, in: Capsule())
                        .foregroundStyle(.white)
                }
                .accessibilityIdentifier("recipes.add")
                .padding(.top, 4)

                if recipes.isEmpty {
                    Card {
                        Text("Paste a link, or photograph a cookbook page or a handwritten recipe. Ingredients and steps are pulled out for you, and what you're missing can go straight to the shopping list.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } else if shown.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    let ready = search.isEmpty ? shown.filter { !$0.ingredients.isEmpty && RecipeLogic.coverage($0.ingredients, have: stock) >= 0.8 } : []
                    if !ready.isEmpty { list("You can make", ready) }
                    let favs = search.isEmpty ? shown.filter { $0.favourite && !ready.contains($0) } : []
                    if !favs.isEmpty { list("Favourites", favs) }
                    // Each recipe shows once: the rest go under "Other recipes".
                    let rest = shown.filter { !ready.contains($0) && !favs.contains($0) }
                    if !rest.isEmpty {
                        list(!search.isEmpty ? "Results" : (ready.isEmpty && favs.isEmpty ? "All recipes" : "Other recipes"), rest)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableColumn()
        }
        .searchable(text: $search, isPresented: $searching, prompt: "Dish or ingredient")
        .searchKeyboardStaysDown()
        .moduleBackground()
        .navigationTitle("Recipes")
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .sheet(isPresented: $adding) {
            AddRecipeSheet { recipe in opened = recipe }
        }
        .navigationDestination(item: $opened) { r in RecipeView(recipe: r) }
        .onAppear { isFront = true }
        .onDisappear { isFront = false }
        .focusedSceneValue(
            \.newItemAction,
            isFront && !adding && opened == nil
                ? CommandAction(title: "New recipe") { adding = true }
                : nil
        )
        .focusedSceneValue(
            \.findAction,
            isFront && !adding && opened == nil
                ? CommandAction(title: "Search recipes") { SearchFocus.focus(isPresented: $searching) }
                : nil
        )
    }

    private func list(_ title: String, _ rows: [Recipe]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.bold()).padding(.leading, 4)
            Card(padding: 6) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                        Button {
                            Keyboard.close()
                            opened = r
                        } label: {
                            HStack(spacing: 14) {
                                IconBadge(symbol: r.favourite ? "star.fill" : "fork.knife", tint: tint, size: 36)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.title).font(.body.weight(.medium)).foregroundStyle(.primary)
                                    Text(line(r)).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("recipes.item.\(r.title)")
                        if i < rows.count - 1 { Divider().padding(.leading, 62) }
                    }
                }
            }
        }
    }

    private func line(_ r: Recipe) -> String {
        var parts: [String] = []
        if let m = r.minutes { parts.append("\(m) min") }
        let missing = RecipeLogic.missing(r.ingredients, have: stock).count
        if !r.ingredients.isEmpty { parts.append(missing == 0 ? "You have everything" : "\(missing) to buy") }
        if r.timesCooked > 0 { parts.append("cooked \(r.timesCooked)×") }
        return parts.joined(separator: " · ")
    }
}

/// Link, photo or typed. A link from the clipboard can be pasted with one tap.
struct AddRecipeSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let onAdded: (Recipe) -> Void

    @State private var link = ""
    @State private var reading = false
    @State private var task: Task<Void, Never>?
    @State private var error: String?
    @State private var scanning = false
    @State private var typing = false

    private let tint = Module.recipes.tint

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://…", text: $link)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("recipes.link")
                    HStack {
                        PasteButton(payloadType: String.self) { strings in
                            if let s = strings.first { link = s.trimmingCharacters(in: .whitespacesAndNewlines) }
                        }
                        .labelStyle(.titleAndIcon)
                        Spacer()
                        Button {
                            task = Task { await readLink() }
                        } label: {
                            if reading { ProgressView() } else { Text("Get recipe").fontWeight(.semibold) }
                        }
                        .disabled(!RecipeLogic.isLink(link) || reading)
                        .accessibilityIdentifier("recipes.fetch")
                    }
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(.orange)
                    }
                } header: {
                    Text("From a link")
                } footer: {
                    if reading {
                        CarryOnNote()
                    } else {
                        Text("Your server opens the page and keeps only the recipe.")
                    }
                }
                Section {
                    Button("Photo or screenshot", systemImage: "camera") { scanning = true }
                        .accessibilityIdentifier("recipes.photo")
                    Button("Type it in", systemImage: "square.and.pencil") { typing = true }
                        .accessibilityIdentifier("recipes.type")
                }
                .disabled(reading)
            }
            .tint(tint)
            .navigationTitle("Add a recipe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { task?.cancel(); dismiss() }
                        .shortcut(.cancelAction, when: !scanning && !typing)
                }
            }
            .interactiveDismissDisabled(reading)
            .sheet(isPresented: $scanning) {
                PhotoScanSheet(
                    title: "Scan a recipe",
                    hint: "Photograph the recipe, up to three pages or screenshots. Ingredients and method both need to be in frame.",
                    tint: tint,
                    maxSide: 2000
                ) { jpegs in
                    let r = try await ServerAPI.recipe(jpegs: jpegs)
                    guard !r.unreadable, !r.title.isEmpty else { return false }
                    finish(r, source: "")
                    return true
                }
            }
            .sheet(isPresented: $typing) {
                RecipeEditView(recipe: nil) { r in
                    dismiss()
                    onAdded(r)
                }
            }
        }
    }

    private func readLink() async {
        let page = link.trimmingCharacters(in: .whitespacesAndNewlines)
        error = nil
        reading = true
        defer { reading = false }
        do {
            let r = try await ServerAPI.recipe(url: page)
            guard !r.unreadable, !r.title.isEmpty else {
                error = "No recipe found on that page. Try a screenshot instead."
                return
            }
            finish(r, source: page)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func finish(_ r: ServerAPI.RecipeScan, source: String) {
        let recipe = Recipe(title: r.title)
        recipe.servings = max(1, r.servings ?? 1)
        recipe.minutes = r.minutes
        recipe.source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        recipe.ingredients = r.ingredients
        recipe.steps = r.steps
        context.insert(recipe)
        try? context.save()
        dismiss()
        onAdded(recipe)
    }
}

/// A recipe: servings scale every amount, missing items go to the shopping list in one tap.
struct RecipeView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Bindable var recipe: Recipe
    /// Amounts start scaled to this many, when opened from a meal.
    var cookingFor: Int?
    @Query private var cabinet: [CabinetItem]
    @Query private var profiles: [MealProfile]

    @State private var deleted = false
    @State private var servings = 1
    @State private var opened = false
    @State private var cooking = false
    @State private var editing = false
    @State private var planning = false
    @State private var altering = false
    @State private var altered: Recipe?
    @State private var added: Int?

    private let tint = Module.recipes.tint

    private var stock: [String] {
        cabinet.filter { $0.kindRaw == CabinetKind.home.rawValue && $0.quantity > 0 }.map(\.name)
    }

    /// Deleted only after this screen is gone: reading a deleted recipe crashes.
    private func close() {
        let context = self.context, recipe = self.recipe
        dismiss()
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            context.delete(recipe)
            try? context.save()
        }
    }

    var body: some View {
        let ingredients = recipe.ingredients
        let missing = RecipeLogic.missing(ingredients, have: stock)
        List {
            Section {
                Button { cooking = true } label: {
                    CenteredLabel(title: "Start cooking", symbol: "frying.pan.fill")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                .disabled(recipe.steps.isEmpty)
                .accessibilityIdentifier("recipe.cook")
            }
            Section {
                Button("Plan for a day", systemImage: "calendar.badge.plus") { planning = true }
                    .accessibilityIdentifier("recipe.plan")
                Button("Change this recipe", systemImage: "wand.and.stars") { altering = true }
                    .disabled(ingredients.isEmpty && recipe.steps.isEmpty)
                    .accessibilityIdentifier("recipe.alter")
                RewriteRecipeButton(recipe: recipe, people: servings) { new in
                    if new.id == recipe.id {
                        servings = new.servings
                        added = nil
                    } else {
                        altered = new
                    }
                }
            }
            Section {
                Stepper("Serves \(servings)", value: $servings, in: 1...40)
                    .accessibilityIdentifier("recipe.servings")
                ForEach(Array(ingredients.enumerated()), id: \.offset) { _, i in
                    let have = !missing.contains(i)
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: have ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(have ? .green : Color.secondary.opacity(0.5))
                            .font(.footnote)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(i.name.prefix(1).uppercased() + i.name.dropFirst())
                            if !i.note.isEmpty { Text(i.note).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        IngredientAmount(ingredient: i, base: recipe.servings, servings: servings)
                    }
                }
                if !missing.isEmpty {
                    Button {
                        var n = 0
                        for i in missing where Shopping.add(i.name, context: context) { n += 1 }
                        added = n
                    } label: {
                        Label(added.map { $0 == 0 ? "Already on your list" : "Added \($0) to shopping" } ?? "Add \(missing.count) missing to shopping",
                              systemImage: added == nil ? "cart.badge.plus" : "checkmark")
                    }
                    .disabled(added != nil)
                    .accessibilityIdentifier("recipe.shop")
                }
            } header: {
                Text("Ingredients")
            } footer: {
                if !stock.isEmpty { Text("Ticked: you seem to have it in your home cabinet.") }
            }
            Section("Method") {
                ForEach(Array(recipe.steps.enumerated()), id: \.offset) { n, s in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(n + 1)").font(.subheadline.bold()).foregroundStyle(tint).frame(width: 20)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(s.text)
                            if let m = s.minutes { HStack(spacing: 4) { Image(systemName: "timer").accessibilityHidden(true); Text("\(m) min") }.font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            if !recipe.notes.isEmpty {
                Section { Text(recipe.notes).font(.footnote).foregroundStyle(.secondary) }
            }
            if !recipe.source.isEmpty, let url = URL(string: recipe.source) {
                Section { Link("Original page", destination: url) }
            }
        }
        .navigationTitle(recipe.title)
        .navigationBarTitleDisplayMode(.inline)
        .tint(tint)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { recipe.favourite.toggle(); try? context.save() } label: {
                    Image(systemName: recipe.favourite ? "star.fill" : "star").foregroundStyle(tint)
                }
                .accessibilityLabel(recipe.favourite ? "Remove from favourites" : "Add to favourites")
                Button("Edit") { editing = true }
            }
        }
        .onAppear {
            // Once, so coming back from cooking keeps the number you picked. One portion unless
            // you've said you cook for more; the recipe's own number only sets the scale.
            guard !opened else { return }
            opened = true
            servings = max(1, cookingFor ?? profiles.first?.people ?? 1)
        }
        .fullScreenCover(isPresented: $cooking) {
            CookModeView(recipe: recipe, servings: servings)
        }
        .sheet(isPresented: $editing, onDismiss: { if deleted { close() } }) {
            RecipeEditView(recipe: recipe, onSaved: { if $0 !== recipe { altered = $0 } }, onDelete: { deleted = true })
        }
        .sheet(isPresented: $planning) {
            PlanRecipeSheet(recipe: recipe, servings: servings).presentationDetents([.medium])
        }
        .sheet(isPresented: $altering) {
            AlterRecipeSheet(recipe: recipe, servings: servings) { r in
                if r.id == recipe.id {
                    servings = r.servings
                    added = nil
                } else {
                    altered = r
                }
            }
        }
        .navigationDestination(item: $altered) { RecipeView(recipe: $0) }
    }
}

/// "200 g" with "about 1 cup" under it, when the other unit is known.
struct IngredientAmount: View {
    let ingredient: RecipeIngredient
    let base: Int
    let servings: Int

    var body: some View {
        let other = KitchenMeasure.other(ingredient, base: base, servings: servings)
        VStack(alignment: .trailing, spacing: 1) {
            Text(RecipeLogic.amount(ingredient, base: base, servings: servings)).font(.body.monospacedDigit())
            if !other.isEmpty { Text(other).font(.caption.monospacedDigit()) }
        }
        .foregroundStyle(Color.secondary)
        .multilineTextAlignment(.trailing)
    }
}

/// One step at a time, big, with the screen kept on and a timer where the step needs one.
struct CookModeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let recipe: Recipe
    let servings: Int

    @State private var index = 0
    @State private var timerEnds: Date?
    @State private var showIngredients = false

    private let tint = Module.recipes.tint

    var body: some View {
        let steps = recipe.steps
        NavigationStack {
            VStack(alignment: .leading, spacing: 24) {
                ProgressView(value: Double(index + 1), total: Double(max(steps.count, 1))).tint(tint)
                Text("Step \(index + 1) of \(steps.count)").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                if steps.indices.contains(index) {
                    ScrollView {
                        Text(steps[index].text)
                            .font(.system(size: 28, weight: .medium))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                // A running timer stays in view on every step: you go on while the dal cooks.
                timerView(minutes: steps.indices.contains(index) ? steps[index].minutes : nil)
                Spacer(minLength: 0)
                HStack(spacing: 14) {
                    Button { withAnimation { index -= 1 } } label: {
                        Image(systemName: "chevron.left").font(.title2.bold()).frame(width: 64, height: 64)
                            .background(Color(.tertiarySystemFill), in: Circle())
                    }
                    .disabled(index == 0)
                    Button {
                        if index + 1 < steps.count {
                            withAnimation { index += 1 }
                        } else {
                            recipe.timesCooked += 1
                            recipe.lastCooked = .now
                            try? context.save()
                            RestNotifier.cancel()
                            dismiss()
                        }
                    } label: {
                        Text(index + 1 < steps.count ? "Next step" : "Done")
                            .font(.title3.bold())
                            .frame(maxWidth: .infinity)
                            .frame(height: 64)
                            .background(tint, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .accessibilityIdentifier("cook.next")
                }
            }
            .padding(24)
            .navigationTitle(recipe.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .shortcut(.cancelAction, when: !showIngredients)
                }
                ToolbarItem(placement: .primaryAction) { Button("Ingredients") { showIngredients = true } }
            }
            .sheet(isPresented: $showIngredients) {
                NavigationStack {
                    List(Array(recipe.ingredients.enumerated()), id: \.offset) { _, i in
                        HStack {
                            Text(i.name)
                            Spacer()
                            IngredientAmount(ingredient: i, base: recipe.servings, servings: servings)
                        }
                    }
                    .navigationTitle("Serves \(servings)")
                    .navigationBarTitleDisplayMode(.inline)
                }
                .presentationDetents([.medium, .large])
            }
        }
        .tint(tint)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    @ViewBuilder
    private func timerView(minutes: Int?) -> some View {
        if let ends = timerEnds {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let left = max(0, Int(ends.timeIntervalSince(ctx.date).rounded(.up)))
                HStack {
                    Image(systemName: left > 0 ? "timer" : "bell.fill").font(.title2).foregroundStyle(tint)
                    Text(left > 0 ? "\(left / 60):\(String(format: "%02d", left % 60))" : "Time's up")
                        .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                    Spacer()
                    Button("Stop") { timerEnds = nil; RestNotifier.cancel() }
                }
                .padding(16)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        } else if let minutes {
            Button {
                let end = Date().addingTimeInterval(TimeInterval(minutes) * 60)
                timerEnds = end
                RestNotifier.schedule(at: end, title: "Timer done", body: recipe.title, opens: nil)
            } label: {
                Label("Start \(minutes) min timer", systemImage: "timer")
                    .font(.headline)
                    .padding(.vertical, 12).padding(.horizontal, 18)
                    .background(tint.opacity(0.15), in: Capsule())
            }
            .accessibilityIdentifier("cook.timer")
        }
    }
}

/// Typed recipes, and fixing a scanned one. Ingredients one per line ("2 cups rice, washed").
struct RecipeEditView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let recipe: Recipe?
    let onSaved: (Recipe) -> Void
    /// Asked to delete it. The screen showing the recipe does that, once it has closed.
    var onDelete: () -> Void = {}

    @State private var title = ""
    @State private var servings = 1
    @State private var minutes = ""
    @State private var ingredients = ""
    @State private var steps = ""
    @State private var confirmDelete = false
    @State private var confirmDiscard = false
    @State private var saving = false
    @State private var loaded = false
    @State private var initial: Snapshot?

    private struct Snapshot: Equatable {
        let title: String
        let servings: Int
        let minutes: String
        let ingredients: String
        let steps: String
    }

    private var currentSnapshot: Snapshot {
        Snapshot(title: title, servings: servings, minutes: minutes, ingredients: ingredients, steps: steps)
    }

    private var hasChanges: Bool { initial.map { currentSnapshot != $0 } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Dish", text: $title).font(.title3.weight(.semibold)).accessibilityIdentifier("recipe.title")
                    Stepper("Serves \(servings)", value: $servings, in: 1...40)
                    TextField("Total minutes", text: $minutes).keyboardType(.numberPad)
                }
                Section {
                    TextField("2 cups basmati rice, washed", text: $ingredients, axis: .vertical).lineLimit(4...)
                        .accessibilityIdentifier("recipe.ingredients")
                } header: { Text("Ingredients") } footer: { Text("One per line.") }
                Section {
                    TextField("Soak the rice for 20 minutes.", text: $steps, axis: .vertical).lineLimit(4...)
                } header: { Text("Method") } footer: { Text("One step per line. A step that says \u{201C}10 minutes\u{201D} gets a timer.") }
                if recipe != nil {
                    Section {
                        Button("Delete recipe", role: .destructive) { confirmDelete = true }
                            .confirmationDialog("Delete this recipe?", isPresented: $confirmDelete, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) {
                                    onDelete()
                                    dismiss()
                                }
                            }
                    }
                }
            }
            .tint(Module.recipes.tint)
            .navigationTitle(recipe == nil ? "New recipe" : "Edit recipe")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(hasChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorCancelButton(hasChanges: hasChanges, confirming: $confirmDiscard, shortcutActive: !confirmDelete) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).fontWeight(.semibold)
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                        .shortcut(.save, when: !confirmDelete && !confirmDiscard)
                        .accessibilityIdentifier("recipe.save")
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if let recipe {
                    title = recipe.title
                    servings = recipe.servings
                    minutes = recipe.minutes.map(String.init) ?? ""
                    ingredients = recipe.ingredients.map(RecipeLogic.line).joined(separator: "\n")
                    steps = recipe.steps.map(\.text).joined(separator: "\n")
                }
                initial = currentSnapshot
            }
        }
        .unsavedFormGuard(hasChanges, canAsk: !confirmDelete && !confirmDiscard) { dismiss() }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        let live = context.still(recipe)
        // Deleted on another device, and nothing changed here: it stays deleted.
        if recipe != nil, live == nil, !hasChanges { return dismiss() }
        let r = live ?? {
            let n = Recipe(title: title)
            context.insert(n)
            return n
        }()
        let edits = FormEdits(was: live == nil ? nil : initial, now: currentSnapshot)
        if edits.changed(\.title) { r.title = title.trimmingCharacters(in: .whitespaces) }
        if edits.changed(\.servings) { r.servings = servings }
        if edits.changed(\.minutes) { r.minutes = Int(minutes) }
        let lines = { (s: String) in s.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        if edits.changed(\.ingredients) { r.ingredients = lines(ingredients).map(RecipeLogic.parse) }
        if edits.changed(\.steps) {
            let old = live?.steps ?? []
            r.steps = lines(steps).map { text in
                // Keep a scanned step's timer when its text is unchanged.
                RecipeStep(text: text, minutes: old.first { $0.text == text }?.minutes ?? RecipeLogic.minutes(in: text))
            }
        }
        try? context.save()
        dismiss()
        onSaved(r)
    }
}
