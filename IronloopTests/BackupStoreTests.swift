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
}
