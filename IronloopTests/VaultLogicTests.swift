import XCTest
@testable import Ironloop

final class VaultLogicTests: XCTestCase {
    func testIdleLockAfterFiveMinutesWithoutTouch() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(VaultLogic.idleTimeout, 300)
        XCTAssertFalse(VaultLogic.shouldIdleLock(isUnlocked: true, hasUnsavedForm: false, lastActivity: start, now: start.addingTimeInterval(299)))
        XCTAssertTrue(VaultLogic.shouldIdleLock(isUnlocked: true, hasUnsavedForm: false, lastActivity: start, now: start.addingTimeInterval(300)))
        XCTAssertTrue(VaultLogic.shouldIdleLock(isUnlocked: true, hasUnsavedForm: false, lastActivity: start, now: start.addingTimeInterval(600)))
    }

    func testIdleLockDoesNotFireWhenLockedOrFormHasChanges() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let later = start.addingTimeInterval(600)
        XCTAssertFalse(VaultLogic.shouldIdleLock(isUnlocked: false, hasUnsavedForm: false, lastActivity: start, now: later))
        XCTAssertFalse(VaultLogic.shouldIdleLock(isUnlocked: true, hasUnsavedForm: true, lastActivity: start, now: later))
        XCTAssertGreaterThanOrEqual(VaultLogic.nextCheckDelay(hasUnsavedForm: true, lastActivity: start, now: later), 1)
        XCTAssertEqual(VaultLogic.nextCheckDelay(hasUnsavedForm: false, lastActivity: start, now: start.addingTimeInterval(120)), 180)
        XCTAssertEqual(VaultLogic.nextCheckDelay(hasUnsavedForm: false, lastActivity: start, now: later), 1)
    }

    func testEmptyMainOnlyShownWhenNotSearching() {
        XCTAssertTrue(VaultLogic.showsEmptyMain(normalCount: 0, isSearching: false))
        XCTAssertFalse(VaultLogic.showsEmptyMain(normalCount: 0, isSearching: true))
        XCTAssertFalse(VaultLogic.showsEmptyMain(normalCount: 2, isSearching: false))
    }

    func testDeleteDialogOnlyStaysOpenWhenOpenActiveAndUncaptured() {
        XCTAssertTrue(VaultLogic.keepsDeleteDialogOpen(isOpen: true, isActive: true, isCaptured: false))
        XCTAssertFalse(VaultLogic.keepsDeleteDialogOpen(isOpen: false, isActive: true, isCaptured: false))
        XCTAssertFalse(VaultLogic.keepsDeleteDialogOpen(isOpen: true, isActive: false, isCaptured: false))
        XCTAssertFalse(VaultLogic.keepsDeleteDialogOpen(isOpen: true, isActive: true, isCaptured: true))
    }
}

/// Every way into the vault, with a Keychain and a disk made of numbers. 1 is the key the vault here was sealed with.
final class VaultDoorTests: XCTestCase {
    private struct Refused: Error {}

    private final class Phone {
        var own: Int?, copy: Int?
        let sealed: Int?
        var answers = true, takesKeys = true
        /// Face ID was given since the last time it was opened.
        var asked = false
        private var made = 10

        init(own: Int?, copy: Int?, sealed: Int?) {
            self.own = own
            self.copy = copy
            self.sealed = sealed
        }

        func open() throws -> Int {
            asked = false
            return try VaultDoor<Int>(
                ask: {
                    guard let own = self.own else { return nil }
                    guard self.answers else { throw Refused() }
                    self.asked = true
                    return own
                },
                keep: { key in
                    guard self.takesKeys else { throw Refused() }
                    self.own = key
                },
                replace: { key in
                    self.own = nil
                    guard self.takesKeys else { throw Refused() }
                    self.own = key
                },
                readCopy: { self.copy },
                writeCopy: { self.copy = $0 },
                fits: { self.sealed == nil || $0 == self.sealed },
                isNew: { self.sealed == nil },
                make: {
                    self.made += 1
                    return self.made
                }
            ).open()
        }
    }

    func testNoKeyWithoutAskingAndNoneIsLost() throws {
        for own in [nil, 1, 2] as [Int?] { for copy in [nil, 1, 2] as [Int?] { for sealed in [nil, 1] as [Int?] {
            for (answers, takesKeys) in [(true, true), (false, true), (true, false)] {
                let phone = Phone(own: own, copy: copy, sealed: sealed)
                let note = "own \(own ?? 0), copy \(copy ?? 0), sealed \(sealed ?? 0), answers \(answers), takes keys \(takesKeys)"
                let canOpen = sealed == nil || own == 1 || copy == 1
                (phone.answers, phone.takesKeys) = (answers, takesKeys)
                let first = try? phone.open()
                XCTAssertTrue(first == nil || phone.asked, "a key without asking: \(note)")
                if !answers { XCTAssertNil(first, note) }
                if sealed != nil, canOpen { XCTAssertTrue(phone.own == 1 || phone.copy == 1, "the vault's key is gone: \(note)") }

                // Whatever went wrong, the next try works.
                (phone.answers, phone.takesKeys) = (true, true)
                let second = try? phone.open()
                XCTAssertTrue(second == nil || phone.asked, "a key without asking: \(note)")
                if let sealed {
                    XCTAssertEqual(second == sealed, canOpen, note)
                    XCTAssertEqual(phone.copy == sealed, canOpen, "the next backup has no key for it: \(note)")
                } else {
                    XCTAssertNotNil(second, note)
                    XCTAssertEqual(phone.copy, second, note)
                    if let first { XCTAssertEqual(first, second, note) }
                }
            }
        } } }
    }

    /// Restored on a new phone, and the question cancelled: still shut, and it opens once it is answered.
    func testRestoredOnANewPhoneItAsks() throws {
        let phone = Phone(own: nil, copy: 1, sealed: 1)
        phone.answers = false
        XCTAssertThrowsError(try phone.open())
        XCTAssertEqual([phone.own, phone.copy], [1, 1])
        phone.answers = true
        XCTAssertEqual(try phone.open(), 1)
        XCTAssertTrue(phone.asked)
    }
}
