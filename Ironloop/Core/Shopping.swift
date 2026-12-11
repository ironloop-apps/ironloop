import Foundation
import SwiftData

/// Puts things on the Shopping list in Capture when they run low, so you don't have to.
@MainActor
enum Shopping {
    static let listKey = CaptureBucket.shopping.rawValue

    /// Text used for the list entry.
    static func line(for name: String) -> String { "Buy \(name)" }

    /// Adds "Buy <name>" unless an open entry already mentions it. Returns true when added.
    @discardableResult
    static func add(_ name: String, context: ModelContext) -> Bool {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return false }
        let open = (try? context.fetch(FetchDescriptor<CaptureItem>(predicate: #Predicate { !$0.done }))) ?? []
        if ShoppingLogic.alreadyListed(n, in: open.map(\.text)) { return false }
        CaptureLists.seedIfNeeded(context)
        let lists = (try? context.fetch(FetchDescriptor<CaptureList>())) ?? []
        let key = lists.contains { $0.key == listKey } ? listKey : CaptureBucket.inbox.rawValue
        context.insert(CaptureItem(text: line(for: n), list: key))
        try? context.save()
        return true
    }

    /// Restocked: ticks off the open "Buy <name>" entry, so the list only holds what's still needed.
    static func bought(_ name: String, context: ModelContext) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        let open = (try? context.fetch(FetchDescriptor<CaptureItem>(predicate: #Predicate { !$0.done }))) ?? []
        var changed = false
        for item in open where ShoppingLogic.isEntry(item.text, for: n) {
            item.done = true
            changed = true
        }
        if changed { try? context.save() }
    }
}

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
