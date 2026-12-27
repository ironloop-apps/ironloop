import SwiftData
import SwiftUI

/// Has Claude write a recipe again from scratch, for when the last one wasn't right. You choose
/// first whether it takes the old one's place or is kept beside it.
struct RewriteRecipeButton: View {
    @Environment(\.modelContext) private var context
    let recipe: Recipe
    /// The dish to write, when it's no longer the recipe's own title (a meal you renamed).
    var dish: String?
    /// How many it should serve.
    let people: Int
    /// The recipe to show: the same one replaced, or the new one.
    let onDone: (Recipe) -> Void

    @State private var asking = false
    @State private var writing = false
    @State private var error: String?

    private var name: String {
        let d = (dish ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return d.isEmpty ? recipe.title : d
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { asking = true } label: {
                HStack {
                    Label(writing ? "Writing it again" : "Write it again", systemImage: "arrow.clockwise")
                    if writing { Spacer(); ProgressView() }
                }
            }
            .disabled(writing || name.isEmpty)
            .accessibilityIdentifier("recipe.rewrite")
            .confirmationDialog("Write \(name) again?", isPresented: $asking, titleVisibility: .visible) {
                Button("Replace the old one", role: .destructive) { Task { await write(replacing: true) } }
                Button("Keep both") { Task { await write(replacing: false) } }
            } message: {
                Text("Claude writes a fresh recipe. Replacing loses the ingredients and method you have now.")
            }
            if writing { CarryOnNote() }
            if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
        }
    }

    private func write(replacing: Bool) async {
        let dish = name
        writing = true
        error = nil
        defer { writing = false }
        do {
            let r = try await ServerAPI.rewriteRecipe(dish: dish, people: people, ingredients: recipe.ingredients, steps: recipe.steps, context: MealContext.build(context), fromMeal: self.dish != nil)
            guard recipe.modelContext != nil, !recipe.isDeleted else { return }
            guard !r.unreadable, !r.ingredients.isEmpty, !r.steps.isEmpty else { error = "Couldn't write a recipe for that."; return }
            let title = r.title.isEmpty ? dish : r.title
            let target: Recipe
            if replacing {
                target = recipe
                target.title = title
                // It's no longer what that page says.
                target.source = ""
            } else {
                let same = title.caseInsensitiveCompare(recipe.title) == .orderedSame
                target = Recipe(title: same ? "\(title) (another way)" : title)
                context.insert(target)
            }
            target.servings = max(1, r.servings ?? people)
            MealActions.fill(target, from: r)
            target.notes = RecipeLogic.notes("Written by Claude for \"\(dish)\". Check it reads right before you cook.", tips: r.tips)
            if replacing { MealActions.retime(target, context: context) }
            try? context.save()
            onDone(target)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
