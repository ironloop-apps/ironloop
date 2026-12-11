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
}

enum ShoppingLogic {
    static func alreadyListed(_ name: String, in texts: [String]) -> Bool {
        let n = name.lowercased()
        return texts.contains { $0.lowercased().contains(n) }
    }

    /// True when this change is the one that makes the item low (not every tap while low).
    static func justWentLow(before: Int, after: Int, lowAt: Int?) -> Bool {
        guard let lowAt else { return false }
        return before > lowAt && after <= lowAt
    }
}
