import Foundation

enum ShoppingLogic {
    static func alreadyListed(_ name: String, in texts: [String]) -> Bool {
        let n = name.lowercased()
        return texts.contains { $0.lowercased().contains(n) }
    }

    /// A shopping entry for this thing: "Buy ORS sachets" for "ORS sachets", not "Call about ORS sachets".
    static func isEntry(_ text: String, for name: String) -> Bool {
        let t = text.lowercased(), n = name.lowercased()
        return t.hasPrefix("buy ") && t.contains(n)
    }

    /// True when this change brings a low item back above its warning level.
    static func justRestocked(before: Int, after: Int, lowAt: Int?) -> Bool {
        guard let lowAt else { return false }
        return before <= lowAt && after > lowAt
    }

    /// True when this change is the one that makes the item low (not every tap while low).
    static func justWentLow(before: Int, after: Int, lowAt: Int?) -> Bool {
        guard let lowAt else { return false }
        return before > lowAt && after <= lowAt
    }
}
