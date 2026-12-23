import XCTest
@testable import Ironloop

final class DoctorSummaryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_000_000)
    private func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86400) }

    func testDosesNotYetDueDontCount() {
        XCTAssertNil(DoctorSummaryLogic.taken([(now, false)], days: 30, now: now))
        XCTAssertEqual(DoctorSummaryLogic.taken([(ago(2), true), (ago(1), false), (now, false)], days: 30, now: now), "marked taken 1 of 2 doses in 30 days")
        XCTAssertNil(DoctorSummaryLogic.taken([(ago(2), false), (ago(1), false)], days: 30, now: now), "never ticked is not the same as missed")
    }

    func testBodyShowsLatestAndSpread() {
        let rows = DoctorSummaryLogic.body([
            .init(kind: .bloodPressure, date: ago(20), value: 128, value2: 84), .init(kind: .bloodPressure, date: ago(1), value: 142, value2: 88),
            .init(kind: .weight, date: ago(3), value: 73.1), .init(kind: .glucose, date: ago(200), value: 99),
        ], days: 90, now: now)
        XCTAssertEqual(rows.map(\.name), ["Weight", "Blood pressure"])
        XCTAssertTrue(rows[1].detail.hasPrefix("142/88 mmHg on "))
        XCTAssertTrue(rows[1].detail.hasSuffix("range 128–142 / 84–88 over 2 readings"))
        XCTAssertTrue(rows[1].flagged)
        XCTAssertFalse(rows[0].detail.contains("range"))
    }

    func testLabsPutOutOfRangeFirstAndCompare() {
        func lab(_ k: String, _ d: Double, _ v: Double, _ hi: Double, _ f: LabFlag) -> DoctorSummaryLogic.Lab {
            .init(key: k, name: k, date: ago(d), value: v, text: "", unit: "%", low: nil, high: hi, flag: f)
        }
        let rows = DoctorSummaryLogic.labs([lab("A1", 5, 3, 9, .normal), lab("HbA1c", 200, 5.6, 5.7, .normal), lab("hba1c", 10, 5.9, 5.7, .high)])
        XCTAssertEqual(rows.map(\.flagged), [true, false])
        XCTAssertTrue(rows[0].detail.hasPrefix("5.9 % (range under 5.7) on "))
        XCTAssertTrue(rows[0].detail.contains("before: 5.6 % on "))
    }
}
