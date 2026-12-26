import Foundation

/// Loose name matching shared by the shopping list and recipes: "Tomato" is "tomatoes",
/// "chilli" is "chillies", "basmati rice" is in "India Gate Basmati Rice 5 kg".
enum NameMatch {
    /// The word and its likely singular forms.
    static func forms(_ w: String) -> Set<String> {
        var out: Set<String> = [w]
        if w.count > 4, w.hasSuffix("ies") { out.insert(String(w.dropLast(3)) + "y"); out.insert(String(w.dropLast(2))) }
        if w.count > 3, w.hasSuffix("es") { out.insert(String(w.dropLast(2))) }
        if w.count > 3, w.hasSuffix("s"), !w.hasSuffix("ss") { out.insert(String(w.dropLast())) }
        return out
    }

    static func words(_ s: String) -> [String] {
        s.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count > 2 }
    }

    /// Every word of `name` (ignoring tiny ones) appears in `text`, singular or plural.
    /// Names made only of tiny words ("AA") fall back to plain containment.
    static func covers(_ text: String, name: String) -> Bool {
        let need = words(name)
        guard !need.isEmpty else {
            let n = name.lowercased().trimmingCharacters(in: .whitespaces)
            return !n.isEmpty && text.lowercased().contains(n)
        }
        let have = Set(words(text).flatMap(forms))
        return need.allSatisfy { !forms($0).isDisjoint(with: have) }
    }
}

enum ShoppingLogic {
    static func alreadyListed(_ name: String, in texts: [String]) -> Bool {
        texts.contains { NameMatch.covers($0, name: name) }
    }

    /// Something to buy: anything on the Shopping list, or a "Buy ..." note in another list.
    static func isShopping(_ text: String, onShoppingList: Bool) -> Bool {
        onShoppingList || text.lowercased().hasPrefix("buy ")
    }

    /// A shopping entry for this thing: "Buy ORS sachets" for "ORS sachets", not "Call about ORS sachets".
    /// On the Shopping list itself a plain "ORS sachets" counts too.
    static func isEntry(_ text: String, for name: String, onShoppingList: Bool = false) -> Bool {
        isShopping(text, onShoppingList: onShoppingList) && NameMatch.covers(text, name: name)
    }

    /// What makes two open entries one and the same: both devices noticed the same thing running out and each wrote
    /// its line. Nil for anything else, which stays however often it is there.
    static func lineKey(_ text: String, list: String, remindAt: Date?) -> String? {
        text.hasPrefix(line(for: "")) && remindAt == nil ? "\(list)|\(text.lowercased())" : nil
    }

    /// Text used for the list entry.
    static func line(for name: String) -> String { "Buy \(name)" }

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
