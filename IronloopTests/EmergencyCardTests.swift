import XCTest
@testable import Ironloop

final class EmergencyCardTests: XCTestCase {
    private func card(name: String = "", blood: String = "", allergies: String = "", notes: String = "") -> EmergencyCard {
        EmergencyCard(fullName: name, bloodGroup: blood, allergies: allergies, notes: notes)
    }

    func testTwoCardsReadAsOne() {
        let a = card(name: "Sample", blood: "A+", allergies: "Penicillin"), b = card(blood: "O+", allergies: "Dust")
        for cards in [[a, b], [b, a]] {
            let m = EmergencyCard.merged(cards)
            XCTAssertEqual(m?.allergies, "Penicillin\nDust")
            XCTAssertEqual(m?.bloodGroup, "A+")
            XCTAssertEqual(m?.notes, "Blood group also entered as: O+")
        }
        XCTAssertNil(EmergencyCard.merged([]))
    }

    func testMergingAgainAddsNothing() {
        var m = card(name: "Sample", blood: "A+", allergies: "Penicillin")
        let b = card(blood: "O+", allergies: "Dust, nuts")
        m.absorb(b)
        let once = m
        m.absorb(b)
        XCTAssertEqual(m, once)
        XCTAssertEqual(EmergencyCard.merged([once, once]), once)
    }

    /// The form was open on card A when the other device merged A into B and deleted A.
    func testSavingAfterAMergeKeepsBothAllergies() {
        let opened = card(allergies: "Dust"), now = card(allergies: "Penicillin\nDust")
        XCTAssertEqual(EmergencyCard.saved(opened: opened, typed: card(allergies: "Dust, nuts"), now: now).allergies,
                       "Penicillin\nDust\nDust, nuts")
        // Left alone here: as it is now.
        XCTAssertEqual(EmergencyCard.saved(opened: opened, typed: card(allergies: "Dust", notes: "Hi"), now: now).allergies, "Penicillin\nDust")
    }

    /// The form opened empty and the card arrived before Save.
    func testTypedWinsWhenACardArrives() {
        let out = EmergencyCard.saved(opened: card(), typed: card(name: "Typed", blood: "B+"), now: card(name: "Synced", blood: "A+", allergies: "Dust"))
        XCTAssertEqual(out.fullName, "Typed")
        XCTAssertEqual(out.bloodGroup, "B+")
        XCTAssertEqual(out.allergies, "Dust")
        XCTAssertEqual(out.notes, "Name also entered as: Synced\nBlood group also entered as: A+")
    }

    func testNothingElseChangedSavesWhatWasTyped() {
        let opened = card(blood: "A+", allergies: "Dust, nuts")
        let out = EmergencyCard.saved(opened: opened, typed: card(blood: "O+", allergies: " Dust "), now: opened)
        XCTAssertEqual(out, card(blood: "O+", allergies: "Dust"))
    }

    func testContactsFromBothStay() {
        let one = EmergencyContact(name: "One", relation: "", phone: "1"), two = EmergencyContact(name: "Two", relation: "", phone: "2")
        var typed = card(), now = card()
        typed.contacts = [one, EmergencyContact(name: " ", relation: "", phone: "")]
        now.contacts = [two]
        XCTAssertEqual(EmergencyCard.saved(opened: card(), typed: typed, now: now).contacts, [two, one])
        XCTAssertEqual(EmergencyCard.saved(opened: now, typed: typed, now: now).contacts, [one])
    }

    func testChangedContactIsKeptWhenAnotherDeviceAddsOne() {
        let mum = EmergencyContact(name: "Mum", relation: "", phone: "1")
        let dad = EmergencyContact(name: "Dad", relation: "", phone: "2")
        var opened = EmergencyCard(), typed = EmergencyCard(), now = EmergencyCard()
        opened.contacts = [mum]
        now.contacts = [mum, dad]
        var mother = mum
        mother.relation = "Mother"
        typed.contacts = [mother]
        XCTAssertEqual(EmergencyCard.saved(opened: opened, typed: typed, now: now).contacts, [mother, dad])

        // the number was changed on the other device, only a new row was typed here
        var moved = mum
        moved.phone = "3"
        now.contacts = [moved]
        typed.contacts = [mum, dad]
        XCTAssertEqual(EmergencyCard.saved(opened: opened, typed: typed, now: now).contacts, [moved, dad])
    }

    func testHalfFilledFieldIsKept() {
        var typed = card()
        typed.extraFields = [EmergencyField(label: "", value: "Implant"), EmergencyField(label: " ", value: "")]
        XCTAssertEqual(typed.cleaned.extraFields.map { [$0.label, $0.value] }, [["Note", "Implant"]])
    }
}
