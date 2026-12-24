import SwiftData
import UIKit

/// Asks the server for the right list for each new note. A note waits in `unsorted` until
/// that has happened, so one written just before leaving the app, offline, or through Siri is
/// sorted the next time the app comes forward, instead of staying in Inbox for good.
@MainActor
enum CaptureSorter {
    private static var current: Task<Void, Never>?

    /// Notes whose time Siri read back to you: that time stands, whatever the server makes of it.
    static var promisedTimes: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "capture.promised") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "capture.promised") }
    }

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
        catchUpOnce(context)
        guard ServerConfig.isConfigured else { return }
        let waiting = (try? context.fetch(FetchDescriptor<CaptureItem>(
            predicate: #Predicate { $0.unsorted != nil && !$0.done },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))) ?? []
        guard !waiting.isEmpty else { return }
        let lists = (try? context.fetch(FetchDescriptor<CaptureList>(sortBy: [SortDescriptor(\.order)]))) ?? []
        let keys = Set(lists.map(\.key)), info = lists.map { ServerAPI.ListInfo(key: $0.key, name: $0.sortingName) }
        var busy = 0
        for item in waiting.prefix(20) {
            // Deleted while an earlier one was being sorted: it must not even be read.
            guard !Task.isCancelled, item.modelContext != nil, !item.isDeleted, let text = item.unsorted else { continue }
            do {
                let sorted = try await ServerAPI.sortCapture(text, written: item.createdAt, lists: info)
                // Moved, finished or deleted by hand while the answer was on its way: that stands.
                guard item.modelContext != nil, !item.isDeleted, item.unsorted == text, !item.done else { continue }
                item.unsorted = nil
                let promised = promisedTimes.remove(item.id.uuidString) != nil
                if keys.contains(sorted.bucket) {
                    item.bucketRaw = sorted.bucket
                    if !sorted.title.isEmpty { item.text = sorted.title }
                    if !promised, let r = sorted.remind_at, let date = CaptureRules.parseRemindAt(r), date > .now { item.remindAt = date }
                }
            } catch ServerAPI.Failure.oddAnswer {
                // The assistant couldn't answer just now. Worth asking again, but not for ever:
                // after a few days the phone's own guess stays.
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
        for item in left where item.unsorted == nil && item.remindAt == nil { item.unsorted = item.text }
    }
}
