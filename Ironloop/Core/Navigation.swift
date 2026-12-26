import Foundation

/// The pages left open in each part of the iPad sidebar.
///
/// Picking another part makes the split view empty the stack beside it, a moment before or after the
/// pick itself. That is not you going back, so it is not remembered as such.
struct PaneMemory<Key: Hashable, Path> {
    /// Going back to the first page and picking another part within this time is the split view's doing.
    static var moment: TimeInterval { 0.3 }

    private(set) var shown: Key
    private var kept: [Key: Path] = [:]
    private var emptied: (path: Path, at: Date)?

    init(shown: Key) { self.shown = shown }

    func pages(of key: Key) -> Path? { kept[key] }

    mutating func show(_ key: Key, now: Date = .now) {
        guard key != shown else { return }
        if let emptied, now.timeIntervalSince(emptied.at) < Self.moment { kept[shown] = emptied.path }
        emptied = nil
        shown = key
    }

    /// What is open there now; nil for only its first page.
    mutating func changed(_ key: Key, to path: Path?, now: Date = .now) {
        guard key == shown else { return }
        if let path {
            emptied = nil
            kept[key] = path
        } else if let old = kept.removeValue(forKey: key) {
            emptied = (old, now)
        }
    }

    mutating func forget(_ key: Key) {
        kept[key] = nil
        if key == shown { emptied = nil }
    }
}
