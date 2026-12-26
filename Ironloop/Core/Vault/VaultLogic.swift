import Foundation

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
