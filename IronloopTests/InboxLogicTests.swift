import XCTest
@testable import Ironloop

final class InboxLogicTests: XCTestCase {
    func testDecodesItemsWithAndWithoutFractionalSeconds() throws {
        let json = """
        {
          "items": [
            {
              "id": "0123456789abcdef0123456789abcdef",
              "kind": "recipe",
              "url": "https://www.seriouseats.com/pasta",
              "text": "",
              "filename": "",
              "size": 0,
              "createdAt": "2026-12-30T00:40:00.123456789Z"
            },
            {
              "id": "abcdef0123456789abcdef0123456789",
              "kind": "due",
              "url": "",
              "text": "",
              "filename": "statement.pdf",
              "size": 42000,
              "createdAt": "2026-12-30T00:45:00Z"
            },
            {
              "id": "fedcba9876543210fedcba9876543210",
              "kind": "note",
              "url": "https://example.com/article",
              "text": "Read later",
              "filename": "",
              "size": 0,
              "createdAt": "2026-12-30T06:10:00.5+05:30"
            },
            {
              "id": "11111111111111111111111111111111",
              "kind": "unknown_future_kind",
              "url": "",
              "text": "ignored",
              "filename": "",
              "size": 0,
              "createdAt": "2026-12-30T00:50:00Z"
            }
          ]
        }
        """
        let items = try XCTUnwrap(InboxLogic.decode(Data(json.utf8)))
        XCTAssertEqual(items.count, 3)

        XCTAssertEqual(items[0].id, "0123456789abcdef0123456789abcdef")
        XCTAssertEqual(items[0].kind, .recipe)
        XCTAssertTrue(items[0].isLink)
        XCTAssertNotNil(items[0].createdAt)

        XCTAssertEqual(items[1].kind, .due)
        XCTAssertEqual(items[1].filename, "statement.pdf")
        XCTAssertEqual(items[1].size, 42000)
        XCTAssertTrue(items[1].isPDF)
        XCTAssertNotNil(items[1].createdAt)

        XCTAssertEqual(items[2].kind, .note)
        XCTAssertNotNil(items[2].createdAt)
    }

    func testDecodeEmptyOrInvalidReturnsExpected() {
        XCTAssertEqual(InboxLogic.decode(Data(#"{"items":[]}"#.utf8)), [])
        XCTAssertNil(InboxLogic.decode(Data("not json".utf8)))
        XCTAssertNil(InboxLogic.decode(Data("{}".utf8)))
    }

    func testDateParsingWithAndWithoutFraction() {
        let withNanos = InboxLogic.date(from: "2026-12-30T00:40:00.123456789Z")
        let withoutFraction = InboxLogic.date(from: "2026-12-30T00:40:00Z")
        let withMillis = InboxLogic.date(from: "2026-12-30T00:40:00.250Z")
        let withOffset = InboxLogic.date(from: "2026-12-30T06:10:00.5+05:30")

        XCTAssertNotNil(withNanos)
        XCTAssertNotNil(withoutFraction)
        XCTAssertNotNil(withMillis)
        XCTAssertNotNil(withOffset)

        if let a = withoutFraction, let b = withNanos {
            XCTAssertEqual(b.timeIntervalSince(a), 0.123456789, accuracy: 0.0001)
        }
        if let a = withoutFraction, let c = withMillis {
            XCTAssertEqual(c.timeIntervalSince(a), 0.25, accuracy: 0.0001)
        }
        if let a = withoutFraction, let d = withOffset {
            // 06:10:00.5+05:30 is 00:40:00.5Z
            XCTAssertEqual(d.timeIntervalSince(a), 0.5, accuracy: 0.0001)
        }

        XCTAssertNil(InboxLogic.date(from: ""))
        XCTAssertNil(InboxLogic.date(from: "2026-12-30T00:40:00.Z"))
        XCTAssertNil(InboxLogic.date(from: "bad"))
    }

    func testNoteText() {
        XCTAssertEqual(InboxLogic.noteText(text: "Buy paneer", url: ""), "Buy paneer")
        XCTAssertEqual(InboxLogic.noteText(text: "", url: "https://example.com"), "https://example.com")
        XCTAssertEqual(InboxLogic.noteText(text: "   ", url: " https://example.com "), "https://example.com")
        XCTAssertEqual(
            InboxLogic.noteText(text: "Check this out", url: "https://example.com"),
            "Check this out\nhttps://example.com"
        )
        XCTAssertEqual(
            InboxLogic.noteText(text: "Check https://example.com later", url: "https://example.com"),
            "Check https://example.com later"
        )
        XCTAssertEqual(InboxLogic.noteText(text: "", url: ""), "")
    }

    func testAlreadyFiledIDsCappedAt200() {
        var ids: [String] = []
        for i in 1...205 {
            ids = InboxLogic.recordFiled("id-\(i)", in: ids)
        }
        XCTAssertEqual(ids.count, 200)
        XCTAssertFalse(ids.contains("id-1"))
        XCTAssertFalse(ids.contains("id-5"))
        XCTAssertTrue(ids.contains("id-6"))
        XCTAssertTrue(ids.contains("id-205"))

        // Re-recording an existing ID does not duplicate it or drop another ID.
        ids = InboxLogic.recordFiled("id-10", in: ids)
        XCTAssertEqual(ids.count, 200)
        XCTAssertEqual(ids.last, "id-10")
        XCTAssertTrue(ids.contains("id-6"))
    }

    func testAlreadyFiledIDsUserDefaults() {
        let suite = "InboxLogicTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertFalse(InboxLogic.hasFiled("abc", defaults: defaults))
        InboxLogic.markFiled("abc", defaults: defaults)
        XCTAssertTrue(InboxLogic.hasFiled("abc", defaults: defaults))
    }

    func testOnlyTheDeviceThatTookANoteFilesIt() {
        XCTAssertEqual(InboxLogic.removal(status: 204), .removed)
        XCTAssertEqual(InboxLogic.removal(status: 404), .gone)
        for status in [0, 401, 500, 503] { XCTAssertEqual(InboxLogic.removal(status: status), .unknown) }

        XCTAssertEqual(InboxLogic.claim(.removed, askedBefore: false), .file)
        XCTAssertEqual(InboxLogic.claim(.removed, askedBefore: true), .file)
        XCTAssertEqual(InboxLogic.claim(.gone, askedBefore: false), .leave)
        // Asked, and the answer or the app was lost on the way: filed rather than lost.
        XCTAssertEqual(InboxLogic.claim(.gone, askedBefore: true), .file)
        XCTAssertEqual(InboxLogic.claim(.unknown, askedBefore: false), .later)
        XCTAssertEqual(InboxLogic.claim(.unknown, askedBefore: true), .later)
    }

    func testPendingNotesSurviveUntilDropped() {
        let suite = "InboxLogicTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let said = Date(timeIntervalSince1970: 1_000_000)

        XCTAssertEqual(InboxLogic.pendingNotes(defaults: defaults), [])
        InboxLogic.keepPending("a", text: "Call the bank", said: said, defaults: defaults)
        InboxLogic.keepPending("b", text: "Milk", said: said, defaults: defaults)
        InboxLogic.markTried("a", defaults: defaults)
        // Fetched again: neither doubled nor forgotten that it was asked about.
        InboxLogic.keepPending("a", text: "Call the bank", said: said, defaults: defaults)
        XCTAssertEqual(InboxLogic.pendingNotes(defaults: defaults), [
            .init(id: "a", text: "Call the bank", said: said, tried: true),
            .init(id: "b", text: "Milk", said: said),
        ])
        InboxLogic.dropPending("a", defaults: defaults)
        XCTAssertEqual(InboxLogic.pendingNotes(defaults: defaults).map(\.id), ["b"])
    }

    func testRowTitle() {
        XCTAssertEqual(
            InboxLogic.rowTitle(for: InboxItem(id: "1", kind: .recipe, url: "https://www.seriouseats.com/pasta")),
            "seriouseats.com"
        )
        XCTAssertEqual(
            InboxLogic.rowTitle(for: InboxItem(id: "2", kind: .recipe, url: "https://WWW.BBCGoodFood.com/a")),
            "BBCGoodFood.com"
        )
        XCTAssertEqual(
            InboxLogic.rowTitle(for: InboxItem(id: "3", kind: .recipe, url: "https://cooking.nytimes.com/recipes/1")),
            "cooking.nytimes.com"
        )
        XCTAssertEqual(
            InboxLogic.rowTitle(for: InboxItem(id: "4", kind: .recipe, filename: "grandma-dal.jpg")),
            "grandma-dal.jpg"
        )
        XCTAssertEqual(
            InboxLogic.rowTitle(for: InboxItem(id: "5", kind: .due, filename: "hdfc-statement.pdf")),
            "hdfc-statement.pdf"
        )
        XCTAssertEqual(
            InboxLogic.rowTitle(for: InboxItem(id: "6", kind: .recipe)),
            "Shared recipe"
        )
        XCTAssertEqual(
            InboxLogic.rowTitle(for: InboxItem(id: "7", kind: .due)),
            "Shared bill"
        )
    }

    func testRowSubtitleSaysTheKindOnce() {
        XCTAssertEqual(InboxLogic.rowSubtitle(for: InboxItem(id: "1", kind: .due, filename: "hdfc.pdf")), "Shared bill, tap to read it")
        XCTAssertEqual(InboxLogic.rowSubtitle(for: InboxItem(id: "2", kind: .due)), "Tap to read it")
        XCTAssertEqual(InboxLogic.rowSubtitle(for: InboxItem(id: "3", kind: .recipe)), "Tap to read it")
    }

    func testRefreshThrottle() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(InboxLogic.shouldRefresh(lastChecked: nil, now: t0, force: false))
        XCTAssertFalse(InboxLogic.shouldRefresh(lastChecked: t0, now: t0.addingTimeInterval(19), force: false))
        XCTAssertTrue(InboxLogic.shouldRefresh(lastChecked: t0, now: t0.addingTimeInterval(20), force: false))
        XCTAssertTrue(InboxLogic.shouldRefresh(lastChecked: t0, now: t0.addingTimeInterval(1), force: true))
    }

    func testIsPDF() {
        XCTAssertTrue(InboxLogic.isPDF(contentType: "application/pdf", filename: "", data: Data()))
        XCTAssertTrue(InboxLogic.isPDF(contentType: "application/octet-stream", filename: "bill.PDF", data: Data()))
        XCTAssertTrue(InboxLogic.isPDF(contentType: nil, filename: "", data: Data("%PDF-1.7".utf8)))
        XCTAssertFalse(InboxLogic.isPDF(contentType: "image/heic", filename: "photo.heic", data: Data([0x00, 0x01])))
    }
}
