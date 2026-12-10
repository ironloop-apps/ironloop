import Foundation
import SwiftData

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

enum ExpiryStatus: Equatable {
    case none, ok, soon(days: Int), expired

    /// "Soon" means within 30 days.
    static func of(_ expiry: Date?, now: Date = .now, calendar: Calendar = .current) -> ExpiryStatus {
        guard let expiry else { return .none }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: expiry)).day ?? 0
        if days < 0 { return .expired }
        if days <= 30 { return .soon(days: days) }
        return .ok
    }
}

enum CabinetLogic {
    static func isLow(quantity: Int, lowAt: Int?) -> Bool {
        guard let lowAt else { return false }
        return quantity <= lowAt
    }

    /// Case-insensitive match on name, category, what it's for, location and notes.
    static func matches(_ query: String, name: String, category: String, usedFor: String, location: String, notes: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return true }
        return [name, category, usedFor, location, notes].contains { $0.lowercased().contains(q) }
    }
}
