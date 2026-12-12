import Foundation
import SwiftData

@Model
final class Habit {
    var id: UUID = UUID()
    var name: String = ""
    var symbol: String = "checkmark"
    /// 1 = Sunday ... 7 = Saturday. Empty means every day.
    var weekdays: [Int] = []
    /// Minutes after midnight for a daily nudge; nil for none.
    var reminder: Int?
    var archived: Bool = false
    var createdAt: Date = Date()

    init(name: String, symbol: String = "checkmark") {
        self.name = name
        self.symbol = symbol
    }
}

/// One day a habit was done. `day` is the start of that day.
@Model
final class HabitCheck {
    var id: UUID = UUID()
    var habitID: UUID = UUID()
    var day: Date = Date()

    init(habitID: UUID, day: Date) {
        self.habitID = habitID
        self.day = day
    }
}
