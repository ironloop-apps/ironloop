import XCTest
@testable import Ironloop

/// Time words, as said on Saturday 26 December 2026 unless a test says otherwise.
final class SayTimeTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = .current; return c }
    private func at(_ day: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m))! }

    private func read(_ words: String, said: Date, ahead: Bool = false) -> SayWhen? { SayTime.parse(words, said: said, ahead: ahead, calendar: cal) }

    private func check(_ words: String, _ want: Date, said: Date, ahead: Bool = false, line: UInt = #line) {
        XCTAssertEqual(read(words, said: said, ahead: ahead)?.at, want, words, line: line)
    }

    func testPartsOfTheDayThatPassed() {
        let noon = at(26, 13)
        check("this morning", at(26, 9), said: noon)
        check("subah", at(26, 9), said: noon)
        check("aaj subah ko", at(26, 9), said: noon)
        check("yesterday evening", at(25, 18), said: noon)
        check("kal shaam ko", at(25, 18), said: noon)
        check("last night", at(25, 21), said: noon)
        check("kal raat", at(25, 21), said: noon)
        check("at night", at(25, 21), said: noon)
        check("after lunch", at(26, 13), said: noon)
        check("before lunch", at(26, 9), said: noon)
        check("सुबह", at(26, 9), said: noon)
        // Still morning: the usual hour hasn't come yet.
        check("this morning", at(26, 7, 30), said: at(26, 7, 30))
        XCTAssertEqual(read("this morning", said: noon)?.kind, .part)
        XCTAssertEqual(read("this morning", said: noon)?.readings.first?.from, at(26, 4))
    }

    func testClockTimesThatPassed() {
        check("at 2", at(26, 14), said: at(26, 15))
        check("2 baje", at(26, 14), said: at(26, 15))
        check("around 2:30 pm", at(26, 14, 30), said: at(26, 15))
        check("at 8", at(26, 8), said: at(26, 10))
        check("at 14:05", at(26, 14, 5), said: at(26, 15))
        check("subah 8 baje", at(26, 8), said: at(26, 23))
        check("8 in the evening", at(26, 20), said: at(26, 23))
        check("at 9 15", at(26, 9, 15), said: at(26, 10))
        check("half past 8", at(26, 8, 30), said: at(26, 10))
        check("quarter to 1", at(26, 12, 45), said: at(26, 13))
        check("yesterday at 2", at(25, 14), said: at(26, 10))
        check("kal raat 11 baje", at(25, 23), said: at(26, 10))
        check("last night at 1 am", at(26, 1), said: at(26, 10))
        // The clock on the wall is a little ahead of the phone.
        check("at 3", at(26, 14, 57), said: at(26, 14, 57))
    }

    func testNeverInTheFuture() {
        for h in 0..<24 {
            for words in ["at 3", "at 9", "this morning", "tonight", "today", "yesterday", "kal", "at 11:59 pm", "monday", "in the evening", "abhi"] {
                let said = at(26, h, 30)
                for r in read(words, said: said)?.readings ?? [] {
                    // Five minutes of slack, cut off at the moment it was said.
                    XCTAssertLessThanOrEqual(r.at, said, "\(words) at \(h)")
                }
            }
        }
    }

    func testTwoReadingsAreKept() {
        // At ten in the evening, "at 9" can be either.
        XCTAssertEqual(read("at 9", said: at(26, 22))?.readings.map(\.at), [at(26, 21), at(26, 9)])
        // At ten in the morning it can't be last night's.
        XCTAssertEqual(read("at 9", said: at(26, 10))?.readings.map(\.at), [at(26, 9)])
        XCTAssertEqual(read("at 9 pm", said: at(26, 22))?.readings.count, 1)
        // Nothing at two today yet: yesterday's is a stretch, and says so.
        XCTAssertEqual(read("at 2", said: at(26, 10))?.loose, true)
        XCTAssertEqual(read("at 2", said: at(26, 15))?.loose, false)
    }

    func testAfterMidnight() {
        let late = at(27, 0, 30)
        check("this morning", at(26, 9), said: late)
        check("this evening", at(26, 18), said: late)
        check("tonight", at(26, 21), said: late)
        check("last night", at(26, 21), said: late)
        check("today", at(26, 12), said: late)
        check("at 9", at(26, 21), said: late)
        check("at 12", at(27, 0), said: late)
        // "Yesterday" may be the day that ended half an hour ago, or the one before.
        XCTAssertEqual(read("yesterday", said: late)?.readings.map { cal.component(.day, from: $0.at) }, [26, 25])
        XCTAssertEqual(read("kal subah", said: late)?.readings.map(\.at), [at(26, 9), at(25, 9)])
        XCTAssertEqual(read("yesterday", said: at(27, 9))?.readings.count, 1)
    }

    func testAgo() {
        let said = at(26, 15)
        check("20 minutes ago", at(26, 14, 40), said: said)
        check("an hour ago", at(26, 14), said: said)
        check("half an hour ago", at(26, 14, 30), said: said)
        check("2 ghante pehle", at(26, 13), said: said)
        check("a couple of hours ago", at(26, 13), said: said)
        check("just now", said, said: said)
        check("abhi", said, said: said)
        XCTAssertEqual(read("2 days ago", said: said)?.kind, .day)
        XCTAssertEqual(read("2 days ago", said: said)?.readings.first?.from, at(24, 0))
        check("on Thursday", at(24, 12), said: said)
        check("last Saturday", at(19, 12), said: said)
        check("parso", at(24, 12), said: said)
        check("day before yesterday", at(24, 12), said: said)
    }

    func testAhead() {
        let said = at(26, 17)
        check("tomorrow", at(27, 9), said: said, ahead: true)
        check("kal", at(27, 9), said: said, ahead: true)
        check("kal subah 8 baje", at(27, 8), said: said, ahead: true)
        check("at 6", at(26, 18), said: said, ahead: true)
        check("tonight", at(26, 21), said: said, ahead: true)
        check("tonight", at(26, 23, 30), said: at(26, 22, 30), ahead: true)
        check("in 20 minutes", at(26, 17, 20), said: said, ahead: true)
        check("ek ghante mein", at(26, 18), said: said, ahead: true)
        check("in the morning", at(27, 9), said: at(26, 10), ahead: true)
        check("this evening", at(26, 19), said: at(26, 18), ahead: true)
        check("on Friday at 5", cal.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 17))!, said: said, ahead: true)
        check("on Saturday at 8 pm", at(26, 20), said: said, ahead: true)
        XCTAssertNil(read("yesterday", said: said, ahead: true))
        XCTAssertNil(read("tomorrow", said: said))
    }

    func testHalfUnderstoodIsNotUnderstood() {
        for words in ["", "for 20 minutes", "on 12 March", "next week", "when Sam came", "two baje", "at 25", "at 9:75", "9 5", "the day the lights went out"] {
            XCTAssertNil(read(words, said: at(26, 15)), words)
        }
    }

    func testTheServersReadingFillsInButNeverOverrules() {
        let said = at(26, 15)
        func of(_ words: String?, _ time: String?, _ sentence: String, ahead: Bool = false) -> SayWhen {
            SayTime.of(SayEntry(kind: .meal, time_words: words, at: time), sentence: sentence, said: said, ahead: ahead, calendar: cal)
        }
        // The words can be read here: they count, whatever came back.
        XCTAssertEqual(of("this morning", "2026-12-20T11:00", "Had poha this morning"), read("this morning", said: said))
        // Words that were never said don't.
        XCTAssertEqual(of("this morning", nil, "Had poha"), .moment(.now, said, loose: true))
        // Not readable here: the server's, marked as its own.
        XCTAssertEqual(of("on 12 march", "2027-03-12T00:00", "Goa on 12 March", ahead: true), .moment(.clock, cal.date(from: DateComponents(year: 2027, month: 3, day: 12))!, loose: true))
        // Out of place: the future for something done, or far back.
        XCTAssertEqual(of("on 12 march", "2027-03-12T00:00", "ate on 12 March"), .moment(.now, said, loose: true))
        XCTAssertEqual(of("on 12 march", "2020-03-12T00:00", "ate on 12 March").kind, .now)
        // Between two readings it may choose.
        XCTAssertEqual(SayTime.of(SayEntry(kind: .meal, time_words: "at 9", at: "2026-12-26T09:00"), sentence: "dosa at 9", said: at(26, 22), ahead: false, calendar: cal).at, at(26, 9))
    }
}
