import Foundation

/// Puts a downloaded backup in place of what is on the phone, before the database opens.
/// Nothing is deleted until everything is in place: an interrupted swap carries on at the
/// next launch, a failed one puts the old data back and keeps the download for another try.
enum RestoreSwap {
    /// SwiftData keeps large photos (marked external storage) in this folder beside the store.
    static let externalDataPath = ".default_SUPPORT/_EXTERNAL_DATA"
    static let pendingName = "PendingRestore"
    static let asideName = "BeforeRestore"

    /// In the download: the name (never the key itself) of the key that opens it.
    static let keyIDPath = "key.id"

    enum KeyCheck: Equatable {
        /// The current key is right, or there is no telling (made ready by an older version).
        case fine
        /// The app was closed halfway through choosing another backup: this is the right one.
        case use(Data)
        /// Neither opens it: putting it in place would leave a vault nobody can open.
        case wrong
    }

    /// Which key belongs to the waiting download. `spare` is the one kept while a second restore
    /// takes the place of the first.
    static func checkKey(id: String?, current: Data?, spare: Data?, name: (Data) -> String) -> KeyCheck {
        guard let id else { return .fine }
        if let current, name(current) == id { return .fine }
        if let spare, name(spare) == id { return .use(spare) }
        return .wrong
    }

    /// In the download, and where it belongs. The logs belong to the old database.
    private static let places: [(from: String, to: String, alongside: [String], inStore: Bool)] = [
        ("db/default.store", "default.store", ["default.store-wal", "default.store-shm"], true),
        ("external", externalDataPath, [], true),
        ("vault", "Vault", [], false),
    ]

    /// Whether a swap was cut off halfway: some of the old data is still set aside. A failed one
    /// that was put back leaves empty folders at most.
    static func begun(in support: URL) -> Bool {
        let aside = support.appendingPathComponent(asideName, isDirectory: true)
        guard let all = FileManager.default.enumerator(at: aside, includingPropertiesForKeys: [.isDirectoryKey]) else { return false }
        return all.contains { ($0 as? URL).map { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == false } ?? false }
    }

    /// `store`: the folder with the database, when it isn't `support` itself (an App Group has its own).
    @discardableResult
    static func apply(in support: URL, store: URL? = nil,
                      moveItem: (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }) -> Bool {
        let fm = FileManager.default
        func home(_ inStore: Bool) -> URL { inStore ? store ?? support : support }
        let pending = support.appendingPathComponent(pendingName, isDirectory: true)
        let aside = support.appendingPathComponent(asideName, isDirectory: true)
        // A folder for each place that had nothing in it, so that is still known when the app was closed in between.
        func wasEmpty(_ from: String) -> URL { aside.appendingPathComponent("empty/\(from)", isDirectory: true) }
        func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }
        func move(_ from: URL, _ to: URL) throws {
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try moveItem(from, to)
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
                    let live = home(place.inStore).appendingPathComponent(path), kept = aside.appendingPathComponent(path)
                    if exists(live), !exists(kept) { try move(live, kept) }
                }
                if !exists(aside.appendingPathComponent(place.to)) {
                    try fm.createDirectory(at: wasEmpty(place.from), withIntermediateDirectories: true)
                }
                try move(new, home(place.inStore).appendingPathComponent(place.to))
            }
        } catch {
            for place in places {
                let live = home(place.inStore).appendingPathComponent(place.to), new = pending.appendingPathComponent(place.from)
                if exists(aside.appendingPathComponent(place.to)) || exists(wasEmpty(place.from)), exists(live), !exists(new) { try? move(live, new) }
                // What you put there from now on is yours.
                if !exists(live) { try? fm.removeItem(at: wasEmpty(place.from)) }
                // the logs may be aside even when the database itself couldn't be
                for path in [place.to] + place.alongside {
                    let kept = aside.appendingPathComponent(path)
                    if exists(kept) { try? move(kept, home(place.inStore).appendingPathComponent(path)) }
                }
            }
            return false
        }
        try? fm.removeItem(at: pending)
        try? fm.removeItem(at: aside)
        return true
    }
}
