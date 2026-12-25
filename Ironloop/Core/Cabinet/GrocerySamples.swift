import Foundation

/// A made-up receipt for UI tests: things that are tracked, on the list, new and not worth keeping.
enum GrocerySamples {
    static let lines = ["SAMPLE FRESH MART", "", "TOOR DAL 1KG         2", "AMUL TDY MILK 500ML  4", "EGGS TRAY 30S        1", "COLGATE MAXFR 150G   1",
                        "SURF XL MATIC 1KG    1", "DURACELL AA 4PK      1", "AASHRVD ATTA 5KG     1", "GHEE GOWRDHN 500ML   1", "HALDIRAM BHUJIA      1", "BANANA LOOSE     0.9KG"]

    static let read = GroceryRead(items: [
        .init(name: "Toor dal", what: "toor dal", printed: "TOOR DAL 1KG", count: 2, size: "1 kg", unit: "packet", kind: "staple", stock: "Toor dal", listed: ""),
        .init(name: "Amul toned milk", what: "toned milk", printed: "AMUL TDY MILK 500ML", count: 4, size: "500 ml", unit: "packet", kind: "fresh", stock: "", listed: "Buy Milk"),
        .init(name: "Eggs", what: "eggs", printed: "EGGS TRAY 30S", count: 1, pieces: 30, unit: "tray", kind: "fresh", stock: "", listed: "Buy Eggs"),
        .init(name: "Colgate MaxFresh toothpaste", what: "toothpaste", printed: "COLGATE MAXFR 150G", count: 1, size: "150 g", unit: "tube", kind: "household",
              category: "Toiletries", stock: "Toothpaste", listed: ""),
        .init(name: "Surf Excel Matic detergent", what: "detergent", printed: "SURF XL MATIC 1KG", count: 1, size: "1 kg", unit: "packet", kind: "household",
              category: "Laundry", stock: "Detergent", listed: ""),
        .init(name: "Duracell AA batteries", what: "AA batteries", printed: "DURACELL AA 4PK", count: 1, pieces: 4, unit: "packet", kind: "household",
              category: "Batteries & bulbs", stock: "AA batteries", listed: ""),
        .init(name: "Aashirvaad atta", what: "atta", printed: "AASHRVD ATTA 5KG", count: 1, size: "5 kg", unit: "bag", kind: "staple", stock: "", listed: ""),
        .init(name: "Gowardhan ghee", what: "ghee", printed: "GHEE GOWRDHN 500ML", count: 1, size: "500 ml", unit: "jar", kind: "staple", stock: "", listed: ""),
        .init(name: "Haldiram's bhujia", what: "bhujia", printed: "HALDIRAM BHUJIA", count: 1, unit: "packet", kind: "snack", stock: "", listed: ""),
        .init(name: "Bananas", what: "banana", printed: "BANANA LOOSE", count: 1, size: "0.9 kg", kind: "fresh", stock: "", listed: ""),
    ], unreadable: false)
}
