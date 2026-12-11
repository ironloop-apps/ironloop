import CryptoKit
import XCTest
@testable import Ironloop

final class VaultCryptoTests: XCTestCase {
    func testSealOpenRoundTrip() throws {
        let key = VaultCrypto.newKey()
        let msg = Data("passport scan".utf8)
        let sealed = try VaultCrypto.seal(msg, key: key)
        XCTAssertNotEqual(sealed, msg)
        XCTAssertEqual(try VaultCrypto.open(sealed, key: key), msg)
    }

    func testWrongKeyFails() throws {
        let sealed = try VaultCrypto.seal(Data("x".utf8), key: VaultCrypto.newKey())
        XCTAssertThrowsError(try VaultCrypto.open(sealed, key: VaultCrypto.newKey()))
    }

    func testTamperFails() throws {
        let key = VaultCrypto.newKey()
        var sealed = try VaultCrypto.seal(Data("card".utf8), key: key)
        sealed[sealed.count - 1] ^= 0x01
        XCTAssertThrowsError(try VaultCrypto.open(sealed, key: key))
    }

    func testSameInputDifferentCiphertext() throws {
        let key = VaultCrypto.newKey()
        let a = try VaultCrypto.seal(Data("same".utf8), key: key)
        let b = try VaultCrypto.seal(Data("same".utf8), key: key)
        XCTAssertNotEqual(a, b, "nonce must be random")
    }

    func testWrappedKeyNeedsRightPasscode() throws {
        let dataKey = VaultCrypto.newKey()
        // Low rounds keep the test fast; production uses 600k.
        let w = try VaultCrypto.WrappedKey.make(dataKey: dataKey, passcode: "4821", rounds: 1000)
        let back = try w.unwrap(passcode: "4821")
        XCTAssertEqual(back.withUnsafeBytes { Data($0) }, dataKey.withUnsafeBytes { Data($0) })
        XCTAssertThrowsError(try w.unwrap(passcode: "4822"))
    }

    func testPBKDF2KnownVector() throws {
        // RFC 7914 §11 PBKDF2-HMAC-SHA256 vector: P="passwd", S="salt", c=1, dkLen=64 (first 32 bytes).
        let k = try VaultCrypto.deriveKey(passcode: "passwd", salt: Data("salt".utf8), rounds: 1)
        let hex = k.withUnsafeBytes { Data($0) }.map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc")
    }
}

final class VaultExpiryTests: XCTestCase {
    func testDocumentAndCardDates() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let doc = VaultEntry(kind: .document, title: "Passport", fields: ["expiry": "2031-05-01"])
        let card = VaultEntry(kind: .card, title: "Card", fields: ["expiry": "02/28"])
        let d = cal.dateComponents([.year, .month, .day], from: VaultExpiry.date(doc, calendar: cal)!)
        XCTAssertEqual([d.year, d.month, d.day], [2031, 5, 1])
        let c = cal.dateComponents([.year, .month, .day], from: VaultExpiry.date(card, calendar: cal)!)
        XCTAssertEqual([c.year, c.month, c.day], [2028, 2, 29])
        XCTAssertNil(VaultExpiry.date(VaultEntry(kind: .card, title: "x", fields: ["expiry": "13/28"]), calendar: cal))
        XCTAssertNil(VaultExpiry.date(VaultEntry(kind: .note, title: "x", fields: ["expiry": "2031-05-01"]), calendar: cal))
        XCTAssertEqual(VaultExpiry.alarmDays(.document).first, 180)
    }
}
