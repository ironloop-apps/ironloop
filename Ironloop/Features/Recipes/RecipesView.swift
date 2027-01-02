import AudioToolbox
import SwiftData
import SwiftUI
import UserNotifications

@MainActor
@Observable
final class RecipesViewState {
    static let shared = RecipesViewState()
    var search = ""

    private init() {}

    func reset() { search = "" }
}

/// Named per-step cooking timers that stay alive with local notifications if cook mode is closed.
@MainActor
@Observable
final class CookTimers {
    static let shared = CookTimers()
    private static let storageKey = "cook.timers"

    private(set) var all: [CookStepTimer] = []

    private init() {
        load()
    }

    func timers(for recipeID: UUID) -> [CookStepTimer] {
        all.filter { $0.recipeID == recipeID }
    }

    func timer(for recipeID: UUID, stepIndex: Int) -> CookStepTimer? {
        all.first { $0.recipeID == recipeID && $0.stepIndex == stepIndex }
    }

    func start(recipeID: UUID, recipeTitle: String, stepIndex: Int, minutes: Int) {
        let timer = CookStepTimer(
            recipeID: recipeID,
            recipeTitle: recipeTitle,
            stepIndex: stepIndex,
            minutes: minutes,
            ends: Date().addingTimeInterval(TimeInterval(minutes) * 60)
        )
        all = CookTimerLogic.upsert(timer, in: all)
        persist()
        CookNotifier.schedule(all)
    }

    func cancel(id: String) { keep { $0.id != id } }

    /// Its recipe is gone.
    func cancelAll(of recipeID: UUID) { keep { $0.recipeID != recipeID } }

    /// Those that rang a while ago: nobody is waiting for them any more.
    func tidy(now: Date = .now) { all = CookTimerLogic.current(all, now: now); persist() }

    private func keep(_ stays: (CookStepTimer) -> Bool) {
        let left = all.filter(stays)
        guard left.count != all.count else { return }
        all = left
        persist()
        CookNotifier.schedule(all)
    }

    private func load() {
        guard !ProcessInfo.processInfo.arguments.contains("-uiTesting"),
              let data = UserDefaults.standard.data(forKey: Self.storageKey),
              let saved = try? JSONDecoder().decode([CookStepTimer].self, from: data) else { return }
        all = CookTimerLogic.current(saved, now: .now)
        if all.count != saved.count { persist() }
    }

    private func persist() {
        if all.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.storageKey)
        } else if let data = try? JSONEncoder().encode(all) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

@MainActor
enum CookNotifier {
    static func schedule(_ timers: [CookStepTimer]) {
        guard !ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return }
        guard !CookTimerLogic.pendingNotifications(in: timers, now: .now).isEmpty else {
            PendingReminders.clear(prefixes: [CookTimerLogic.notificationPrefix])
            return
        }
        // Counted from when iOS takes them: the first one waits for your answer about notifications.
        PendingReminders.replace(prefix: CookTimerLogic.notificationPrefix) { _ in
            let now = Date()
            return CookTimerLogic.pendingNotifications(in: timers, now: now).map { timer in
                let content = UNMutableNotificationContent()
                content.title = timer.notificationTitle
                content.body = timer.notificationBody
                content.sound = .default
                return UNNotificationRequest(
                    identifier: CookTimerLogic.notificationID(for: timer),
                    content: content,
                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, timer.ends.timeIntervalSince(now)), repeats: false)
                )
            }
        }
    }
}

/// Saved recipes. What you can make with what's in the home cabinet comes first.
struct RecipesView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Recipe.title) private var recipes: [Recipe]
    @Query private var cabinet: [CabinetItem]

    @State private var adding = false
    @State private var inboxRecipe: InboxItem?
    @Bindable private var viewState = RecipesViewState.shared
    private var inbox: HomeInbox { .shared }
    private var search: String {
        get { viewState.search }
        nonmutating set { viewState.search = newValue }
    }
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
                if search.trimmingCharacters(in: .whitespaces).isEmpty, !inbox.recipes.isEmpty {
                    InboxRows(items: inbox.recipes, tint: tint, onTap: { inboxRecipe = $0 }, onRemove: { item in
                        Task { await inbox.remove(item) }
                    })
                }
                if recipes.isEmpty {
                    emptyState
                } else if shown.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    let ready = search.isEmpty ? shown.filter { !$0.ingredients.isEmpty && RecipeLogic.coverage($0.ingredients, have: stock) >= 0.8 } : []
                    SideBySide {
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
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableColumn()
        }
        .searchable(text: $viewState.search, isPresented: $searching, prompt: "Dish or ingredient")
        .searchKeyboardStaysDown()
        .moduleBackground()
        .navigationTitle("Recipes")
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { adding = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add recipe")
                    .accessibilityIdentifier("recipes.add")
            }
        }
        .refreshable { await inbox.refresh(context: context, force: true) }
        .task { await inbox.refresh(context: context) }
        .sheet(isPresented: $adding) {
            AddRecipeSheet { recipe in opened = recipe }
        }
        .sheet(item: $inboxRecipe) { item in
            AddRecipeSheet(inboxItem: item) { recipe in opened = recipe }
        }
        .navigationDestination(item: $opened) { r in RecipeView(recipe: r) }
        .navigationDestination(for: Recipe.self) { StillThere(model: $0) { RecipeView(recipe: $0) } }
        .onAppear { isFront = true }
        .onDisappear { isFront = false }
        .focusedSceneValue(
            \.newItemAction,
            isFront && !adding && inboxRecipe == nil && opened == nil
                ? CommandAction(title: "New recipe") { adding = true }
                : nil
        )
        .focusedSceneValue(
            \.findAction,
            isFront && !adding && inboxRecipe == nil && opened == nil
                ? CommandAction(title: "Search recipes") { SearchFocus.focus(isPresented: $searching) }
                : nil
        )
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            IconBadge(symbol: Module.recipes.symbol, tint: tint, size: 72)
            Text("No recipes yet").font(.title2.bold())
            Text("Paste a link, or photograph a cookbook page or a handwritten recipe. Ingredients and steps are pulled out for you, and what you're missing can go straight to the shopping list.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button { adding = true } label: {
                Text("Add a recipe").font(.headline).padding(.horizontal, 24).padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, inbox.recipes.isEmpty ? 60 : 24)
    }

    private func list(_ title: String, _ rows: [Recipe]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.bold()).padding(.leading, 4)
            Card(padding: 6) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                        NavigationLink(value: r) {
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
                        .simultaneousGesture(TapGesture().onEnded { Keyboard.close() })
                        .accessibilityIdentifier("recipes.item.\(r.title)")
                        if i < rows.count - 1 { Divider().padding(.leading, 62) }
                    }
                }
            }
        }
    }

    private func line(_ r: Recipe) -> String {
        var parts: [String] = []
        let time = RecipeLogic.duration(r.minutes)
        if !time.isEmpty { parts.append(time) }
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
    var inboxItem: InboxItem? = nil
    let onAdded: (Recipe) -> Void

    @State private var link = ""
    @State private var reading = false
    @State private var task: Task<Void, Never>?
    @State private var error: String?
    @State private var scanning = false
    @State private var typing = false
    @State private var startedInbox = false
    @State private var readingFile = false
    @State private var fileError: String?

    private let tint = Module.recipes.tint

    private var readingLink: Bool { reading && !readingFile }

    var body: some View {
        NavigationStack {
            Form {
                if let inboxItem, !inboxItem.isLink {
                    Section {
                        if readingFile {
                            HStack(spacing: 12) {
                                ProgressView().tint(tint)
                                Text("Reading \(InboxLogic.rowTitle(for: inboxItem))…")
                            }
                            .accessibilityIdentifier("recipes.inboxReading")
                        } else if let fileError {
                            Text(fileError).font(.footnote).foregroundStyle(.orange)
                            Button("Try again") {
                                task = Task { await readInboxFile(inboxItem) }
                            }
                            .disabled(reading)
                        }
                    } footer: {
                        if readingFile { CarryOnNote() }
                    }
                }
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
                            if readingLink { ProgressView() } else { Text("Get recipe").fontWeight(.semibold) }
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
                    if readingLink {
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
            .onAppear {
                guard !startedInbox, let inboxItem else { return }
                startedInbox = true
                if inboxItem.isLink {
                    link = inboxItem.url.trimmingCharacters(in: .whitespacesAndNewlines)
                    task = Task { await readLink() }
                } else {
                    task = Task { await readInboxFile(inboxItem) }
                }
            }
            .onDisappear { task?.cancel() }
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
                    added(r)
                }
            }
        }
    }

    /// Whichever way the recipe came in at last, what was shared has done its work.
    private func added(_ recipe: Recipe) {
        if let inboxItem { Task { await HomeInbox.shared.remove(inboxItem) } }
        onAdded(recipe)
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
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func readInboxFile(_ item: InboxItem) async {
        fileError = nil
        reading = true
        readingFile = true
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            reading = false
            readingFile = false
            UIApplication.shared.isIdleTimerDisabled = false
        }
        do {
            let jpegs = try await HomeInbox.shared.jpegs(for: item, maxSide: 2000)
            try Task.checkCancellation()
            let r = try await ServerAPI.recipe(jpegs: jpegs)
            guard !r.unreadable, !r.title.isEmpty else {
                fileError = "Couldn't make out a recipe from that file."
                return
            }
            finish(r, source: "")
        } catch is CancellationError {
            return
        } catch {
            fileError = error.localizedDescription
        }
    }

    private func finish(_ r: ServerAPI.RecipeScan, source: String) {
        let recipe = Recipe(title: r.title)
        recipe.servings = max(1, r.servings ?? 1)
        MealActions.fill(recipe, from: r)
        recipe.source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        context.insert(recipe)
        try? context.save()
        dismiss()
        added(recipe)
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
        CookTimers.shared.cancelAll(of: recipe.id)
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
        let time = RecipeLogic.duration(recipe.minutes)
        List {
            if !time.isEmpty || !recipe.ahead.isEmpty {
                Section {
                    if !time.isEmpty {
                        let active = RecipeLogic.active(recipe.activeMinutes, of: recipe.minutes)
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline) {
                                Label(time, systemImage: "clock").font(.headline)
                                Spacer()
                                Text(active).font(.subheadline).foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Label(time, systemImage: "clock").font(.headline)
                                if !active.isEmpty { Text(active).font(.subheadline).foregroundStyle(.secondary) }
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("recipe.time")
                    }
                    if !recipe.ahead.isEmpty {
                        Label(recipe.ahead, systemImage: "hourglass").font(.subheadline)
                            .accessibilityIdentifier("recipe.ahead")
                    }
                }
            }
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

/// One step at a time, big, with the screen kept on, scaled step ingredients and named step timers.
struct CookModeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let recipe: Recipe
    let servings: Int

    @State private var index = 0
    @State private var showIngredients = false
    @State private var alertedTimerIDs: Set<String> = []
    @State private var endedTick = 0

    private var timers: CookTimers { .shared }
    private let tint = Module.recipes.tint

    private var recipeTimers: [CookStepTimer] {
        let mine = timers.timers(for: recipe.id)
        let others = timers.all.filter { $0.recipeID != recipe.id }
        return mine + others
    }

    var body: some View {
        let steps = recipe.steps
        let step = steps.indices.contains(index) ? steps[index] : nil
        let stepIngredients = RecipeLogic.ingredients(forStep: index, of: steps.map(\.text), in: recipe.ingredients)
        let activeTimers = recipeTimers
        let stepHasTimer = timers.timer(for: recipe.id, stepIndex: index) != nil

        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                ProgressView(value: Double(index + 1), total: Double(max(steps.count, 1))).tint(tint)
                Text("Step \(index + 1) of \(steps.count)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                if let step {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            Text(step.text)
                                .font(.title.weight(.medium))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if !stepIngredients.isEmpty {
                                stepIngredientsCard(stepIngredients)
                            }
                        }
                    }
                }
                if !activeTimers.isEmpty {
                    activeTimersList(activeTimers)
                }
                if let minutes = step?.minutes, !stepHasTimer {
                    Button {
                        timers.start(recipeID: recipe.id, recipeTitle: recipe.title, stepIndex: index, minutes: minutes)
                    } label: {
                        Label("Start \(minutes) min timer", systemImage: "timer")
                            .font(.headline)
                            .padding(.vertical, 12)
                            .padding(.horizontal, 18)
                            .background(tint.opacity(0.15), in: Capsule())
                    }
                    .accessibilityIdentifier("cook.timer")
                }
                Spacer(minLength: 0)
                HStack(spacing: 14) {
                    Button { withAnimation { index -= 1 } } label: {
                        Image(systemName: "chevron.left")
                            .font(.title2.bold())
                            .frame(minWidth: 56, minHeight: 56)
                            .padding(4)
                            .background(Color(.tertiarySystemFill), in: Circle())
                    }
                    .disabled(index == 0)
                    .accessibilityLabel("Previous step")
                    Button {
                        if index + 1 < steps.count {
                            withAnimation { index += 1 }
                        } else {
                            recipe.timesCooked += 1
                            recipe.lastCooked = .now
                            try? context.save()
                            dismiss()
                        }
                    } label: {
                        Text(index + 1 < steps.count ? "Next step" : "Done")
                            .font(.title3.bold())
                            .padding(.horizontal, 16)
                            .padding(.vertical, 16)
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .background(tint, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .accessibilityIdentifier("cook.next")
                }
            }
            .padding(24)
            .readableColumn()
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
        .sensoryFeedback(.warning, trigger: endedTick)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            timers.tidy()
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func stepIngredientsCard(_ items: [RecipeIngredient]) -> some View {
        let big = dynamicTypeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 10) {
            Text("For this step")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(Array(items.enumerated()), id: \.offset) { _, i in
                let name = i.name.prefix(1).uppercased() + i.name.dropFirst()
                Group {
                    if big {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(name).font(.body.weight(.medium))
                            if !i.note.isEmpty { Text(i.note).font(.footnote).foregroundStyle(.secondary) }
                            IngredientAmount(ingredient: i, base: recipe.servings, servings: servings)
                        }
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(name).font(.body.weight(.medium))
                                if !i.note.isEmpty { Text(i.note).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer(minLength: 8)
                            IngredientAmount(ingredient: i, base: recipe.servings, servings: servings)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("cook.ingredient.\(i.name)")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cook.stepIngredients")
    }

    private func activeTimersList(_ activeTimers: [CookStepTimer]) -> some View {
        let big = dynamicTypeSize.isAccessibilitySize
        return TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(spacing: 10) {
                ForEach(activeTimers) { timer in
                    let left = CookTimerLogic.remainingSeconds(until: timer.ends, now: ctx.date)
                    let layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
                    layout {
                        HStack(spacing: 10) {
                            Image(systemName: left > 0 ? "timer" : "bell.fill")
                                .font(.title2)
                                .foregroundStyle(tint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(timer.recipeID == recipe.id ? timer.label : "\(timer.recipeTitle) · \(timer.label)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(left > 0 ? "\(left / 60):\(String(format: "%02d", left % 60))" : "Time's up")
                                    .font(.system(.largeTitle, design: .rounded, weight: .bold).monospacedDigit())
                            }
                        }
                        if !big { Spacer(minLength: 8) }
                        Button(left > 0 ? "Cancel" : "Done") {
                            alertedTimerIDs.remove(timer.id)
                            timers.cancel(id: timer.id)
                        }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.regular)
                        .accessibilityIdentifier("cook.timer.cancel.\(timer.stepIndex)")
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("cook.timer.row.\(timer.stepIndex)")
                    .onChange(of: left) { old, new in
                        if old > 0, new == 0, alertedTimerIDs.insert(timer.id).inserted {
                            endedTick += 1
                            // The notification brings its own sound, in the app too.
                            if Permissions.shared.notifications != .fine, !ProcessInfo.processInfo.arguments.contains("-uiTesting") {
                                AudioServicesPlaySystemSound(1005)
                            }
                        }
                    }
                }
            }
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
    @State private var ahead = ""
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
        let ahead: String
        let ingredients: String
        let steps: String
    }

    private var currentSnapshot: Snapshot {
        Snapshot(title: title, servings: servings, minutes: minutes, ahead: ahead, ingredients: ingredients, steps: steps)
    }

    private var hasChanges: Bool { initial.map { currentSnapshot != $0 } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Dish", text: $title).font(.title3.weight(.semibold)).accessibilityIdentifier("recipe.title")
                    Stepper("Serves \(servings)", value: $servings, in: 1...40)
                    TextField("Total minutes", text: $minutes).keyboardType(.numberPad)
                    TextField("Hours before: soak the chickpeas…", text: $ahead, axis: .vertical).accessibilityIdentifier("recipe.edit.ahead")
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
                    ahead = recipe.ahead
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
        if edits.changed(\.minutes) {
            r.minutes = Int(minutes)
            r.activeMinutes = nil // it was part of the time before
            MealActions.retime(r, context: context)
        }
        if edits.changed(\.ahead) { r.ahead = ahead.trimmingCharacters(in: .whitespacesAndNewlines) }
        let lines = { (s: String) in s.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        if edits.changed(\.ingredients) {
            // A line left as it was keeps its ingredient: parsing it again could only lose what the line doesn't show.
            let old = live?.ingredients ?? []
            r.ingredients = lines(ingredients).map { text in old.first { RecipeLogic.line($0) == text } ?? RecipeLogic.parse(text) }
        }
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
