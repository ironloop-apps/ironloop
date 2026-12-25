import Foundation

struct EmergencyField: Codable, Hashable, Identifiable {
    var id = UUID()
    var label: String
    var value: String
}

struct EmergencyContact: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var relation: String
    var phone: String
}

/// What the emergency card says, apart from where it is stored. Two devices can each have made one,
/// and until they are one again it is read as if they were: an allergy on either is an allergy.
struct EmergencyCard: Equatable {
    var fullName = ""
    var bloodGroup = ""
    var allergies = ""
    var conditions = ""
    var doctor = ""
    var insurance = ""
    var notes = ""
    var contacts: [EmergencyContact] = []
    var extraFields: [EmergencyField] = []

    private static let texts: [WritableKeyPath<EmergencyCard, String>] = [\.allergies, \.conditions, \.doctor, \.insurance, \.notes]
    /// These hold one thing: a second answer is written in the notes instead.
    private static let singles: [(label: String, path: WritableKeyPath<EmergencyCard, String>)] =
        [("Name", \.fullName), ("Blood group", \.bloodGroup)]

    var filled: Int {
        SyncLogic.filledCount([fullName, bloodGroup, allergies, conditions, doctor, insurance, notes],
                              extra: contacts.count + extraFields.count)
    }

    var isEmpty: Bool { filled == 0 }

    /// Without stray spaces and empty rows.
    var cleaned: EmergencyCard {
        let t = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines) }
        var c = self
        for p in Self.texts + Self.singles.map(\.path) { c[keyPath: p] = t(c[keyPath: p]) }
        c.contacts = contacts.filter { !t($0.name).isEmpty || !t($0.phone).isEmpty }
        c.extraFields = extraFields
            .map { EmergencyField(id: $0.id, label: t($0.label), value: t($0.value)) }
            .filter { !$0.label.isEmpty || !$0.value.isEmpty }
            // Half filled in still counts: nothing you typed for an emergency is thrown away.
            .map { EmergencyField(id: $0.id, label: $0.label.isEmpty || $0.value.isEmpty ? "Note" : $0.label, value: $0.value.isEmpty ? $0.label : $0.value) }
        return c
    }

    /// Several cards as one, the fullest first. Nil when there are none.
    static func merged(_ cards: [EmergencyCard]) -> EmergencyCard? {
        guard let i = fullest(cards) else { return nil }
        var out = cards[i]
        for (j, other) in cards.enumerated() where j != i { out.absorb(other) }
        return out
    }

    static func fullest(_ cards: [EmergencyCard]) -> Int? {
        SyncLogic.single(Array(cards.indices), key: { _ in 0 }, score: { cards[$0].filled }).first
    }

    /// Takes over everything the other one says.
    mutating func absorb(_ other: EmergencyCard) {
        for p in Self.texts { self[keyPath: p] = SyncLogic.joined(self[keyPath: p], other[keyPath: p]) }
        for (label, p) in Self.singles {
            let theirs = other[keyPath: p]
            self[keyPath: p] = SyncLogic.filled(self[keyPath: p], theirs)
            noteOther(label, theirs, besides: self[keyPath: p])
        }
        addMissing(other)
    }

    /// The card after the form is saved. `opened` is how the form began and `now` is the card as it is
    /// at this moment. What was left alone stays as it is now. What was typed counts; where another
    /// device changed the same thing meanwhile, both are kept.
    static func saved(opened: EmergencyCard, typed: EmergencyCard, now: EmergencyCard) -> EmergencyCard {
        let opened = opened.cleaned, typed = typed.cleaned, now = now.cleaned
        var out = now
        for p in texts where typed[keyPath: p] != opened[keyPath: p] {
            out[keyPath: p] = now[keyPath: p] == opened[keyPath: p] ? typed[keyPath: p]
                : SyncLogic.joined(now[keyPath: p], typed[keyPath: p])
        }
        for (label, p) in singles where typed[keyPath: p] != opened[keyPath: p] {
            out[keyPath: p] = typed[keyPath: p]
            if now[keyPath: p] != opened[keyPath: p] { out.noteOther(label, now[keyPath: p], besides: typed[keyPath: p]) }
        }
        if typed.contacts != opened.contacts, now.contacts == opened.contacts { out.contacts = typed.contacts }
        if typed.extraFields != opened.extraFields, now.extraFields == opened.extraFields { out.extraFields = typed.extraFields }
        // Only what was typed here: a row left alone must not bring back what the other device changed.
        var rest = EmergencyCard()
        for c in typed.contacts where !opened.contacts.contains(c) {
            if let i = out.contacts.firstIndex(where: { $0.id == c.id }) { out.contacts[i] = c } else { rest.contacts.append(c) }
        }
        rest.extraFields = typed.extraFields.filter { !opened.extraFields.contains($0) }
        out.addMissing(rest)
        return out
    }

    private mutating func noteOther(_ label: String, _ value: String, besides kept: String) {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty, v.caseInsensitiveCompare(kept.trimmingCharacters(in: .whitespacesAndNewlines)) != .orderedSame else { return }
        notes = SyncLogic.joined(notes, "\(label) also entered as: \(v)")
    }

    private mutating func addMissing(_ other: EmergencyCard) {
        for c in other.contacts {
            if let i = contacts.firstIndex(where: { $0.name == c.name && $0.phone == c.phone }) {
                contacts[i].relation = SyncLogic.filled(contacts[i].relation, c.relation)
            } else {
                contacts.append(c)
            }
        }
        for f in other.extraFields where !extraFields.contains(where: { $0.label == f.label && $0.value == f.value }) { extraFields.append(f) }
    }
}
