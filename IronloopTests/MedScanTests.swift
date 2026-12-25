import XCTest
@testable import Ironloop

final class MedScanTests: XCTestCase {
    private let serverJSON = """
    {"name":"Dolo 650","generic":"Paracetamol 650 mg","dose":"650 mg","form":"tablet","used_for":"fever, pain",
     "category":"Pain & fever","quantity":15,"unit":"tablets","expiry":"2028-02","batch":"DOBS3975",
     "manufacturer":"Micro Labs Limited","prescription_only":false,"warnings":["Store below 25°C"],"unreadable":false}
    """

    func testDecodesServerReply() throws {
        let r = try JSONDecoder().decode(ServerAPI.MedScan.self, from: Data(serverJSON.utf8))
        XCTAssertEqual(r.name, "Dolo 650")
        XCTAssertEqual(r.quantity, 15)
        XCTAssertEqual(MedScanLogic.form(r.form), .tablet)
        XCTAssertEqual(MedScanLogic.form("weird"), .other)
    }

    func testExpiryIsEndOfMonth() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let d = MedScanLogic.expiryDate("2028-02", calendar: cal)!
        let c = cal.dateComponents([.year, .month, .day], from: d)
        XCTAssertEqual([c.year, c.month, c.day], [2028, 2, 29]) // leap year
        XCTAssertNil(MedScanLogic.expiryDate(nil, calendar: cal))
        XCTAssertNil(MedScanLogic.expiryDate("2028-13", calendar: cal))
        XCTAssertNil(MedScanLogic.expiryDate("02/2028", calendar: cal))
    }

    func testNotesAndMerge() throws {
        var r = try JSONDecoder().decode(ServerAPI.MedScan.self, from: Data(serverJSON.utf8))
        r.prescription_only = true
        let notes = MedScanLogic.notes(r)
        XCTAssertEqual(notes, "Paracetamol 650 mg\nPrescription only\nBy Micro Labs Limited\nBatch DOBS3975\nStore below 25°C")
        let merged = MedScanLogic.merge(existing: "Keep for travel\nbatch dobs3975", scanned: notes)
        XCTAssertTrue(merged.hasPrefix("Keep for travel\nbatch dobs3975\nParacetamol"))
        XCTAssertEqual(merged.components(separatedBy: "\n").filter { $0.lowercased() == "batch dobs3975" }.count, 1)
        XCTAssertEqual(MedScanLogic.merge(existing: "", scanned: "A"), "A")
    }

    func testCameraAutoOpenSkipsIPadMultitasking() {
        XCTAssertTrue(MedScanLogic.shouldAutoOpenCamera(
            cameraAvailable: true, hasPhotos: false, isPad: false, isCompactWidth: true, windowWidth: 390, screenWidth: 390
        ))
        XCTAssertTrue(MedScanLogic.shouldAutoOpenCamera(
            cameraAvailable: true, hasPhotos: false, isPad: true, isCompactWidth: false, windowWidth: 1024, screenWidth: 1024
        ))
        XCTAssertFalse(MedScanLogic.shouldAutoOpenCamera(
            cameraAvailable: true, hasPhotos: false, isPad: true, isCompactWidth: true, windowWidth: 320, screenWidth: 1024
        ))
        XCTAssertFalse(MedScanLogic.shouldAutoOpenCamera(
            cameraAvailable: true, hasPhotos: false, isPad: true, isCompactWidth: false, windowWidth: 507, screenWidth: 1024
        ))
        XCTAssertFalse(MedScanLogic.shouldAutoOpenCamera(
            cameraAvailable: false, hasPhotos: false, isPad: false, isCompactWidth: true, windowWidth: 390, screenWidth: 390
        ))
        XCTAssertFalse(MedScanLogic.shouldAutoOpenCamera(
            cameraAvailable: true, hasPhotos: true, isPad: true, isCompactWidth: false, windowWidth: 1024, screenWidth: 1024
        ))
    }
}
