import XCTest
@testable import Ironloop

final class BackupSettingsTests: XCTestCase {
    func testChoicesComeBackAndSecretsStayOut() throws {
        let data = try XCTUnwrap(BackupSettings.collect([
            "gym.weightUnit": "kg", "refill.last.ABC": 15, "health.seenWeights": ["a", "b"], "health.saveMeals": true, "records.zone": "Asia/Kolkata", "records.zoneSince": 5.0,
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
        XCTAssertEqual(d.string(forKey: DayZone.zoneKey), "Asia/Kolkata", "where the records in it were made")
        XCTAssertEqual(d.double(forKey: DayZone.sinceKey), 5)
        XCTAssertEqual(d.stringArray(forKey: "health.seenWeights"), ["a", "b", "c"])
        for key in ["server.url", "device.reminders", "backup.keyID", "health.sentMeals"] {
            XCTAssertNil(d.object(forKey: key), key)
        }
        BackupSettings.apply(Data("junk".utf8), to: d)
        XCTAssertEqual(d.string(forKey: "gym.weightUnit"), "kg")
    }

    func testSettingsSurviveBeingClosedRightAfterTheSwap() throws {
        let fm = FileManager.default
        let support = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let download = support.appendingPathComponent(RestoreSwap.pendingName, isDirectory: true)
        try fm.createDirectory(at: download, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: support) }
        try XCTUnwrap(BackupSettings.collect(["gym.weightUnit": "kg"])).write(to: download.appendingPathComponent(BackupSettings.path))
        let name = "test.backup.aside.\(UUID().uuidString)"
        let d = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { d.removePersistentDomain(forName: name) }

        BackupSettings.setAside(from: download, in: support)
        XCTAssertTrue(RestoreSwap.apply(in: support))
        XCTAssertFalse(fm.fileExists(atPath: download.path))
        // Closed here; at the next launch there is no download any more.
        BackupSettings.setAside(from: download, in: support)
        BackupSettings.applyAside(in: support, to: d)
        XCTAssertEqual(d.string(forKey: "gym.weightUnit"), "kg")
        // Once only: a later choice stands.
        d.set("lb", forKey: "gym.weightUnit")
        BackupSettings.applyAside(in: support, to: d)
        XCTAssertEqual(d.string(forKey: "gym.weightUnit"), "lb")
    }

    func testDateOfABackup() {
        XCTAssertEqual(BackupSettings.date(ofVersion: "20261224T101500.123456789Z-1a2b3c4d.bin"), Date(timeIntervalSince1970: 1_798_107_300))
        XCTAssertNil(BackupSettings.date(ofVersion: "old.bin"))
    }
}
