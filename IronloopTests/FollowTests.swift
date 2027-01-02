import XCTest
@testable import Ironloop

final class FollowTests: XCTestCase {
    private func line(_ text: String) -> FollowedSubject.Line {
        .init(text: text, when: nil, quote: "q " + text, source: .init(title: "", url: "https://www.example.com/a", published: nil))
    }

    private func subject(_ id: String, read: String?, _ updates: [(String, String)]) -> FollowedSubject {
        FollowedSubject(id: id, name: id, added: "2026-12-01T08:00:00Z", checked: "2027-01-02T01:30:00Z", read: read, checking: false,
                        updates: updates.map { .init(at: $0.0, lines: [line($0.1)]) }, story: [line("a"), line("old")])
    }

    func testServersTimes() {
        let a = FollowTime.date("2027-01-02T01:30:00.123456789+05:30"), b = FollowTime.date("2027-01-01T20:00:00Z")
        XCTAssertEqual(a!.timeIntervalSince(b!), 0.1234, accuracy: 0.001)
        XCTAssertNil(FollowTime.date("yesterday"))
        XCTAssertNil(FollowTime.date(nil))
    }

    func testWhatIsNew() {
        let s = subject("s", read: "2027-01-01T00:00:00Z", [("2027-01-02T01:30:00.5Z", "a"), ("2026-12-28T01:30:00Z", "b")])
        XCTAssertEqual(s.fresh.map(\.at), ["2027-01-02T01:30:00.5Z"])
        XCTAssertEqual(s.older.count, 1)
        XCTAssertEqual(s.rest(s.story).map(\.text), ["old"], "what stands above isn't said twice")
        XCTAssertEqual(subject("never", read: nil, [("2026-12-28T01:30:00Z", "b")]).fresh.count, 1)
    }

    /// Read to the last digit: the update that was read isn't new again.
    func testReadHereFirst() {
        let server = [subject("s", read: nil, [("2027-01-02T01:30:00.123456789Z", "a")])]
        let mine = FollowLogic.merge(server, read: ["s": "2027-01-02T01:30:00.123456789Z"])
        XCTAssertTrue(mine[0].fresh.isEmpty)
        let later = FollowLogic.merge([subject("s", read: "2027-01-03T00:00:00Z", [])], read: ["s": "2027-01-02T00:00:00Z"])
        XCTAssertEqual(later[0].read, "2027-01-03T00:00:00Z", "the other device read further")
    }

    func testOrderAndWords() {
        let now = FollowTime.date("2027-01-02T10:00:00Z")!
        let quiet = subject("quiet", read: "2027-01-02T00:00:00Z", [("2026-12-28T10:00:00Z", "b")])
        let old = subject("old news", read: nil, [("2026-12-30T01:30:00Z", "x")]), new = subject("news", read: nil, [("2027-01-02T01:30:00Z", "y")])
        XCTAssertEqual(FollowLogic.sorted([quiet, old, new]).map(\.id), ["news", "old news", "quiet"])
        XCTAssertEqual(FollowLogic.status([quiet, new]), "New: news")
        XCTAssertEqual(FollowLogic.status([old, new]), "2 subjects have news")
        XCTAssertEqual(FollowLogic.status([]), "Name a subject to follow")
        XCTAssertEqual(FollowLogic.line(new, now: now), "y")
        XCTAssertTrue(FollowLogic.line(quiet, now: now).hasPrefix("Nothing new since "), FollowLogic.line(quiet, now: now))
        XCTAssertTrue(FollowLogic.line(quiet, now: now).contains("December"), "a month keeps its capital: \(FollowLogic.line(quiet, now: now))")
        XCTAssertEqual(FollowTime.dayWithin(now, now: now), "today")
        XCTAssertEqual(FollowLogic.line(subject("t", read: "2027-01-02T10:00:00Z", [("2027-01-02T10:00:00Z", "b")]), now: now), "You're up to date")
        XCTAssertTrue(FollowLogic.line(FollowedSubject(id: "n", name: "n", added: "", checking: true), now: now).hasPrefix("Being looked into"))
    }

    func testTheServersList() throws {
        let raw = #"{"id":"ab","name":"N","added":"2027-01-01T00:00:00Z","checking":false,"updates":[],"story":[{"text":"t","quote":"q","source":{"title":"T","url":"https://a.b"}}],"disputed":null,"watch":[],"tried":"2027-01-01T00:00:00Z","tries":1}"#
        let s = try JSONDecoder().decode(FollowedSubject.self, from: Data(raw.utf8))
        XCTAssertTrue(s.starting)
        XCTAssertEqual(FollowTime.host("https://www.example.com/x"), "example.com")
    }
}
