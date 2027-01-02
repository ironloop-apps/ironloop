import XCTest
@testable import Ironloop

final class MagazineShelfTests: XCTestCase {
    private func issue(_ id: String, _ n: Int, place: String? = nil, read: Bool = false) -> MagazineIssue {
        MagazineIssue(id: id, number: n, title: "Bowmen", deck: "", inside: "", color: "#10241e", ink: "#ffffff", minutes: 30, made: 1, read: read, place: place)
    }

    func testWhatWasReadHereWinsUntilItIsSent() {
        let all = MagazineShelf.merge([issue("2027-01-03", 1, place: "4:0.5", read: true), issue("2027-01-10", 2)],
                                      waiting: ["2027-01-03": .init(place: "9:0.1", read: false), "2026-01-01": .init(place: "1:0", read: true)])
        XCTAssertEqual(all.map(\.number), [2, 1])
        XCTAssertEqual(all[1].place, "9:0.1")
        XCTAssertTrue(all[1].read, "once read, it stays read")
    }

    func testTile() {
        var c = Calendar.current.dateComponents([.year], from: .now)
        c.year = 2027; c.month = 1; c.day = 10
        let sunday = Calendar.current.date(from: c)!, monday = sunday.addingTimeInterval(36 * 3600)
        XCTAssertEqual(MagazineShelf.status([], now: sunday), "A new issue every Sunday")
        XCTAssertEqual(MagazineShelf.status([issue("2027-01-03", 1, read: true), issue("2027-01-10", 2)], now: sunday), "New: Bowmen")
        XCTAssertEqual(MagazineShelf.status([issue("2027-01-10", 2, place: "3:0")], now: sunday), "Carry on with No. 2")
        XCTAssertEqual(MagazineShelf.status([issue("2027-01-10", 2, read: true)], now: sunday), "Read. Next one in a week")
        XCTAssertEqual(MagazineShelf.status([issue("2027-01-10", 2, read: true)], now: monday), "Next issue on Sunday")
    }

    func testColoursAndSeal() {
        XCTAssertEqual(MagazineShelf.rgb("#ff0080")?.0, 1)
        XCTAssertNil(MagazineShelf.rgb("red"))
        let page = MagazineShelf.sealed("<html><head><title>x</title></head></html>")
        XCTAssertTrue(page.hasPrefix("<html><head><meta http-equiv=\"Content-Security-Policy\""))
        XCTAssertEqual(issue("2027-01-03", 1).day.map { Calendar(identifier: .gregorian).component(.day, from: $0) }, 3)
    }

    func testServerList() throws {
        let raw = ##"[{"id":"2027-01-03","number":1,"title":"t","deck":"d","inside":"i","color":"#10241e","ink":"#eef3d2","minutes":35,"made":1767412345,"read":false}]"##
        let all = try JSONDecoder().decode([MagazineIssue].self, from: Data(raw.utf8))
        XCTAssertEqual(all.first?.minutes, 35)
        XCTAssertFalse(all[0].started)
    }
}
