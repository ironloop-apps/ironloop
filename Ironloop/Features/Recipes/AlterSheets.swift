import SwiftData
import SwiftUI

/// Common changes to tick, and a field for anything else.
struct AlterationFields: View {
    @Binding var picked: Set<String>
    @Binding var typed: String
    let tint: Color

    var body: some View {
        Section {
            ForEach(Alteration.quick, id: \.self) { o in
                Button {
                    if picked.contains(o) { picked.remove(o) } else { picked.insert(o) }
                } label: {
                    HStack {
                        Text(o).foregroundStyle(Color.primary)
                        Spacer()
                        if picked.contains(o) { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(tint) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(picked.contains(o) ? .isSelected : [])
                .accessibilityIdentifier("alter.option.\(o)")
            }
        }
        Section("Or say it your way") {
            TextField("No paneer at home, make it for the air fryer…", text: $typed, axis: .vertical)
                .lineLimit(2...5)
                .accessibilityIdentifier("alter.text")
        }
    }
}

private struct AlterButton: View {
    let working: Bool
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Spacer()
                if working {
                    ProgressView().padding(.trailing, 6)
                    Text("Working on it")
                } else {
                    CenteredLabel(title: "Change it", symbol: "wand.and.stars").fontWeight(.semibold)
                }
                Spacer()
            }
        }
        .disabled(working || disabled)
        .accessibilityIdentifier("alter.go")
    }
}

/// Changes a saved recipe with Claude. You see what's different, then keep it as a new recipe
/// or replace this one. Nothing is saved before that.
struct AlterRecipeSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let recipe: Recipe
    /// How many it's being cooked for; the changed recipe is written for that many.
    let servings: Int
    let onSaved: (Recipe) -> Void

    @State private var picked: Set<String> = []
    @State private var typed = ""
    @State private var working = false
    @State private var task: Task<Void, Never>?
    @State private var error: String?
    @State private var result: ServerAPI.RecipeScan?
    @State private var applied = ""
    @State private var replacing = false

    private let tint = Module.recipes.tint
    private var request: String { Alteration.request(picked: picked, typed: typed) }

    var body: some View {
        NavigationStack {
            Form {
                if let result { review(result) } else { setup }
            }
            .tint(tint)
            .navigationTitle(result == nil ? "Change this recipe" : "Changed recipe")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(working || result != nil)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { task?.cancel(); dismiss() } } }
        }
    }

    @ViewBuilder
    private var setup: some View {
        AlterationFields(picked: $picked, typed: $typed, tint: tint)
        Section {
            AlterButton(working: working, disabled: request.isEmpty) { task = Task { await alter() } }
        } footer: {
            if working {
                CarryOnNote()
            } else if let error {
                Text(error).foregroundStyle(.orange)
            } else {
                Text("Sends this recipe with your recent meals, targets, kitchen stock, medicines, allergies and conditions to Claude through your server. You see the result before anything is saved.")
            }
        }
    }

    @ViewBuilder
    private func review(_ r: ServerAPI.RecipeScan) -> some View {
        let servings = max(1, r.servings ?? self.servings)
        let changes = Alteration.changes(from: recipe.ingredients, servings: recipe.servings, to: r.ingredients, servings: servings)
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(r.title.isEmpty ? recipe.title : r.title).font(.headline)
                Text(applied).font(.subheadline).foregroundStyle(.secondary)
                let time = RecipeLogic.duration(r.minutes), was = RecipeLogic.duration(recipe.minutes)
                if !time.isEmpty {
                    Label(was.isEmpty || was == time ? time : "\(time), was \(was)", systemImage: "clock").font(.subheadline)
                        .accessibilityIdentifier("alter.time")
                }
                if let ahead = r.ahead, !ahead.isEmpty { Label(ahead, systemImage: "hourglass").font(.subheadline) }
            }
        }
        Section {
            Button("Save as a new recipe", systemImage: "plus.square.on.square") { saveNew(r) }
                .fontWeight(.semibold)
                .accessibilityIdentifier("alter.saveNew")
            Button("Replace this recipe", systemImage: "arrow.triangle.2.circlepath") { replacing = true }
                .confirmationDialog("Replace \(recipe.title)?", isPresented: $replacing, titleVisibility: .visible) {
                    Button("Replace", role: .destructive) { replace(r) }
                } message: {
                    Text("The ingredients and method you have now are lost.")
                }
                .accessibilityIdentifier("alter.replace")
            Button("Try a different change", systemImage: "arrow.uturn.backward") { result = nil }
        } footer: {
            Text("Check it reads right before you cook, above all with an allergy.")
        }
        Section("What's different") {
            if changes.isEmpty { Text("The ingredients are the same; see the method.").foregroundStyle(.secondary) }
            ForEach(Array(changes.enumerated()), id: \.offset) { _, c in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: symbol(c.kind)).foregroundStyle(color(c.kind)).accessibilityLabel(label(c.kind))
                    Text(c.name.prefix(1).uppercased() + c.name.dropFirst()).strikethrough(c.kind == .removed)
                    Spacer()
                    Text(c.detail).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        }
        Section("Ingredients, serves \(servings)") {
            ForEach(Array(r.ingredients.enumerated()), id: \.offset) { _, i in
                HStack(alignment: .firstTextBaseline) {
                    Text(i.name.prefix(1).uppercased() + i.name.dropFirst())
                    Spacer()
                    IngredientAmount(ingredient: i, base: servings, servings: servings)
                }
            }
        }
        Section("Method") {
            ForEach(Array(r.steps.enumerated()), id: \.offset) { n, s in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(n + 1)").font(.subheadline.bold()).foregroundStyle(tint).frame(width: 20)
                    Text(s.text)
                }
            }
        }
    }

    private func symbol(_ k: Alteration.Change.Kind) -> String {
        switch k {
        case .added: "plus.circle.fill"
        case .removed: "minus.circle.fill"
        case .amount: "arrow.left.arrow.right.circle.fill"
        }
    }

    private func color(_ k: Alteration.Change.Kind) -> Color {
        switch k {
        case .added: .green
        case .removed: .red
        case .amount: .orange
        }
    }

    private func label(_ k: Alteration.Change.Kind) -> String {
        switch k {
        case .added: "Added"
        case .removed: "Removed"
        case .amount: "Amount changed"
        }
    }

    private func alter() async {
        let asked = request
        let scaled = recipe.ingredients.map { i in
            RecipeIngredient(name: i.name, quantity: RecipeLogic.scaled(i.quantity, from: recipe.servings, to: servings), unit: i.unit, note: i.note)
        }
        working = true
        error = nil
        defer { working = false }
        do {
            let r = try await ServerAPI.alterRecipe(title: recipe.title, servings: servings, ingredients: scaled, steps: recipe.steps,
                                                    notes: recipe.notes, request: asked, context: MealContext.build(context))
            guard !r.unreadable, !r.ingredients.isEmpty, !r.steps.isEmpty else { error = "Couldn't make that change. Try saying it another way."; return }
            applied = asked
            result = r
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func fill(_ target: Recipe, with r: ServerAPI.RecipeScan) {
        target.servings = max(1, r.servings ?? servings)
        let was = (minutes: recipe.minutes, active: recipe.activeMinutes, ahead: recipe.ahead)
        MealActions.fill(target, from: r)
        target.minutes = r.minutes ?? was.minutes
        // From an older server, which says neither.
        if r.active_minutes == nil, r.ahead == nil { (target.activeMinutes, target.ahead) = (was.active, was.ahead) }
    }

    private func saveNew(_ r: ServerAPI.RecipeScan) {
        let same = r.title.isEmpty || r.title.caseInsensitiveCompare(recipe.title) == .orderedSame
        // Two recipes with one name can't be told apart in the list.
        let new = Recipe(title: same ? "\(recipe.title) (\(applied.prefix(40).lowercased()))" : r.title)
        fill(new, with: r)
        new.source = recipe.source
        new.notes = ["Changed by Claude from \"\(recipe.title)\": \(applied).", recipe.notes].filter { !$0.isEmpty }.joined(separator: "\n")
        context.insert(new)
        finish(new)
    }

    private func replace(_ r: ServerAPI.RecipeScan) {
        if !r.title.isEmpty { recipe.title = r.title }
        fill(recipe, with: r)
        MealActions.retime(recipe, context: context)
        recipe.notes = ["Changed by Claude: \(applied).", recipe.notes].filter { !$0.isEmpty }.joined(separator: "\n")
        finish(recipe)
    }

    private func finish(_ r: Recipe) {
        try? context.save()
        dismiss()
        onSaved(r)
    }
}

/// Changes one suggestion from "Help me choose".
struct AlterPickSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let pick: ServerAPI.MealPick
    let question: String
    let onChanged: (ServerAPI.MealPick) -> Void

    @State private var picked: Set<String> = []
    @State private var typed = ""
    @State private var working = false
    @State private var task: Task<Void, Never>?
    @State private var error: String?

    private let tint = Module.meals.tint
    private var request: String { Alteration.request(picked: picked, typed: typed) }

    var body: some View {
        NavigationStack {
            Form {
                Section { Text(pick.title).font(.headline) }
                AlterationFields(picked: $picked, typed: $typed, tint: tint)
                Section {
                    AlterButton(working: working, disabled: request.isEmpty) { task = Task { await alter() } }
                } footer: {
                    if working {
                        CarryOnNote()
                    } else if let error {
                        Text(error).foregroundStyle(.orange)
                    }
                }
            }
            .tint(tint)
            .navigationTitle("Change it")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(working)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { task?.cancel(); dismiss() } } }
        }
    }

    private func alter() async {
        working = true
        error = nil
        defer { working = false }
        do {
            guard let new = try await ServerAPI.alterPick(pick, question: question, request: request, context: MealContext.build(context)) else {
                error = "Couldn't make that change. Try saying it another way."
                return
            }
            dismiss()
            onChanged(new)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
