import Foundation

/// Puts a downloaded backup in place of what is on the phone, before the database opens.
/// Nothing is deleted until everything is in place: an interrupted swap carries on at the
/// next launch, a failed one puts the old data back and keeps the download for another try.
enum RestoreSwap {
    /// SwiftData keeps large photos (marked external storage) in this folder beside the store.
    static let externalDataPath = ".default_SUPPORT/_EXTERNAL_DATA"
    static let pendingName = "PendingRestore"
    static let asideName = "BeforeRestore"

    /// In the download, and where it belongs. The logs belong to the old database.
    private static let places: [(from: String, to: String, alongside: [String])] = [
        ("db/default.store", "default.store", ["default.store-wal", "default.store-shm"]),
        ("external", externalDataPath, []),
        ("vault", "Vault", []),
    ]

    @discardableResult
    static func apply(in support: URL) -> Bool {
        let fm = FileManager.default
        let pending = support.appendingPathComponent(pendingName, isDirectory: true)
        let aside = support.appendingPathComponent(asideName, isDirectory: true)
        func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }
        func move(_ from: URL, _ to: URL) throws {
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: from, to: to)
        }
        guard exists(pending) else {
            // finished last time, but not tidied up
            try? fm.removeItem(at: aside)
            return false
        }
        do {
            for place in places {
                let new = pending.appendingPathComponent(place.from)
                // not in the backup, or already moved before an interruption
                guard exists(new) else { continue }
                for path in place.alongside + [place.to] {
                    let live = support.appendingPathComponent(path), kept = aside.appendingPathComponent(path)
                    if exists(live), !exists(kept) { try move(live, kept) }
                }
                try move(new, support.appendingPathComponent(place.to))
            }
        } catch {
            for place in places {
                let live = support.appendingPathComponent(place.to), new = pending.appendingPathComponent(place.from)
                guard exists(aside.appendingPathComponent(place.to)) else { continue }
                if exists(live), !exists(new) { try? move(live, new) }
                for path in [place.to] + place.alongside {
                    let kept = aside.appendingPathComponent(path)
                    if exists(kept) { try? move(kept, support.appendingPathComponent(path)) }
                }
            }
            return false
        }
        try? fm.removeItem(at: pending)
        try? fm.removeItem(at: aside)
        return true
    }
}
