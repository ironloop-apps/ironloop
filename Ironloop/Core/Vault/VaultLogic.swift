import Foundation

/// Opening the vault: which key it is, and that its owner was asked for it. Kept free of the Keychain so that every way
/// through can be tested.
struct VaultDoor<Key: Equatable> {
    /// This device's own key. Asks for Face ID or the passcode, and throws when that isn't given; nil when there is no key.
    let ask: () throws -> Key?
    /// Puts a key in the Keychain. That alone asks nobody.
    let keep: (Key) throws -> Void
    /// Puts another one in its place.
    let replace: (Key) throws -> Void
    /// The copy that goes along with backups, if this device's backup key opens it.
    let readCopy: () -> Key?
    let writeCopy: (Key) throws -> Void
    /// Whether it opens what is here. Any does while there is nothing.
    let fits: (Key) -> Bool
    /// Nothing was ever put in it.
    let isNew: () -> Bool
    let make: () -> Key

    /// Never returns a key without `ask` having gone well: every way out is behind it.
    func open() throws -> Key {
        guard let own = try ask() else {
            // After a restore on a new device, or the very first time.
            let key: Key
            if let spare = readCopy() {
                guard fits(spare) else { throw CocoaError(.fileReadNoPermission) }
                key = spare
            } else {
                // A new key can't open what is already here; keep that for the right one.
                guard isNew() else { throw CocoaError(.fileReadNoPermission) }
                key = make()
                // The copy first: nothing is ever sealed with a key that a backup couldn't bring back.
                try writeCopy(key)
            }
            try keep(key)
            // Not given now, the key is in its place all the same, and the next try asks for it.
            guard let asked = try ask() else { throw CocoaError(.fileReadNoPermission) }
            return asked
        }
        let opens = fits(own), spare = readCopy()
        if !opens, let spare, fits(spare) {
            // After a restore the vault here belongs to another key than this device's.
            try replace(spare)
            return spare
        }
        // Missing, or sealed with an older backup key: the next backup could not be opened from it.
        if opens, spare != own { try? writeCopy(own) }
        return own
    }
}

/// Pure rules for the vault's idle lock, empty-state display and dialog visibility.
enum VaultLogic {
    /// 5 minutes without a touch locks the vault.
    static let idleTimeout: TimeInterval = 300

    /// Whether the vault should lock for idleness at `now`.
    /// Never locks by idleness while an edit form with unsaved changes is open.
    static func shouldIdleLock(
        isUnlocked: Bool,
        hasUnsavedForm: Bool,
        lastActivity: Date,
        now: Date,
        timeout: TimeInterval = idleTimeout
    ) -> Bool {
        guard isUnlocked, !hasUnsavedForm else { return false }
        return now.timeIntervalSince(lastActivity) >= timeout
    }

    /// Seconds until the next idle check should run.
    static func nextCheckDelay(
        hasUnsavedForm: Bool,
        lastActivity: Date,
        now: Date,
        timeout: TimeInterval = idleTimeout
    ) -> TimeInterval {
        if hasUnsavedForm { return 15 }
        return max(1, timeout - now.timeIntervalSince(lastActivity))
    }

    /// Shows the empty-vault card only when not searching, so hidden matches aren't pushed down by it.
    static func showsEmptyMain(normalCount: Int, isSearching: Bool) -> Bool {
        normalCount == 0 && !isSearching
    }

    /// Delete dialogs show the entry title and sit above overlays, so they must close unless open, active and uncaptured.
    static func keepsDeleteDialogOpen(isOpen: Bool, isActive: Bool, isCaptured: Bool) -> Bool {
        isOpen && isActive && !isCaptured
    }
}
