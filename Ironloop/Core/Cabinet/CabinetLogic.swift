import Foundation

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

    /// When a new item starts to warn: at a quarter of it; a single bottle or bag when it runs out.
    static func firstWarning(quantity: Int) -> Int { quantity >= 4 ? quantity / 4 : 0 }

    /// Case-insensitive match on name, category, what it's for, location and notes.
    static func matches(_ query: String, name: String, category: String, usedFor: String, location: String, notes: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return true }
        return [name, category, usedFor, location, notes].contains { $0.lowercased().contains(q) }
    }
}
