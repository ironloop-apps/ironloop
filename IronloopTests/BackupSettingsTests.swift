import XCTest
@testable import Ironloop

final class BackupSettingsTests: XCTestCase {
    func testChoicesComeBackAndSecretsStayOut() throws {
        let data = try XCTUnwrap(BackupSettings.collect([
            "gym.weightUnit": "kg", "refill.last.ABC": 15, "health.seenWeights": ["a", "b"], "health.saveMeals": true,
            "server.url": "http://example", "device.reminders": false, "backup.keyID": "x", "health.sentMeals": ["m": "1"],
        ]))
        let name = "test.backup.settings.\(UUID().uuidString)"
        let d = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }
        d.set("lb", forKey: "gym.weightUnit")
        d.set(["c"], forKey: "health.seenWeights")
        BackupSettings.apply(data, to: d)
        XCTAssertEqual(d.string(forKey: "gym.weightUnit"), "kg")
        XCTAssertEqual(d.integer(forKey: "refill.last.ABC"), 15)
        XCTAssertTrue(d.bool(forKey: "health.saveMeals"))
        XCTAssertEqual(d.stringArray(forKey: "health.seenWeights"), ["a", "b", "c"])
        for key in ["server.url", "device.reminders", "backup.keyID", "health.sentMeals"] {
            XCTAssertNil(d.object(forKey: key), key)
        }
        BackupSettings.apply(Data("junk".utf8), to: d)
        XCTAssertEqual(d.string(forKey: "gym.weightUnit"), "kg")
    }

    func testDateOfABackup() {
        XCTAssertEqual(BackupSettings.date(ofVersion: "20261224T101500.123456789Z-1a2b3c4d.bin"), Date(timeIntervalSince1970: 1_798_107_300))
        XCTAssertNil(BackupSettings.date(ofVersion: "old.bin"))
    }
}
