import Foundation
import SwiftData

/// A saved recipe. Ingredients and steps are stored as one encoded blob each, which keeps
/// the model simple and travels in the backup with the rest of the database.
@Model
final class Recipe {
    var id: UUID = UUID()
    var title: String = ""
    var servings: Int = 2
    var minutes: Int?
    var source: String = ""
    var ingredientsData: Data = Data()
    var stepsData: Data = Data()
    var notes: String = ""
    var favourite: Bool = false
    var createdAt: Date = Date()
    var lastCooked: Date?
    var timesCooked: Int = 0

    init(title: String) {
        self.title = title
    }

    var ingredients: [RecipeIngredient] {
        get { (try? JSONDecoder().decode([RecipeIngredient].self, from: ingredientsData)) ?? [] }
        set { ingredientsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var steps: [RecipeStep] {
        get { (try? JSONDecoder().decode([RecipeStep].self, from: stepsData)) ?? [] }
        set { stepsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }
}
