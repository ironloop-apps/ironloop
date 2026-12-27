import Foundation

/// A downloaded backup taking the place of what is on the phone, with real files: the app closed after
/// any move, a move that fails, another download over a waiting one, and cancelling.
@MainActor
final class FilesArea: Area {
    static let title = "Putting a backup back"

    /// Where it may write; each process has its own.
    static var folder = URL(fileURLWithPath: "/nonexistent")

    // what the phone has: logs, photos outside the database, a vault; the database in its own folder
    static let setup = [2, 2, 2, 2]

    enum Do: Int, CaseIterable { case download, launch, save, cancel }

    static let ops: [Op] = Do.allCases.map { d in
        switch d {
        case .download: Op(name: "download", weight: 30, a: 4, b: 2, kind: "download")
        case .launch: Op(name: "launch", weight: 45, a: 7, b: 8, kind: "launch")
        case .save: Op(name: "save", weight: 15, kind: "save")
        case .cancel: Op(name: "cancel", weight: 8, kind: "cancel")
        }
    }

    init() {}
    var memory: Any = ()
    func checkEnd() -> [String: String] { [:] }

    private struct Killed: Error {}
    private struct Refused: Error {}

    private static let db = "default.store", logs = ["default.store-wal", "default.store-shm"]
    private let fm = FileManager.default
    private var support: URL { Self.folder.appendingPathComponent("support", isDirectory: true) }
    private var store: URL { apart ? Self.folder.appendingPathComponent("group", isDirectory: true) : support }
    private var pending: URL { support.appendingPathComponent(RestoreSwap.pendingName, isDirectory: true) }
    private var aside: URL { support.appendingPathComponent(RestoreSwap.asideName, isDirectory: true) }
    private var apart = false
    private var stage: Stage!
    private var defaults: UserDefaults { stage.phone.defaults }

    /// What the phone should have, by place, and what waits to replace it.
    private var have: [String: String] = [:], waiting: [String: String]?
    private var settings = "", waitingSettings: String?
    private var running = true, made = 0

    private func home(_ place: String) -> URL {
        switch place {
        case "photos": store.appendingPathComponent(RestoreSwap.externalDataPath).appendingPathComponent("photo")
        case "vault": support.appendingPathComponent("Vault").appendingPathComponent("item")
        default: store.appendingPathComponent(place)
        }
    }
    private func write(_ text: String, _ to: URL) {
        try! fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! Data(text.utf8).write(to: to)
    }
    private func read(_ u: URL) -> String? { (try? Data(contentsOf: u)).map { String(decoding: $0, as: UTF8.self) } }

    func play(_ s: Situation, on stage: Stage) async {
        self.stage = stage
        stage.begin(zone: 0, day: (2027, 1, 11), minute: 600, skew: 0, seed: 5)
        try? fm.removeItem(at: Self.folder)
        defer { try? fm.removeItem(at: Self.folder) }
        apart = s.setup[3] == 1
        have[Self.db] = "old database"
        if s.setup[0] == 1 { for l in Self.logs { have[l] = "old log" } }
        if s.setup[1] == 1 { have["photos"] = "old photos" }
        if s.setup[2] == 1 { have["vault"] = "old vault" }
        for (place, text) in have { write(text, home(place)) }
        settings = "old"
        defaults.set(settings, forKey: "gym.weightUnit")
        stage.say(nil, "The phone has a database\(s.setup[0] == 1 ? " with its log" : "")\(s.setup[1] == 1 ? ", photos" : "")\(s.setup[2] == 1 ? ", a vault" : "")")
        for (i, step) in s.steps.enumerated() {
            stage.step = i
            stage.pass(60)
            perform(step)
        }
        stage.step = s.steps.count
        // However it went: started once more with nothing in the way, it is all in place.
        launch(0, 0)
    }

    private func perform(_ s: Step) {
        switch Do(rawValue: s.op)! {
        case .download:
            guard running else { return }
            made += 1
            stage.say(nil, "\"Restore\": backup \(made) is downloaded\(s.a & 1 == 1 ? ", with photos" : "")\(s.a & 2 == 2 ? ", with a vault" : "")\(s.b == 1 ? ", without settings (from an older version)" : "")")
            // As `BackupManager.restore`: written beside it, then moved into its place in one go.
            let staging = support.appendingPathComponent("PendingRestore.partial", isDirectory: true)
            var new = [Self.db: "database \(made)"]
            write(new[Self.db]!, staging.appendingPathComponent("db/default.store"))
            if s.a & 1 == 1 { new["photos"] = "photos \(made)"; write(new["photos"]!, staging.appendingPathComponent("external/photo")) }
            if s.a & 2 == 2 { new["vault"] = "vault \(made)"; write(new["vault"]!, staging.appendingPathComponent("vault/item")) }
            waitingSettings = nil
            if s.b == 0 {
                waitingSettings = "settings \(made)"
                try! BackupSettings.collect(["gym.weightUnit": waitingSettings!, "server.token": "secret"])!.write(to: staging.appendingPathComponent(BackupSettings.path))
            }
            try? fm.removeItem(at: pending)
            try! fm.moveItem(at: staging, to: pending)
            BackupSettings.dropAside(in: support)
            waiting = new
        case .launch: launch(s.a, s.b)
        case .save:
            guard running else { return }
            made += 1
            stage.say(nil, "you use the app; it writes to its database")
            for place in [Self.db] + Self.logs {
                have[place] = "\(have[Self.db]!.components(separatedBy: " +")[0]) +\(made)"
                write(have[place]!, home(place))
            }
        case .cancel:
            guard running, waiting != nil else { return }
            stage.say(nil, "\"Cancel restore\"")
            try? fm.removeItem(at: pending)
            BackupSettings.dropAside(in: support)
            waiting = nil
            waitingSettings = nil
        }
    }

    /// As `BackupManager.applyPendingRestore`, without the keys. `how`: 0 nothing in the way, 1 a move
    /// fails once, 2 the app is closed after a move, 3 it is closed while tidying up, 4 the backup's database doesn't
    /// open, 5 nor that and the app is closed while the old one is put back, 6 the Keychain can't be read.
    private func launch(_ how: Int, _ after: Int) {
        var moves = 0, dead = false, refused = false, unopened = false
        let left = { [fm, pending] in ["db/default.store", "external", "vault"].contains { fm.fileExists(atPath: pending.appendingPathComponent($0).path) } }
        if fm.fileExists(atPath: pending.path) { BackupSettings.setAside(from: pending, in: support) }
        // One that is halfway goes on without.
        let locked = how == 6 && !RestoreSwap.begun(in: support)
        let done = !locked && RestoreSwap.apply(in: support, store: store) { from, to in
            if dead { throw Killed() }
            if how == 1, moves == after, !refused { refused = true; throw Refused() }
            try self.fm.moveItem(at: from, to: to)
            moves += 1
            if how == 2 && moves == after + 1 || how == 3 && !left() { dead = true; throw Killed() }
        }
        if dead {
            if how == 3 { try? fm.removeItem(at: pending) }
            running = false
            stage.say(nil, how == 3 ? "the app starts and is closed while it tidies up, with everything in place" : "the app starts and is closed after moving \(moves) of the files")
            let everywhere = texts()
            for (place, text) in have where waiting?[place] == nil || how == 2 && left() {
                if Self.logs.contains(place), waiting != nil { continue }
                stage.check("files.lost", everywhere.contains(text), "Closing the app halfway loses nothing", expected: "\"\(text)\" is still there", got: "it is gone")
            }
            for text in waiting?.values.sorted() ?? [] {
                stage.check("files.lostNew", everywhere.contains(text), "Closing the app halfway loses nothing of the backup", expected: "\"\(text)\" is still there", got: "it is gone")
            }
            return
        }
        // As `AppStore.makeContainer`: the old data all back first, and only an opened database ends it.
        if RestoreSwap.puttingBack(in: support), RestoreSwap.takeBack(in: support, store: store) {
            RestoreSwap.dontRetry(in: support)
            unopened = true
        }
        if RestoreSwap.waitsForOpening(in: support) {
            if how >= 4 {
                for l in Self.logs { write("log of trying", home(l)) }
                var moved = 0
                let back = RestoreSwap.takeBack(in: support, store: store) { from, to in
                    if how == 5, moved == after { throw Killed() }
                    try self.fm.moveItem(at: from, to: to)
                    moved += 1
                }
                stage.say(nil, "the app starts, but the backup's database doesn't open\(back ? "" : ", and it is closed while the old one is put back")")
                let everywhere = texts()
                for text in have.values.sorted() + (waiting?.values.sorted() ?? []) { stage.check("files.lost", everywhere.contains(text), "Closing the app halfway loses nothing", expected: "\"\(text)\" is still there", got: "it is gone") }
                running = back
                guard back else { return }
                RestoreSwap.dontRetry(in: support)
                unopened = true
            } else {
                for l in Self.logs where read(home(l)) == "log of trying" { try? fm.removeItem(at: home(l)) }
                RestoreSwap.opened(in: support)
            }
        }
        let stuck = fm.fileExists(atPath: pending.path)
        if !stuck { BackupSettings.applyAside(in: support, to: defaults) }
        running = true
        stage.say(nil, refused ? "the app starts; moving file \(after + 1) fails" : locked ? "the app starts, but the Keychain can't be read" : "the app starts")
        // One that got over it and says it is done has to be done, as checked below.
        if refused, !done {
            stage.check("files.stays", waiting == nil || stuck, "After a failed restore the backup waits for another try", expected: "still there", got: "gone")
        } else if unopened || locked || RestoreSwap.tookBack(in: support) {
            stage.check("files.stays", waiting == nil || stuck, "After a failed restore the backup waits for another try", expected: "still there", got: "gone")
        } else if let new = waiting {
            stage.check("files.finishes", !stuck && !fm.fileExists(atPath: aside.path) && !RestoreSwap.waitsForOpening(in: support), "Started with nothing in the way, the restore is finished", expected: "nothing left over", got: "files are still waiting")
            for l in Self.logs { have[l] = nil }
            have.merge(new) { _, n in n }
            if let s = waitingSettings { settings = s }
            waiting = nil
            waitingSettings = nil
        }
        // All of the old, or all of the new.
        for place in [Self.db, "photos", "vault"] + Self.logs {
            let is_ = read(home(place))
            stage.check(place == Self.db && is_ == nil ? "files.noDatabase" : "files.mixed", is_ == have[place], place == Self.db && is_ == nil ? "The database is never missing" : "After a restore it is all the backup's, and after a failed one all the phone's own",
                        expected: "\(place): \(have[place] ?? "nothing")", got: is_ ?? "nothing")
        }
        stage.check("files.settings", defaults.string(forKey: "gym.weightUnit") == settings, "The backup's settings come with the backup, and only with it", expected: settings, got: defaults.string(forKey: "gym.weightUnit") ?? "none")
        stage.check("files.secret", defaults.object(forKey: "server.token") == nil, "A backup brings no server address or token", expected: "none", got: "it does")
    }

    private func texts() -> Set<String> {
        var out: Set<String> = []
        for case let u as URL in fm.enumerator(at: Self.folder, includingPropertiesForKeys: nil) ?? .init() { if let t = read(u) { out.insert(t) } }
        return out
    }
}
