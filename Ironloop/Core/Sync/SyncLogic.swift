import Foundation

/// Rules for tidying records that two devices created for the same thing before iCloud
/// brought them together (both seeded the same plan day, both ticked the same dose).
enum SyncLogic {
    /// The records to delete: for every key with more than one record, all but the one with
    /// the highest score. Ties keep the one that comes first. A nil key is never a duplicate.
    /// The score is worked out only for the records of a key that occurs twice or more: it can be costly (every set of
    /// a workout), and for every other record it decides nothing.
    static func extras<T, K: Hashable>(_ items: [T], key: (T) -> K?, score: (T) -> Int) -> [T] {
        var groups: [K: [Int]] = [:]
        for (i, item) in items.enumerated() {
            if let k = key(item) { groups[k, default: []].append(i) }
        }
        var drop = Set<Int>()
        for (_, same) in groups where same.count > 1 {
            var best = same[0], top = score(items[best])
            for i in same.dropFirst() {
                let s = score(items[i])
                if s > top { (best, top) = (i, s) }
            }
            drop.formUnion(same.filter { $0 != best })
        }
        return items.indices.filter { drop.contains($0) }.map { items[$0] }
    }

    /// Only one device clears away duplicates. Two that did it at the same moment could each keep
    /// their own copy and delete the other's, and then both are gone: a dose you took reads as not
    /// taken. The iPhone does it; the iPad shows the result once it syncs.
    static func tidiesHere(isPad: Bool) -> Bool { !isPad }

    /// The time to note for a tap at `when`, so it is later than everything said about the same thing.
    /// Nil when that came after the tap: a widget's can be handled much later (`now`). In whole
    /// seconds, which iCloud can't round differently for two records of one tap.
    static func tapTime(_ when: Date, now: Date, last: Date?) -> Date? {
        let whole = Date(timeIntervalSince1970: when.timeIntervalSince1970.rounded(.down))
        guard let last else { return whole }
        if last > when, last <= now, now.timeIntervalSince(when) > 1 { return nil }
        // The other device's clock may be ahead: this is still the later one.
        return max(whole, Date(timeIntervalSince1970: (last.timeIntervalSince1970 + 1).rounded(.up)))
    }

    /// A list you renamed, gave another icon or moved wins over a fresh default.
    static func listScore(renamed: Bool, newSymbol: Bool, moved: Bool) -> Int {
        (renamed ? 4 : 0) + (newSymbol ? 2 : 0) + (moved ? 1 : 0)
    }

    /// The starting lists still to be made, as positions in `keys`. None once there is an Inbox: the
    /// lists have come from your other device then, and one missing is one you deleted.
    static func listsToSeed(_ keys: [String], existing: [String], inbox: String) -> [Int] {
        existing.contains(inbox) ? [] : keys.indices.filter { !existing.contains(keys[$0]) }
    }

    /// The one record that counts for every key: the highest score, the first on a tie. In order.
    static func single<T, K: Hashable>(_ items: [T], key: (T) -> K, score: (T) -> Int) -> [T] {
        let drop = Set(extras(Array(items.indices), key: { key(items[$0]) }, score: { score(items[$0]) }))
        return items.indices.filter { !drop.contains($0) }.map { items[$0] }
    }

    /// What to delete and what to add, so that `items` say exactly `wanted`. Two that say the same are
    /// two: only as many stay as are wanted.
    static func difference<T, V: Equatable>(_ items: [T], _ value: (T) -> V, to wanted: [V]) -> (drop: [T], add: [V]) {
        var add = wanted
        let drop = items.filter { item in
            guard let i = add.firstIndex(of: value(item)) else { return true }
            add.remove(at: i)
            return false
        }
        return (drop, add)
    }

    /// What is logged for one dose, out of every record of it. Two devices can each have logged it
    /// offline: taken wins over skipped, on every screen and in every action.
    static func dose<T>(_ logs: [T], taken: (T) -> Bool, skipped: (T) -> Bool) -> T? {
        single(logs, key: { _ in 0 }, score: { doseScore(taken: taken($0), skipped: skipped($0)) }).first
    }

    /// One text out of two copies of the same field: nothing in either is lost. Entries are compared
    /// whole, so "egg" isn't taken to be in "eggplant".
    static func joined(_ kept: String, _ other: String) -> String {
        func entries(_ s: String) -> Set<String> {
            Set(s.components(separatedBy: CharacterSet(charactersIn: ",;\n"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
        }
        let a = entries(kept), b = entries(other)
        if b.isSubset(of: a) { return kept }
        if a.isSubset(of: b) { return other }
        return kept.trimmingCharacters(in: .whitespacesAndNewlines) + "\n" + other.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// For a field that holds one thing, such as a name.
    static func filled(_ kept: String, _ other: String) -> String {
        kept.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? other : kept
    }

    /// Bills whose calendar event this device looks after and that are gone: deleted on another one.
    static func gone(known: [String], now: [String]) -> [String] {
        Set(known).subtracting(now).sorted()
    }

    /// A plan day still exactly as the app first made it scores 0; one you've changed scores
    /// higher, so your edits win over a fresh device's untouched copy.
    static func dayScore(name: String, exerciseIDs: [String], template: (name: String, exerciseIDs: [String])?) -> Int {
        guard let template else { return 1 + exerciseIDs.count }
        let untouched = name == template.name && exerciseIDs == template.exerciseIDs
        return untouched ? 0 : 1 + exerciseIDs.count
    }

    /// A logged dose beats a skipped one, which beats an empty record.
    static func doseScore(taken: Bool, skipped: Bool) -> Int {
        taken ? 2 : (skipped ? 1 : 0)
    }

    /// How much an emergency card holds, so the filled-in one survives.
    static func filledCount(_ fields: [String], extra: Int = 0) -> Int {
        fields.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count + extra
    }

    /// Whether this device sends reminders when nothing is chosen in Settings. Your iPhone and iPad
    /// share the same data, so the iPhone reminds and the iPad stays quiet.
    static func defaultRemindersHere(isPad: Bool) -> Bool { !isPad }

    /// Shown in Meds, Habits and Capture when reminders are off on this device.
    static func remindersOffNote(syncAvailable: Bool) -> String {
        syncAvailable
            ? "Reminders come from your other device. Turn them on here too and both will alert you."
            : "Reminders are off on this device."
    }

    static func remindersOnButton(syncAvailable: Bool) -> String { syncAvailable ? "Turn on here too" : "Turn on here" }

    /// Footer for the "This device" section in Settings.
    static func settingsDeviceFooter(syncAvailable: Bool, remindersHere: Bool) -> String {
        if syncAvailable {
            return "Your data syncs with your other devices through your private iCloud. The vault stays on each device. "
                + (remindersHere
                    ? "Keep reminders on for one device so alerts and calendar entries don't come twice."
                    : "Reminders come from your other device. Turn them on here too and alerts and calendar entries come on both.")
        }
        let what = "medicine, habit, stock and capture reminders, plus bill dates in your calendar."
        return remindersHere ? what.prefix(1).uppercased() + what.dropFirst() : "Off on this device: " + what
    }

    /// What a restore does when iCloud is on: mirroring isn't reset, so iCloud brings back
    /// later edits and deletions made elsewhere.
    static func restoreNote(syncAvailable: Bool) -> String {
        syncAvailable
            ? " With iCloud on, Restore brings back only what iCloud no longer has; later edits and deletions made elsewhere come back."
            : ""
    }

    static func restoreConfirmTitle(syncAvailable: Bool) -> String {
        syncAvailable ? "Restore from the backup?" : "Replace everything with the backup?"
    }

    static func restoreConfirmMessage(syncAvailable: Bool, deviceWord: String, backupDateText: String?) -> String {
        if syncAvailable {
            let lead = backupDateText.map { "The backup is from \($0)." } ?? ""
            let note = "With iCloud on, Restore brings back only what iCloud no longer has; later edits and deletions made elsewhere come back. Your vault on this \(deviceWord) is replaced."
            return lead.isEmpty ? note : "\(lead) \(note)"
        }
        if let backupDateText {
            return "The backup is from \(backupDateText). Anything added on this \(deviceWord) since then is lost."
        }
        return "Everything on this \(deviceWord) is replaced with the latest backup."
    }

    static func restoreFooter(syncAvailable: Bool, deviceWord: String) -> String {
        if syncAvailable {
            return "Replaces the vault and settings on this \(deviceWord) with the latest backup, keeping Reminders on this device as it is here. With iCloud on, Restore brings back only what iCloud no longer has; later edits and deletions made elsewhere come back."
        }
        return "Replaces everything on this \(deviceWord) with the latest backup, with your choices for weights, the Home screen and Apple Health. Reminders on this device stays as it is here."
    }

    static func restoreReadyMessage(syncAvailable: Bool, dateText: String?) -> String {
        let base = "Close Ironloop, then open it again\(dateText.map { " to get the backup from \($0)" } ?? " to finish the restore")."
        return base + restoreNote(syncAvailable: syncAvailable)
    }

    static func deviceWord(isPad: Bool) -> String { isPad ? "iPad" : "phone" }
    static func appleDeviceWord(isPad: Bool) -> String { isPad ? "iPad" : "iPhone" }
}

/// What was changed in an open form. Only that is saved: the rest may have been changed on another
/// device while the form was open, and must not go back to how it was.
struct FormEdits<Fields> {
    /// How the form opened; nil for a new record, where everything counts.
    let was: Fields?
    let now: Fields

    func changed<V: Equatable>(_ field: KeyPath<Fields, V>) -> Bool {
        guard let was else { return true }
        return was[keyPath: field] != now[keyPath: field]
    }
}
