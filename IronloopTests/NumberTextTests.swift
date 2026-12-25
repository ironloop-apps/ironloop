import XCTest
@testable import Ironloop

final class NumberTextTests: XCTestCase {
    func testReadsWhatYouType() {
        XCTAssertEqual(NumberText.parse("72.5"), 72.5)
        XCTAssertEqual(NumberText.parse("72,5"), 72.5)
        XCTAssertEqual(NumberText.parse("72."), 72)
        XCTAssertEqual(NumberText.parse("0,125"), 0.125)
        XCTAssertEqual(NumberText.parse("-0,125"), -0.125)
        XCTAssertEqual(NumberText.parse(",125"), 0.125)
        XCTAssertEqual(NumberText.parse("-1,250"), -1250)
        XCTAssertEqual(NumberText.parse("0"), 0)
        XCTAssertEqual(NumberText.parse(" 60,000 "), 60_000)
        XCTAssertEqual(NumberText.parse("1,00,000"), 100_000)
        XCTAssertEqual(NumberText.parse("1,250.75"), 1250.75)
        XCTAssertNil(NumberText.parse(""))
        XCTAssertNil(NumberText.parse("."))
        XCTAssertNil(NumberText.parse("abc"))
        XCTAssertNil(NumberText.parse("nan"))
    }

    func testShownWithoutSeparatorsSoItCanBeEdited() {
        XCTAssertEqual(NumberText.field(60_000), "60000")
        XCTAssertEqual(NumberText.field(72.5), "72.5")
        XCTAssertEqual(NumberText.field(312.4, decimals: 0), "312")
        XCTAssertEqual(NumberText.field(0), "0")
        XCTAssertEqual(NumberText.field(nil), "")
        XCTAssertEqual(NumberText.field(100, decimals: 0), "100")
    }

    func testValueEntryParsing() {
        XCTAssertEqual(NumberText.valueEntry(""), .keepExisting)
        XCTAssertEqual(NumberText.valueEntry("   "), .keepExisting)
        XCTAssertEqual(NumberText.valueEntry("82.5"), .apply(82.5))
        XCTAssertEqual(NumberText.valueEntry("82,5"), .apply(82.5))
        XCTAssertEqual(NumberText.valueEntry("-5"), .apply(0))
        XCTAssertEqual(NumberText.valueEntry("80kg"), .invalid)
    }
}
