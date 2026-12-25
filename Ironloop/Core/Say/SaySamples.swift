import Foundation

/// A made-up answer for UI tests, for one sentence. Everything else goes the way it does without a
/// server.
enum SaySamples {
    static let sentence = "Had poha and chai, took my magnesium and iron, 20 minutes on the treadmill, weight 73.2, buy bananas"

    static func read(_ text: String) -> SayRead? {
        guard text == sentence else { return nil }
        return SayRead(entries: [
            SayEntry(kind: .meal, said: "Had poha and chai", name: "Poha and chai"),
            SayEntry(kind: .dose, said: "took my magnesium", name: "magnesium", match: "Magnesium"),
            // Two of them in the sample medicines: this one has to ask.
            SayEntry(kind: .dose, said: "and iron", name: "iron"),
            SayEntry(kind: .workout, said: "20 minutes on the treadmill", name: "treadmill", match: "Treadmill", minutes: 20),
            SayEntry(kind: .body, said: "weight 73.2", name: "weight", measure: "weight", amount: 73.2),
            SayEntry(kind: .shopping, said: "buy bananas", name: "bananas", status: .planned),
        ])
    }
}
