import SwiftData
import UIKit

/// Asks the server for the right list for each new note. A note waits in `unsorted` until
/// that has happened, so one written just before leaving the app, offline, or through Siri is
/// sorted the next time the app comes forward, instead of staying in Inbox for good.
@MainActor
enum CaptureSorter {
    private static var current: Task<Void, Never>?

    static func run(context: ModelContext) async {
        // One at a time: a note added meanwhile is picked up by the run after this one.
        while let running = current { await running.value }
        // Leaving the app no longer cuts the answer off (it takes a few seconds).
        // It clears itself as its last step: anyone waiting must never find a finished one still
        // here, or they would ask it again and again without letting the app go on.
        let task = Task {
            await pass(context)
            current = nil
        }
        let hold = BackgroundHold("Sort note") { task.cancel() }
        current = task
        await task.value
        hold.end()
    }

    private static func pass(_ context: ModelContext) async {
        // An older note may have been moved or changed on another device: it waits for iCloud's
        // changes. One written here just now doesn't.
        let caughtUp = CloudSync.caughtUp, since = CloudSync.inFront ?? .now
        if caughtUp { catchUpOnce(context) }
        guard ServerConfig.isConfigured else { return }
        let waiting = (try? context.fetch(FetchDescriptor<CaptureItem>(
            predicate: #Predicate { $0.unsorted != nil && !$0.done },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)])))?.filter { caughtUp || $0.createdAt >= since } ?? []
        guard !waiting.isEmpty else { return }
        let lists = (try? context.fetch(FetchDescriptor<CaptureList>(sortBy: [SortDescriptor(\.order)]))) ?? []
        let keys = Set(lists.map(\.key)), info = lists.map { ServerAPI.ListInfo(key: $0.key, name: $0.sortingName) }
        var busy = 0
        for item in waiting.prefix(20) {
            // Deleted while an earlier one was being sorted: it must not even be read.
            guard !Task.isCancelled, item.modelContext != nil, !item.isDeleted, let text = item.unsorted else { continue }
            // Marked for the Vault: it goes to the server once, not again.
            if CaptureSorting.isForVault(item.text) || CaptureSorting.isForVault(text) { item.unsorted = nil; continue }
            // What the note shows as it is sent: a time the phone read is already out of its words, so it can differ from `text`.
            let shown = item.text
            do {
                let sorted = try await ServerAPI.sortCapture(text, written: item.createdAt, lists: info)
                guard item.modelContext != nil, !item.isDeleted else { continue }
                // A secret is marked even when the note was moved, given a time or ticked off meanwhile: only its words change.
                let marked = CaptureSorting.title(sorted.title, for: text).flatMap { CaptureSorting.isForVault($0) ? $0 : nil }
                // Not over an edit made while the answer was on its way.
                if let marked, item.text == shown { item.text = marked }
                // Moved, finished or deleted by hand while the answer was on its way: that stands.
                guard item.unsorted == text, !item.done else { try? context.save(); continue }
                item.unsorted = nil
                let date = sorted.remind_at.flatMap(CaptureRules.parseRemindAt)
                if keys.contains(sorted.bucket) {
                    item.bucketRaw = CaptureSorting.list(now: item.bucketRaw, read: sorted.bucket, available: keys)
                    // The title leaves a time out: only when the reminder says it instead.
                    if marked == nil, let title = CaptureSorting.title(sorted.title, for: text, remindAt: item.timePromised ? item.remindAt : date),
                       sorted.remind_at == nil || (date ?? .distantPast) > .now { item.text = title }
                }
                // A reminder still ahead is kept, as before.
                if marked != nil || keys.contains(sorted.bucket), !item.timePromised, let date, date > .now { item.remindAt = date }
            } catch ServerAPI.Failure.oddAnswer, ServerAPI.Failure.pageUnreadable {
                // The assistant couldn't answer just now, or refused this note for good (4xx). Worth
                // asking again, but not for ever: after a few days the phone's own guess stays.
                // Either way the older notes are not held up. (A server without this route is another
                // matter: the general catch below stops the round.)
                giveUpIfOld(item)
            } catch ServerAPI.Failure.busy {
                // One slow note must not hold up the older ones; a busy server stops the round.
                giveUpIfOld(item)
                busy += 1
                if busy == 2 { break }
            } catch {
                break // no server just now: next time
            }
            try? context.save()
        }
        CaptureNotifier.reschedule(context: context)
    }

    private static func giveUpIfOld(_ item: CaptureItem) {
        guard item.modelContext != nil, !item.isDeleted, item.createdAt < .now.addingTimeInterval(-3 * 86400) else { return }
        item.unsorted = nil
    }

    /// Notes from the last days that were left in Inbox before notes could wait for their list.
    private static func catchUpOnce(_ context: ModelContext) {
        let flag = "capture.caughtUp"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        UserDefaults.standard.set(true, forKey: flag)
        let since = Date.now.addingTimeInterval(-3 * 86400), inbox = CaptureBucket.inbox.rawValue
        let left = (try? context.fetch(FetchDescriptor<CaptureItem>(
            predicate: #Predicate { !$0.done && $0.bucketRaw == inbox && $0.createdAt > since }))) ?? []
        for item in left where item.unsorted == nil && item.remindAt == nil && !CaptureSorting.isForVault(item.text) { item.unsorted = item.text }
    }
}
