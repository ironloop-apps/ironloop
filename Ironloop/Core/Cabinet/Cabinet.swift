import Foundation
import SwiftData

/// Something kept at home: a strip of tablets, a bottle of shampoo, a pack of batteries.
@Model
final class CabinetItem {
    var id: UUID = UUID()
    var kindRaw: String = CabinetKind.home.rawValue
    var name: String = ""
    var category: String = "Other"
    var quantity: Int = 1
    /// e.g. "tablets", "bottles", "packs".
    var unit: String = ""
    /// Warn when quantity drops to this or below. Nil disables the warning.
    var lowAt: Int?
    var expiry: Date?
    var location: String = ""
    /// Medical: what it's for ("headache, fever"); helps search.
    var usedFor: String = ""
    var notes: String = ""
    var updatedAt: Date = Date()

    init(kind: CabinetKind, name: String, category: String = "Other", quantity: Int = 1) {
        self.kindRaw = kind.rawValue
        self.name = name
        self.category = category
        self.quantity = quantity
    }

    var kind: CabinetKind { CabinetKind(rawValue: kindRaw) ?? .home }
}

/// Which cabinet an item lives in. The two never mix on screen.
enum CabinetKind: String, Codable, CaseIterable {
    case medical, home

    var module: Module { self == .medical ? .medCabinet : .homeCabinet }

    /// Suggested categories for the add form.
    var categories: [String] {
        switch self {
        case .medical: ["Pain & fever", "Cold & allergy", "Stomach", "First aid", "Skin", "Eyes & ears", "Supplements", "Other"]
        case .home: ["Toiletries", "Cleaning", "Kitchen", "Batteries & bulbs", "Laundry", "Other"]
        }
    }
}
