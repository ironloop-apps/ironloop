import CryptoKit
import XCTest
@testable import Ironloop

final class BackupArchiveTests: XCTestCase {
    func testPackUnpackRoundTrip() throws {
        let files: [(path: String, data: Data)] = [("db/store.sqlite", Data([1, 2, 3])), ("vault/normal/index.enc", Data()), ("a.txt", Data("hi\nthere".utf8))]
        let back = try BackupArchive.unpack(BackupArchive.pack(files))
        XCTAssertEqual(back.map(\.path), files.map(\.path))
        XCTAssertEqual(back.map(\.data), files.map(\.data))
    }

    func testRejectsTraversal() {
        let evil = BackupArchive.pack([("../../etc/passwd", Data([0]))])
        XCTAssertThrowsError(try BackupArchive.unpack(evil))
        XCTAssertThrowsError(try BackupArchive.unpack(BackupArchive.pack([("/abs", Data([0]))])))
    }

    func testRejectsTruncated() {
        let data = BackupArchive.pack([("x", Data(repeating: 7, count: 100))])
        XCTAssertThrowsError(try BackupArchive.unpack(data.prefix(data.count - 10)))
        XCTAssertThrowsError(try BackupArchive.unpack(Data("nope".utf8)))
    }

    func testRecoveryCodeRoundTrip() {
        for _ in 0..<50 {
            let key = SymmetricKey(size: .bits256)
            let code = BackupArchive.recoveryCode(for: key)
            XCTAssertEqual(code.filter { $0 != "-" }.count, 52)
            let back = BackupArchive.key(fromRecoveryCode: code.lowercased().replacingOccurrences(of: "-", with: " "))
            XCTAssertEqual(back.map { $0.withUnsafeBytes { Data($0) } }, key.withUnsafeBytes { Data($0) })
        }
        XCTAssertNil(BackupArchive.key(fromRecoveryCode: "too-short"))
    }
}
