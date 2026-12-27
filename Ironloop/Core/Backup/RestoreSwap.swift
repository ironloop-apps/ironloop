import Foundation

/// Puts a downloaded backup in place of what is on the phone, before the database opens.
/// Nothing is deleted until the database has opened with it: an interrupted swap carries on at the
/// next launch, a failed one puts the old data back and keeps the download for another try.
enum RestoreSwap {
    /// SwiftData keeps large photos (marked external storage) in this folder beside the store.
    static let externalDataPath = ".default_SUPPORT/_EXTERNAL_DATA"
    static let pendingName = "PendingRestore"
    static let asideName = "BeforeRestore"
    /// The old data once the swap is done, until the new database has opened, with what is left of the download.
    static let keptName = "UntilOpened", restName = "download"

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
        // Closed while that was put back, or while this was finished: from the start again.
        if exists(pending), waitsForOpening(in: support), !takeBack(in: support, store: store, moveItem: moveItem) { return false }
        // You have used the old data since: only when you ask for it again.
        if tookBack(in: support), !begun(in: support) { return false }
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
                // the logs may be aside even when the database itself couldn't be, but never go beside the new one
                for path in [place.to] + place.alongside {
                    let kept = aside.appendingPathComponent(path)
                    if exists(kept) { try? move(kept, home(place.inStore).appendingPathComponent(path)) }
                    if path == place.to, exists(kept) || exists(wasEmpty(place.from)) { break }
                }
            }
            return false
        }
        // The old data under its new name first: from then on it is known to be the old.
        let kept = support.appendingPathComponent(keptName, isDirectory: true)
        // Not known as that, the next launch would delete it: then all of this waits until then.
        if exists(aside) { do { try fm.moveItem(at: aside, to: kept) } catch { return false } }
        try? fm.moveItem(at: pending, to: kept.appendingPathComponent(restName, isDirectory: true))
        try? fm.removeItem(at: pending)
        return true
    }

    /// Everything in the download is in its place, only the old data couldn't be moved out of the way for good: the
    /// next launch does that. Until then there is nothing left to cancel, and no room for another restore.
    static func finishing(in support: URL) -> Bool {
        let pending = support.appendingPathComponent(pendingName, isDirectory: true)
        return FileManager.default.fileExists(atPath: pending.path) && begun(in: support)
            && !places.contains { FileManager.default.fileExists(atPath: pending.appendingPathComponent($0.from).path) }
    }

    static func waitsForOpening(in support: URL) -> Bool {
        FileManager.default.fileExists(atPath: support.appendingPathComponent(keptName).path)
    }

    /// The old data is on its way back: with no database there, an empty one would be made, and that would open.
    static func puttingBack(in support: URL) -> Bool {
        waitsForOpening(in: support) && FileManager.default.fileExists(atPath: support.appendingPathComponent(pendingName).path)
    }

    /// Of what is on its way back, the database and its photos have arrived: opening it makes no empty one, whatever else still waits.
    static func databaseIsBack(in support: URL, store: URL? = nil) -> Bool {
        let fm = FileManager.default, kept = support.appendingPathComponent(keptName, isDirectory: true)
        return places.filter(\.inStore).allSatisfy {
            fm.fileExists(atPath: (store ?? support).appendingPathComponent($0.to).path) && !fm.fileExists(atPath: kept.appendingPathComponent($0.to).path)
        }
    }

    /// The new database opened: the old data can go.
    static func opened(in support: URL) {
        let kept = support.appendingPathComponent(keptName)
        do { try drop(kept) } catch { try? FileManager.default.removeItem(at: kept) }
    }

    /// Gone in one step: half of it left would be put back one day.
    private static func drop(_ kept: URL) throws {
        let fm = FileManager.default, home = kept.deletingLastPathComponent()
        // A name of its own: one left from earlier that can't be removed is never in the way.
        for old in (try? fm.contentsOfDirectory(atPath: home.path)) ?? [] where old.hasPrefix("Opened-") && old.hasSuffix(".trash") {
            try? fm.removeItem(at: home.appendingPathComponent(old))
        }
        let gone = home.appendingPathComponent("Opened-\(UUID().uuidString).trash", isDirectory: true)
        try fm.moveItem(at: kept, to: gone)
        try? fm.removeItem(at: gone)
    }

    /// In a download whose database didn't open: it isn't tried again by itself. Restoring again brings a new one.
    private static let tookBackPath = "didnt.open"
    static func tookBack(in support: URL) -> Bool {
        FileManager.default.fileExists(atPath: support.appendingPathComponent(pendingName).appendingPathComponent(tookBackPath).path)
    }
    static func dontRetry(in support: URL) {
        try? Data().write(to: support.appendingPathComponent(pendingName).appendingPathComponent(tookBackPath))
    }

    /// It didn't open: the old data comes back, and the download waits again, for a newer version of the app maybe.
    /// Closed in the middle, it goes on where it was. False when that couldn't be done.
    static func takeBack(in support: URL, store: URL? = nil,
                         moveItem: (URL, URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: $1) }) -> Bool {
        let fm = FileManager.default
        let pending = support.appendingPathComponent(pendingName, isDirectory: true), kept = support.appendingPathComponent(keptName, isDirectory: true)
        func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }
        func move(_ from: URL, _ to: URL) throws {
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try moveItem(from, to)
        }
        guard exists(kept) else { return false }
        func putBack() throws {
            let rest = kept.appendingPathComponent(restName, isDirectory: true)
            if exists(rest), !exists(pending) { try move(rest, pending) }
            for place in places {
                let home = place.inStore ? store ?? support : support, live = home.appendingPathComponent(place.to)
                let old = kept.appendingPathComponent(place.to), empty = kept.appendingPathComponent("empty/\(place.from)", isDirectory: true)
                guard exists(old) || exists(empty) else { continue }
                let new = pending.appendingPathComponent(place.from)
                if exists(live), !exists(new) {
                    // Its logs, made while trying to open it. First, as later on they are the old one's.
                    for path in place.alongside where exists(home.appendingPathComponent(path)) { try fm.removeItem(at: home.appendingPathComponent(path)) }
                    try move(live, new)
                }
                // The database last: with it back, this place is done.
                for path in place.alongside + [place.to] where exists(kept.appendingPathComponent(path)) { try move(kept.appendingPathComponent(path), home.appendingPathComponent(path)) }
                if exists(empty) { try fm.removeItem(at: empty) }
            }
            try drop(kept)
        }
        // Halfway there is no database at all, and the app would go on with an empty one. It goes on where it was, so once more.
        do { try putBack() } catch { do { try putBack() } catch { return false } }
        return true
    }
}
