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
