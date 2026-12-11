import XCTest
@testable import Ironloop

final class IndianAQITests: XCTestCase {
    func testBandEdges() {
        XCTAssertEqual(IndianAQI.subIndex(.pm25, 0), 0)
        XCTAssertEqual(IndianAQI.subIndex(.pm25, 30), 50)
        XCTAssertEqual(IndianAQI.subIndex(.pm25, 60), 100)
        XCTAssertEqual(IndianAQI.subIndex(.pm25, 90), 200)
        XCTAssertEqual(IndianAQI.subIndex(.pm10, 100), 100)
        XCTAssertEqual(IndianAQI.subIndex(.pm10, 250), 200)
    }

    func testInterpolationInsideBand() {
        // PM2.5 75.5 sits halfway in 61-90 -> 101 + 99 * 14.5/29 = 150.5 -> 151 (rounded half up) or 150.
        XCTAssertEqual(Double(IndianAQI.subIndex(.pm25, 75.5)), 150.5, accuracy: 1)
    }

    func testGapValueGoesToUpperBand() {
        XCTAssertEqual(IndianAQI.subIndex(.pm25, 30.5), 51)
    }

    func testAboveScaleCaps() {
        XCTAssertEqual(IndianAQI.subIndex(.pm25, 900), 500)
    }

    func testOverallIsMaxAndNeedsPM() {
        let r = IndianAQI.aqi([.pm25: 95, .pm10: 120, .no2: 30])!
        XCTAssertEqual(r.dominant, .pm25)
        XCTAssertGreaterThan(r.value, 200)
        XCTAssertNil(IndianAQI.aqi([.no2: 30, .o3: 40]))
    }

    func testCategories() {
        XCTAssertEqual(IndianAQI.Category.of(50), .good)
        XCTAssertEqual(IndianAQI.Category.of(51), .satisfactory)
        XCTAssertEqual(IndianAQI.Category.of(200), .moderate)
        XCTAssertEqual(IndianAQI.Category.of(301), .veryPoor)
        XCTAssertEqual(IndianAQI.Category.of(450), .severe)
    }

    func testCPCBStationShortName() {
        XCTAssertEqual("Anand Vihar, Delhi - DPCC".cpcbShortName, "Anand Vihar")
        XCTAssertEqual("DM Office_Kasipur, Samastipur - BSPCB".cpcbShortName, "DM Office_Kasipur")
        XCTAssertEqual("Sector-62, Noida - IMD".cpcbShortName, "Sector-62")
        XCTAssertEqual("Plain".cpcbShortName, "Plain")
    }
}
