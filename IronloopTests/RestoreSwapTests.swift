import XCTest
@testable import Ironloop

final class RestoreSwapTests: XCTestCase {
    private var support: URL!

    override func setUpWithError() throws {
        support = FileManager.default.temporaryDirectory.appendingPathComponent("swap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: support) }

    private func put(_ path: String, _ text: String) throws {
        let url = support.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func read(_ path: String) -> String? {
        (try? Data(contentsOf: support.appendingPathComponent(path))).map { String(decoding: $0, as: UTF8.self) }
    }

    private func putOldPhone() throws {
        try put("default.store", "old")
        try put("default.store-wal", "old log")
        try put("Vault/normal/index.enc", "old vault")
        try put(RestoreSwap.externalDataPath + "/A", "old photo")
    }

    private func putDownload() throws {
        try put("PendingRestore/db/default.store", "new")
        try put("PendingRestore/vault/normal/index.enc", "new vault")
        try put("PendingRestore/external/B", "new photo")
    }

    private func checkRestored(line: UInt = #line) {
        XCTAssertEqual(read("default.store"), "new", line: line)
        XCTAssertNil(read("default.store-wal"), "the old log must not be replayed into the new database", line: line)
        XCTAssertEqual(read("Vault/normal/index.enc"), "new vault", line: line)
        XCTAssertEqual(read(RestoreSwap.externalDataPath + "/B"), "new photo", line: line)
        XCTAssertNil(read(RestoreSwap.externalDataPath + "/A"), line: line)
        for name in [RestoreSwap.pendingName, RestoreSwap.asideName] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: support.appendingPathComponent(name).path), line: line)
        }
    }

    func testRestoreReplacesEverything() throws {
        try putOldPhone()
        try putDownload()
        XCTAssertTrue(RestoreSwap.apply(in: support))
        checkRestored()
        XCTAssertFalse(RestoreSwap.apply(in: support), "nothing left to do")
        checkRestored()
    }

    /// The database in the backup is from a newer version of the app, or damaged: all the old data is back, whenever the
    /// app is closed in between, and the download can be put in place by a later version.
    func testADatabaseThatDoesntOpenBringsTheOldOneBack() throws {
        struct Closed: Error {}
        for logs in [true, false] {
            for after in 0...12 {
                try? FileManager.default.removeItem(at: support)
                try putOldPhone()
                if !logs { try FileManager.default.removeItem(at: support.appendingPathComponent("default.store-wal")) }
                try putDownload()
                try put("PendingRestore/key.id", "k")
                XCTAssertTrue(RestoreSwap.apply(in: support))
                XCTAssertTrue(RestoreSwap.waitsForOpening(in: support))
                try put("default.store-wal", "log of trying")
                var moves = 0
                let done = RestoreSwap.takeBack(in: support) { from, to in
                    guard moves < after else { throw Closed() }
                    moves += 1
                    try FileManager.default.moveItem(at: from, to: to)
                }
                // The next launch puts it in place once more, which doesn't open either.
                if !done {
                    _ = RestoreSwap.apply(in: support)
                    XCTAssertTrue(RestoreSwap.takeBack(in: support), "\(after)")
                }
                XCTAssertEqual(read("default.store"), "old", "\(after)")
                XCTAssertEqual(read("default.store-wal"), logs ? "old log" : nil, "\(after)")
                XCTAssertEqual(read("Vault/normal/index.enc"), "old vault")
                XCTAssertEqual(read(RestoreSwap.externalDataPath + "/A"), "old photo")
                XCTAssertNil(read(RestoreSwap.externalDataPath + "/B"))
                XCTAssertEqual(read("PendingRestore/db/default.store"), "new")
                XCTAssertEqual(read("PendingRestore/key.id"), "k")
                XCTAssertFalse(RestoreSwap.waitsForOpening(in: support))
                XCTAssertTrue(RestoreSwap.apply(in: support))
                RestoreSwap.opened(in: support)
                checkRestored()
                XCTAssertFalse(RestoreSwap.takeBack(in: support), "nothing to put back")
            }
        }
    }

    /// Closed while the old data was put back, and then it can't be moved: nothing may open until it is.
    func testNothingOpensWhileTheOldDataIsOnItsWayBack() throws {
        struct Refused: Error {}
        try putOldPhone()
        try putDownload()
        XCTAssertTrue(RestoreSwap.apply(in: support))
        XCTAssertFalse(RestoreSwap.puttingBack(in: support), "this one may")
        var moves = 0
        // Up to the point where the new database is out and the old one isn't in.
        XCTAssertFalse(RestoreSwap.takeBack(in: support) { from, to in
            guard moves < 2 else { throw Refused() }
            moves += 1
            try FileManager.default.moveItem(at: from, to: to)
        })
        XCTAssertNil(read("default.store"))
        XCTAssertFalse(RestoreSwap.apply(in: support) { _, _ in throw Refused() })
        XCTAssertTrue(RestoreSwap.puttingBack(in: support))
        XCTAssertTrue(RestoreSwap.takeBack(in: support))
        XCTAssertFalse(RestoreSwap.puttingBack(in: support))
        XCTAssertEqual(read("default.store"), "old")
        XCTAssertEqual(read("Vault/normal/index.enc"), "old vault")
    }

    /// The old database is home and something else won't move: the app may open with it, and nothing kept is let go.
    func testTheOldDatabaseOpensWhenOnlyTheRestIsStuck() throws {
        struct Refused: Error {}
        try putOldPhone()
        try putDownload()
        XCTAssertTrue(RestoreSwap.apply(in: support))
        XCTAssertFalse(RestoreSwap.databaseIsBack(in: support), "that is the new one")
        for _ in 0..<20 where !RestoreSwap.databaseIsBack(in: support) {
            var moved = false
            _ = RestoreSwap.takeBack(in: support) { from, to in
                if moved { throw Refused() }
                moved = true
                try FileManager.default.moveItem(at: from, to: to)
            }
        }
        XCTAssertTrue(RestoreSwap.databaseIsBack(in: support))
        XCTAssertEqual(read("default.store"), "old")
        XCTAssertEqual(read(RestoreSwap.externalDataPath + "/A"), "old photo", "its photos belong to it")
        XCTAssertTrue(RestoreSwap.puttingBack(in: support), "the rest still waits")
        XCTAssertTrue(RestoreSwap.takeBack(in: support))
        XCTAssertEqual(read("Vault/normal/index.enc"), "old vault")
    }

    /// One left from earlier is never in the way of letting the old data go.
    func testLettingGoIsntStoppedByWhatIsLeft() throws {
        try putOldPhone()
        try putDownload()
        try FileManager.default.createDirectory(at: support.appendingPathComponent("Opened-1.trash"), withIntermediateDirectories: true)
        XCTAssertTrue(RestoreSwap.apply(in: support))
        RestoreSwap.opened(in: support)
        XCTAssertFalse(RestoreSwap.waitsForOpening(in: support))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: support.path).contains { $0.hasSuffix(".trash") })
    }

    /// The backup didn't open and you went on with your own data: no later launch replaces it, until you restore again.
    func testARestoreThatDidntOpenWaitsForYou() throws {
        try putOldPhone()
        try putDownload()
        XCTAssertTrue(RestoreSwap.apply(in: support))
        XCTAssertTrue(RestoreSwap.takeBack(in: support))
        RestoreSwap.dontRetry(in: support)
        try put("default.store", "used since")
        XCTAssertFalse(RestoreSwap.apply(in: support))
        XCTAssertEqual(read("default.store"), "used since")
        XCTAssertEqual(read("PendingRestore/db/default.store"), "new", "still there to cancel")
        try FileManager.default.removeItem(at: support.appendingPathComponent(RestoreSwap.pendingName))
        try putDownload()
        XCTAssertTrue(RestoreSwap.apply(in: support))
        RestoreSwap.opened(in: support)
        checkRestored()
    }

    /// The old data can't get its new name: it isn't deleted, and the next launch finishes it.
    func testTheOldDataStaysWhenItCantBeRenamed() throws {
        try putOldPhone()
        try putDownload()
        XCTAssertFalse(RestoreSwap.apply(in: support) { from, to in
            try FileManager.default.moveItem(at: from, to: to)
            // Something of that name is in the way.
            if to.lastPathComponent == "Vault", !to.path.contains(RestoreSwap.asideName) { try self.put(RestoreSwap.keptName + "/x", "x") }
        })
        XCTAssertEqual(read("BeforeRestore/default.store"), "old")
        XCTAssertTrue(RestoreSwap.finishing(in: support), "the app runs on what was restored: nothing to cancel")
        XCTAssertTrue(RestoreSwap.apply(in: support))
        XCTAssertFalse(RestoreSwap.finishing(in: support))
        XCTAssertEqual(read("UntilOpened/default.store"), "old")
        RestoreSwap.opened(in: support)
        checkRestored()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: support.path).filter { $0.contains("Opened") }, [])
    }

    func testRestoreOnANewPhone() throws {
        try putDownload()
        XCTAssertTrue(RestoreSwap.apply(in: support))
        checkRestored()
    }

    func testWhatTheBackupLacksStays() throws {
        try putOldPhone()
        try put("PendingRestore/db/default.store", "new")
        XCTAssertTrue(RestoreSwap.apply(in: support))
        XCTAssertEqual(read("default.store"), "new")
        XCTAssertEqual(read("Vault/normal/index.enc"), "old vault")
    }

    func testCarriesOnAfterAnInterruption() throws {
        // the old database is set aside, the new one not yet in place
        try put("BeforeRestore/default.store", "old")
        try put("BeforeRestore/default.store-wal", "old log")
        try put("Vault/normal/index.enc", "old vault")
        try putDownload()
        XCTAssertTrue(RestoreSwap.begun(in: support))
        XCTAssertTrue(RestoreSwap.apply(in: support))
        XCTAssertFalse(RestoreSwap.begun(in: support))
        checkRestored()
    }

    func testOnlyAFinishedSwapIsFinishing() throws {
        try putOldPhone()
        XCTAssertFalse(RestoreSwap.finishing(in: support), "no restore at all")
        try putDownload()
        XCTAssertFalse(RestoreSwap.finishing(in: support), "waiting for the next launch: it can be cancelled")
        struct Full: Error {}
        XCTAssertFalse(RestoreSwap.apply(in: support) { from, to in
            if to.lastPathComponent == "Vault", !to.path.contains(RestoreSwap.asideName) { throw Full() }
            try FileManager.default.moveItem(at: from, to: to)
        })
        XCTAssertFalse(RestoreSwap.finishing(in: support), "put back: the old data is there")
    }

    func testAFailureThatWasPutBackIsNotHalfDone() throws {
        try putOldPhone()
        try putDownload()
        XCTAssertFalse(RestoreSwap.begun(in: support))
        XCTAssertFalse(RestoreSwap.apply(in: support, moveItem: { from, to in
            if from.path.contains("/PendingRestore/vault") { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.moveItem(at: from, to: to)
        }))
        XCTAssertEqual(read("default.store"), "old")
        XCTAssertFalse(RestoreSwap.begun(in: support))
    }

    func testAFailurePutsTheOldDataBack() throws {
        try putOldPhone()
        try putDownload()
        // a file where a folder is needed: the photos can't be set aside
        try put("BeforeRestore/.default_SUPPORT", "in the way")
        XCTAssertFalse(RestoreSwap.apply(in: support))
        XCTAssertEqual(read("default.store"), "old")
        XCTAssertEqual(read("default.store-wal"), "old log")
        XCTAssertEqual(read("Vault/normal/index.enc"), "old vault")
        XCTAssertEqual(read(RestoreSwap.externalDataPath + "/A"), "old photo")
        XCTAssertEqual(read("PendingRestore/db/default.store"), "new", "kept for another try")
    }

    /// Whatever the phone had, whenever the app was closed, and whichever move fails at the next start: all of it is the
    /// phone's own again, the backup waits whole, and it all goes in once nothing is in the way.
    func testAFailureAtEveryPointIsAllTheOldPhone() throws {
        struct Stop: Error {}
        let photo = RestoreSwap.externalDataPath + "/photo", vault = "Vault/item", log = "default.store-wal"
        let base = support!
        defer { support = base }
        for has in 0..<8 {
            for closed in 0..<8 {
                for failing in 0..<8 {
                    support = base.appendingPathComponent("\(has)-\(closed)-\(failing)", isDirectory: true)
                    var old = ["default.store": "old"]
                    if has & 1 != 0 { old[log] = "old log" }
                    if has & 2 != 0 { old[photo] = "old photo" }
                    if has & 4 != 0 { old[vault] = "old vault" }
                    for (path, text) in old { try put(path, text) }
                    let new = ["db/default.store": "new", "external/photo": "new photo", "vault/item": "new vault"]
                    for (path, text) in new { try put("PendingRestore/\(path)", text) }

                    var moves = 0
                    RestoreSwap.apply(in: support) { from, to in
                        guard moves < closed else { throw Stop() }
                        try FileManager.default.moveItem(at: from, to: to)
                        moves += 1
                    }
                    if moves < closed { continue }
                    var tried = 0, failed = false
                    RestoreSwap.apply(in: support) { from, to in
                        tried += 1
                        if tried == failing + 1 { failed = true; throw Stop() }
                        try FileManager.default.moveItem(at: from, to: to)
                    }
                    let note = "had \(old.keys.sorted()), closed after \(closed), then move \(failing) fails"
                    if failed {
                        for path in ["default.store", log, photo, vault] { XCTAssertEqual(read(path), old[path], "\(path), \(note)") }
                        for (path, text) in new { XCTAssertEqual(read("PendingRestore/\(path)"), text, "\(path), \(note)") }
                        XCTAssertFalse(RestoreSwap.begun(in: support), note)
                        XCTAssertTrue(RestoreSwap.apply(in: support), note)
                    }
                    XCTAssertEqual(["default.store", log, photo, vault].map(read), ["new", nil, "new photo", "new vault"], note)
                    XCTAssertFalse(FileManager.default.fileExists(atPath: support.appendingPathComponent(RestoreSwap.asideName).path), note)
                }
            }
        }
    }

    /// It failed, you went on and took photos, and restored a backup without any: yours stay.
    func testAFailedRestoreForgetsWhatWasEmpty() throws {
        struct Stop: Error {}
        try put("default.store", "old")
        try putDownload()
        XCTAssertFalse(RestoreSwap.apply(in: support, moveItem: { from, to in
            if from.path.contains("/PendingRestore/vault") { throw Stop() }
            try FileManager.default.moveItem(at: from, to: to)
        }))
        try FileManager.default.removeItem(at: support.appendingPathComponent(RestoreSwap.pendingName))
        try put(RestoreSwap.externalDataPath + "/A", "my photo")
        try put("PendingRestore/db/default.store", "newer")
        XCTAssertFalse(RestoreSwap.apply(in: support, moveItem: { from, to in
            if from.path.contains("/PendingRestore/db") { throw Stop() }
            try FileManager.default.moveItem(at: from, to: to)
        }))
        XCTAssertEqual(read(RestoreSwap.externalDataPath + "/A"), "my photo")
        XCTAssertEqual(read("default.store"), "old")
    }

    func testRecordsInTheirOwnFolder() throws {
        // an App Group: the records live there, the vault and an old copy of the records don't
        let group = support.appendingPathComponent("group", isDirectory: true)
        try put("group/default.store", "old")
        try put("group/default.store-wal", "old log")
        try put("default.store", "left behind")
        try put("Vault/normal/index.enc", "old vault")
        try putDownload()
        XCTAssertTrue(RestoreSwap.apply(in: support, store: group))
        XCTAssertEqual(read("group/default.store"), "new")
        XCTAssertNil(read("group/default.store-wal"))
        XCTAssertEqual(read("group/" + RestoreSwap.externalDataPath + "/B"), "new photo")
        XCTAssertEqual(read("default.store"), "left behind")
        XCTAssertEqual(read("Vault/normal/index.enc"), "new vault")
    }

    func testTheLogComesBackWhenTheDatabaseCantBeSetAside() throws {
        try putOldPhone()
        try putDownload()
        let stuck = support.appendingPathComponent("default.store").path
        XCTAssertFalse(RestoreSwap.apply(in: support, moveItem: { from, to in
            if from.path == stuck { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.moveItem(at: from, to: to)
        }))
        XCTAssertEqual(read("default.store"), "old")
        XCTAssertEqual(read("default.store-wal"), "old log")
    }

    func testTheWaitingDownloadGetsItsOwnKey() {
        let old = Data([1]), new = Data([2])
        func check(_ id: String?, _ current: Data?, _ spare: Data?) -> RestoreSwap.KeyCheck {
            RestoreSwap.checkKey(id: id, current: current, spare: spare) { "k\($0[0])" }
        }
        XCTAssertEqual(check("k2", new, nil), .fine)
        XCTAssertEqual(check("k1", new, old), .use(old), "closed before the second download was in place")
        XCTAssertEqual(check("k2", new, old), .fine, "closed right after")
        XCTAssertEqual(check("k1", new, nil), .wrong)
        XCTAssertEqual(check("k1", nil, nil), .wrong)
        XCTAssertEqual(check(nil, new, nil), .fine, "made ready by an older version")
    }
}
