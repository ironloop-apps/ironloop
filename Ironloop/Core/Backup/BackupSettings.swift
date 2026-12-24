import Foundation

/// The choices kept outside the database that a restored phone should have too. Not in here:
/// "Reminders on this device" and the server's address and token, which belong to one device,
/// and what was already sent to Apple Health, which belongs to that phone's Health.
enum BackupSettings {
    static let path = "settings.plist"

    private static let keys = [
        "gym.weightUnit", "gym.focus.minutes", "home.hidden", "doctor.questions", "meals.waiting", "capture.promised",
        "health.undated", "health.saveWorkouts", "health.saveMeals", "health.syncWeight",
    ]
    /// The pack size you last refilled, per medicine.
    private static let prefixes = ["refill.last."]
    /// Weights already taken over from Health: one you deleted in Body must not come back. Added
    /// to what this phone knows, never instead of it.
    private static let seen = "health.seenWeights"

    static func collect(_ all: [String: Any]) -> Data? {
        let picked = all.filter { key, _ in keys.contains(key) || key == seen || prefixes.contains { key.hasPrefix($0) } }
        return try? PropertyListSerialization.data(fromPropertyList: picked, format: .binary, options: 0)
    }

    static func apply(_ data: Data, to defaults: UserDefaults) {
        guard let saved = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return }
        for (key, value) in saved where keys.contains(key) || prefixes.contains(where: { key.hasPrefix($0) }) {
            defaults.set(value, forKey: key)
        }
        if let old = saved[seen] as? [String] {
            defaults.set(Set(old).union(defaults.stringArray(forKey: seen) ?? []).sorted(), forKey: seen)
        }
    }

    /// When the server got a backup, from its name there: "20261224T101500.000000000Z-1a2b3c4d.bin".
    static func date(ofVersion name: String) -> Date? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss"
        return name.count > 15 ? f.date(from: String(name.prefix(15))) : nil
    }
}
