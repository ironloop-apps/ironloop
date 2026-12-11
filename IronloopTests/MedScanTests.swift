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
}

final class DueScanTests: XCTestCase {
    func testParsesScanDate() {
        let d = DueEditView.isoDay("2028-03-14")!
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        XCTAssertEqual([c.year, c.month, c.day], [2028, 3, 14])
        XCTAssertNil(DueEditView.isoDay("14/03/2028"))
    }

    func testDecodesServerReply() throws {
        let json = #"{"kind":"warranty","name":"LG washing machine","due_day":null,"date":"2028-03-14","repeat":"none","amount":38990,"notes":"Bought at Croma","unreadable":false}"#
        let r = try JSONDecoder().decode(ServerAPI.DueScan.self, from: Data(json.utf8))
        XCTAssertEqual(r.repeat, "none")
        XCTAssertEqual(r.amount, 38990)
    }
}
