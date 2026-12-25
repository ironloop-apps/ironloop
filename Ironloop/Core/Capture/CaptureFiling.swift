import Foundation
import SwiftData

/// Files a note on the phone, by simple rules: what Capture did before it could log things, and still
/// does when there is no server or the assistant is off. `CaptureSorter` may find it a better list
/// later.
@MainActor
enum CaptureFiling {
    /// `promised`: Siri says the time back, so it stands.
    @discardableResult
    static func file(_ text: String, said: Date = .now, promised: Bool = false, context: ModelContext) -> CaptureItem {
        CaptureLists.seedIfNeeded(context)
        let lists = (try? context.fetch(FetchDescriptor<CaptureList>())) ?? []
        let item = CaptureItem(text: text, list: CaptureRules.guessKey(text, available: lists.map(\.key)))
        item.createdAt = said
        item.unsorted = text
        item.remindAt = CaptureRules.remindDate(text, now: said).flatMap { $0 > .now ? $0 : nil }
        if item.remindAt != nil {
            item.text = CaptureRules.withoutDate(text)
            item.timePromised = promised
        }
        context.insert(item)
        try? context.save()
        return item
    }
}
