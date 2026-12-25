import Foundation

/// Rules for tidying records that two devices created for the same thing before iCloud
/// brought them together (both seeded the same plan day, both ticked the same dose).
enum SyncLogic {
    /// The records to delete: for every key with more than one record, all but the one with
    /// the highest score. Ties keep the one that comes first. A nil key is never a duplicate.
    static func extras<T, K: Hashable>(_ items: [T], key: (T) -> K?, score: (T) -> Int) -> [T] {
        var best: [K: (index: Int, score: Int)] = [:]
        for (i, item) in items.enumerated() {
            guard let k = key(item) else { continue }
            let s = score(item)
            if let b = best[k], b.score >= s { continue }
            best[k] = (i, s)
        }
        return items.enumerated().compactMap { i, item in
            guard let k = key(item), let b = best[k], b.index != i else { return nil }
            return item
        }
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

    /// What a restore can't promise while iCloud brings changes in both directions.
    static func restoreNote(syncAvailable: Bool) -> String {
        syncAvailable ? " iCloud may bring newer changes back, and what is restored can reach your other devices." : ""
    }

    static func deviceWord(isPad: Bool) -> String { isPad ? "iPad" : "phone" }
    static func appleDeviceWord(isPad: Bool) -> String { isPad ? "iPad" : "iPhone" }
}
