import XCTest
@testable import Ironloop

final class PaneMemoryTests: XCTestCase {
    private let t = Date(timeIntervalSince1970: 1_790_000_000)
    private var memory = PaneMemory<String, [Int]>(shown: "home")

    override func setUp() {
        memory = PaneMemory(shown: "home")
        memory.show("gym", now: t)
        memory.changed("gym", to: [1, 2], now: t)
    }

    func testEachPartKeepsItsPages() {
        memory.show("week", now: t + 5)
        XCTAssertNil(memory.pages(of: "week"))
        memory.changed("week", to: [7], now: t + 6)
        memory.show("gym", now: t + 9)
        XCTAssertEqual(memory.pages(of: "gym"), [1, 2])
        XCTAssertEqual(memory.pages(of: "week"), [7])
    }

    func testTheStackEmptiedAfterThePickIsNotGoingBack() {
        memory.show("week", now: t + 5)
        memory.changed("gym", to: nil, now: t + 5.01)
        XCTAssertEqual(memory.pages(of: "gym"), [1, 2])
    }

    func testTheStackEmptiedJustBeforeThePickIsNotGoingBack() {
        memory.changed("gym", to: nil, now: t + 5)
        memory.show("week", now: t + 5.05)
        XCTAssertEqual(memory.pages(of: "gym"), [1, 2])
    }

    func testGoingBackIsRemembered() {
        memory.changed("gym", to: [1], now: t + 5)
        XCTAssertEqual(memory.pages(of: "gym"), [1])
        memory.changed("gym", to: nil, now: t + 6)
        memory.show("week", now: t + 8)
        XCTAssertNil(memory.pages(of: "gym"))
    }

    func testALinkForgetsThePages() {
        memory.show("week", now: t + 5)
        memory.forget("gym")
        memory.show("gym", now: t + 6)
        XCTAssertNil(memory.pages(of: "gym"))
    }

    func testPickingTheSameAgainChangesNothing() {
        memory.show("gym", now: t + 5)
        XCTAssertEqual(memory.shown, "gym")
        XCTAssertEqual(memory.pages(of: "gym"), [1, 2])
    }
}
