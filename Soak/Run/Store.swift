import Foundation

// Stands in for SwiftData and its mirroring to iCloud. What it takes from iCloud: a record added
// anywhere is everywhere, one deleted anywhere is gone, and of a record changed on two devices the
// last one sent wins whole (`ImportWatch` and `DoseRecords` in the app are built on the same).

final class StoredState {
    /// The record's own identity, the same on every device; nil until it is stored.
    var record: Int?
    weak var context: ModelContext?
}

protocol PersistentModel: AnyObject {
    var soakState: StoredState { get }
    init(copyOf o: Self)
    func take(from o: Self)
    func says(theSameAs o: Self) -> Bool
    var children: [any PersistentModel] { get }
    func dropChild(_ c: AnyObject)
    func addChild(_ c: AnyObject)
    var parent: (any PersistentModel)? { get }
    func leaveParent()
}

extension PersistentModel {
    var children: [any PersistentModel] { [] }
    func dropChild(_ c: AnyObject) {}
    func addChild(_ c: AnyObject) {}
    var parent: (any PersistentModel)? { nil }
    func leaveParent() {}

    var modelContext: ModelContext? { soakState.context }
    var isDeleted: Bool { soakState.context == nil }
    var persistentModelID: ObjectIdentifier { ObjectIdentifier(self) }

    fileprivate func copy() -> any PersistentModel { Self(copyOf: self) }
    fileprivate func takeAny(_ o: any PersistentModel) { if let o = o as? Self { take(from: o) } }
    fileprivate func same(_ o: any PersistentModel) -> Bool { (o as? Self).map(says) ?? false }
    fileprivate func put(in c: ModelContext) { c.insert(self) }
    fileprivate func remove(from c: ModelContext) { c.delete(self) }
    fileprivate var parentRecord: Int? { parent?.soakState.record }
}

struct FetchDescriptor<T: PersistentModel> {
    var predicate: Predicate<T>?
    var sortBy: [SortDescriptor<T>]
    var fetchLimit: Int?
    init(predicate: Predicate<T>? = nil, sortBy: [SortDescriptor<T>] = []) {
        self.predicate = predicate
        self.sortBy = sortBy
    }
}

private class AnyTable { var any: [any PersistentModel] { [] } }
private final class Table<T: PersistentModel>: AnyTable {
    var rows: [T] = []
    override var any: [any PersistentModel] { rows }
}

final class ModelContext {
    private var tables: [ObjectIdentifier: AnyTable] = [:]
    private var order: [ObjectIdentifier] = []
    nonisolated(unsafe) static var lastRecord = 0

    private func table<T: PersistentModel>(_: T.Type) -> Table<T> {
        let id = ObjectIdentifier(T.self)
        if let t = tables[id] { return unsafeDowncast(t, to: Table<T>.self) }
        let t = Table<T>()
        tables[id] = t
        order.append(id)
        return t
    }

    func fetch<T: PersistentModel>(_ d: FetchDescriptor<T>) throws -> [T] {
        var out = table(T.self).rows
        if let p = d.predicate { out = try out.filter { try p.evaluate($0) } }
        if !d.sortBy.isEmpty { out.sort(using: d.sortBy) }
        if let n = d.fetchLimit { out = Array(out.prefix(n)) }
        return out
    }
    func fetchCount<T: PersistentModel>(_ d: FetchDescriptor<T>) throws -> Int { try fetch(d).count }
    func rows<T: PersistentModel>(_: T.Type) -> [T] { table(T.self).rows }

    func insert<T: PersistentModel>(_ m: T) {
        guard m.soakState.context !== self else { return }
        m.soakState.context = self
        if m.soakState.record == nil {
            Self.lastRecord += 1
            m.soakState.record = Self.lastRecord
        }
        table(T.self).rows.append(m)
        for c in m.children { c.put(in: self) }
    }

    func delete<T: PersistentModel>(_ m: T) {
        guard m.soakState.context === self else { return }
        for c in m.children { c.remove(from: self) }
        m.parent?.dropChild(m)
        m.soakState.context = nil
        table(T.self).rows.removeAll { $0 === m }
    }

    func delete<T: PersistentModel>(model: T.Type, where p: Predicate<T>) throws {
        for m in try table(T.self).rows.filter({ try p.evaluate($0) }) { delete(m) }
    }

    func save() throws {}

    /// A copy of all of it, as a backup holds. `newRecords`: as put back without a memory of iCloud.
    func duplicate(newRecords: Bool = false) -> ModelContext {
        let new = ModelContext()
        var made: [ObjectIdentifier: any PersistentModel] = [:]
        for m in everything {
            let c = m.copy()
            if !newRecords { c.soakState.record = m.soakState.record }
            c.put(in: new)
            made[ObjectIdentifier(m)] = c
        }
        for m in everything { if let p = m.parent { made[ObjectIdentifier(p)]?.addChild(made[ObjectIdentifier(m)]!) } }
        return new
    }

    var everything: [any PersistentModel] { order.flatMap { tables[$0]!.any } }
}

/// iCloud's copy.
final class Cloud {
    struct Record {
        let value: any PersistentModel
        let parent: Int?
        var version: Int
    }
    var records: [Int: Record] = [:]
    var gone: Set<Int> = []
    var version = 0
}

/// One device's memory of what it and iCloud agreed on.
@MainActor
final class Mirror {
    private struct Agreed { let value: any PersistentModel; let version: Int }
    private var agreed: [Int: Agreed] = [:]

    /// A record both devices changed since they last agreed: the one sent last won.
    var onConflict: ((any PersistentModel) -> Void)?

    func duplicate() -> Mirror {
        let m = Mirror()
        m.agreed = agreed
        return m
    }

    /// What this device has yet to send. Records first, then what was deleted.
    private func waiting(_ c: ModelContext, _ cloud: Cloud) -> (changed: [any PersistentModel], deleted: [Int]) {
        let all = c.everything, here = Set(all.map { $0.soakState.record! })
        let changed = all.filter { m in agreed[m.soakState.record!].map { !$0.value.same(m) } ?? true }
        return (changed, agreed.keys.filter { !here.contains($0) }.sorted())
    }

    func isInStep(_ c: ModelContext, _ cloud: Cloud) -> Bool {
        let w = waiting(c, cloud)
        return w.changed.isEmpty && w.deleted.isEmpty && cloud.gone.isDisjoint(with: agreed.keys)
            && cloud.records.count == agreed.count && cloud.records.allSatisfy { agreed[$0.key]?.version == $0.value.version }
    }

    /// `share`: how much gets through before the connection drops, in the order things were made.
    /// Returns how many went up.
    @discardableResult
    func send(_ c: ModelContext, _ cloud: Cloud, share: Double = 1) -> Int {
        let w = waiting(c, cloud)
        let total = w.changed.count + w.deleted.count, most = share >= 1 ? total : Int(Double(total) * share)
        for m in w.changed.prefix(most) {
            let id = m.soakState.record!
            // Deleted on the other device: it goes here too with the next import.
            guard !cloud.gone.contains(id) else { continue }
            if let there = cloud.records[id], there.version != agreed[id]?.version { onConflict?(m) }
            cloud.version += 1
            cloud.records[id] = .init(value: m.copy(), parent: m.parentRecord, version: cloud.version)
            agreed[id] = Agreed(value: m.copy(), version: cloud.version)
        }
        for id in w.deleted.prefix(max(0, most - w.changed.count)) {
            cloud.records[id] = nil
            cloud.gone.insert(id)
            cloud.version += 1
            agreed[id] = nil
        }
        return min(most, total)
    }

    func receive(_ c: ModelContext, _ cloud: Cloud, share: Double = 1) {
        var here: [Int: any PersistentModel] = [:]
        for m in c.everything { here[m.soakState.record!] = m }
        let news = cloud.records.filter { agreed[$0.key]?.version != $0.value.version }.sorted { $0.value.version < $1.value.version }
        for (id, r) in news.prefix(share >= 1 ? news.count : Int(Double(news.count) * share)) {
            if let m = here[id] {
                // Changed here too and not sent yet: that one goes up later and wins.
                if let a = agreed[id], !a.value.same(m) { continue }
                m.takeAny(r.value)
            } else {
                // Deleted here and not sent yet.
                if agreed[id] != nil { continue }
                let m = r.value.copy()
                m.soakState.record = id
                m.put(in: c)
                here[id] = m
            }
            agreed[id] = Agreed(value: r.value, version: r.version)
        }
        // A record that came before the one it belongs to finds it now.
        for (id, r) in cloud.records { if let p = r.parent, let m = here[id], m.parent == nil, agreed[id] != nil { here[p]?.addChild(m) } }
        guard share >= 1 else { return }
        for id in cloud.gone.intersection(here.keys) { here[id]!.remove(from: c) }
        for id in cloud.gone { agreed[id] = nil }
    }
}
