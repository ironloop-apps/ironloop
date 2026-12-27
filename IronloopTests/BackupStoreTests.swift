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
        var bytes = try Data(contentsOf: copy)
        let from = bytes.count / 4, to = bytes.count * 3 / 4
        bytes.replaceSubrange(from..<to, with: Data(repeating: 0xA5, count: to - from))
        try bytes.write(to: copy)
        XCTAssertFalse(StoreCheck.readable(copy))
        XCTAssertFalse(StoreCheck.readable(folder.appendingPathComponent("none.store")))
    }
}
