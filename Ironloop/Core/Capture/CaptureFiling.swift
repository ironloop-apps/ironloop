import Foundation
import SwiftData

/// Files a note on the phone, by simple rules: what Capture did before it could log things, and still
/// does when there is no server or the assistant is off. `CaptureSorter` may find it a better list
/// later.
@MainActor
enum CaptureFiling {
    /// `promised`: Siri says the time back, so it stands. When `listKey` is a non-Inbox list,
    /// the entry goes straight there without waiting for server sorting; in Reminders
    /// only a time the phone can't read is still asked for.
    @discardableResult
    static func file(_ text: String, in listKey: String? = nil, said: Date = .now, promised: Bool = false, context: ModelContext) -> CaptureItem {
        CaptureLists.seedIfNeeded(context)
        let lists = (try? context.fetch(FetchDescriptor<CaptureList>())) ?? []
        let keys = lists.map(\.key)
        let direct = listKey.flatMap { CaptureRules.directListKey(selected: $0, available: keys) }
        let item = CaptureItem(text: text, list: direct ?? CaptureRules.guessKey(text, available: keys))
        item.createdAt = said
        item.remindAt = CaptureRules.remindDate(text, now: said).flatMap { $0 > .now ? $0 : nil }
        item.unsorted = CaptureSorting.readsAgain(in: direct, remindAt: item.remindAt) ? text : nil
        if item.remindAt != nil {
            item.text = CaptureRules.withoutDate(text)
            item.timePromised = promised
        }
        context.insert(item)
        try? context.save()
        return item
    }
}
