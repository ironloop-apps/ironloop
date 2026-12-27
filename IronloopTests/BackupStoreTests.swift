import SQLite3
import SwiftData
import XCTest
@testable import Ironloop

/// A backup once copied an old file left in Application Support while the records had moved to the
/// App Group's folder.
@MainActor
final class BackupStoreTests: XCTestCase {
    func testTheBackupReadsTheFileTheAppWrites() {
        XCTAssertEqual(AppStore.storeURL, IntentStore.container.configurations.first?.url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: AppStore.storeURL.path))
    }

    /// Every record can still be read then, but a search that goes by the index fails.
    private func indexIsNoticed(_ whole: URL, in folder: URL) throws {
        let file = folder.appendingPathComponent("index.store")
        try FileManager.default.copyItem(at: whole, to: file)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "PRAGMA journal_mode = DELETE; CREATE INDEX extra ON ZDUEITEM(ZNAME)", nil, nil, nil), SQLITE_OK)
        func number(_ sql: String) -> Int {
            var s: OpaquePointer?
            defer { sqlite3_finalize(s) }
            guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK, sqlite3_step(s) == SQLITE_ROW else { return 0 }
            return Int(sqlite3_column_int64(s, 0))
        }
        let page = number("SELECT rootpage FROM sqlite_master WHERE name = 'extra'"), size = number("PRAGMA page_size")
        XCTAssertEqual(sqlite3_close(db), SQLITE_OK)
        guard page > 1, size > 0 else { return XCTFail("no index to damage") }
        XCTAssertTrue(StoreCheck.readable(file))
        var bytes = try Data(contentsOf: file)
        bytes.replaceSubrange((page - 1) * size ..< page * size, with: Data(repeating: 0xA5, count: size))
        try bytes.write(to: file)
        XCTAssertFalse(StoreCheck.readable(file))
    }

    /// Damaged further in than SwiftData looks when it opens: such a file is neither sent nor put in place.
    func testADamagedDatabaseIsNoticed() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("a b \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("default.store"), schema = Schema(AppStore.models)
        try {
            let box = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none))
            for n in 0..<3000 { box.mainContext.insert(DueItem(kind: .bill, name: "Bill \(n)")) }
            try box.mainContext.save()
        }()
        // As the backup makes it: one file, with what was still in the log.
        let copy = folder.appendingPathComponent("copy.store")
        XCTAssertNoThrow(try BackupManager.copyDatabase(url, to: copy))
        XCTAssertTrue(StoreCheck.readable(copy))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("copy") }, ["copy.store"], "nothing is made beside it")
        try indexIsNoticed(copy, in: folder)
        var bytes = try Data(contentsOf: copy)
        let from = bytes.count / 4, to = bytes.count * 3 / 4
        bytes.replaceSubrange(from..<to, with: Data(repeating: 0xA5, count: to - from))
        try bytes.write(to: copy)
        XCTAssertFalse(StoreCheck.readable(copy))
        XCTAssertFalse(StoreCheck.readable(folder.appendingPathComponent("none.store")))
    }
}
