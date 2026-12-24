import Foundation
import SwiftData

/// One lab report: when the sample was taken, which lab, and the scanned pages.
@Model
final class LabReport {
    var id: UUID = UUID()
    var date: Date = Date()
    var lab: String = ""
    var createdAt: Date = Date()
    /// What is written about the results: findings, impression, comments.
    var remarks: String = ""
    /// JPEG pages, binary-plist encoded so they live in the database (and so in the backup).
    // Page photos are large: stored beside the database and sent to iCloud as a file.
    @Attribute(.externalStorage) var pagesData: Data = Data()

    init(date: Date, lab: String) {
        self.date = date
        self.lab = lab
    }

    var pages: [Data] {
        get { (try? PropertyListDecoder().decode([Data].self, from: pagesData)) ?? [] }
        set { pagesData = (try? PropertyListEncoder().encode(newValue)) ?? Data() }
    }
}

/// One test result from a report. `key` matches the same test across labs.
@Model
final class LabResult {
    var id: UUID = UUID()
    var reportID: UUID = UUID()
    var date: Date = Date()
    var key: String = ""
    var name: String = ""
    var value: Double?
    var text: String = ""
    var unit: String = ""
    var low: Double?
    var high: Double?
    var flagRaw: String = ""
    var section: String = ""

    init(reportID: UUID, date: Date, key: String, name: String) {
        self.reportID = reportID
        self.date = date
        self.key = key
        self.name = name
    }

    var flag: LabFlag { LabLogic.flag(value: value, low: low, high: high, printed: flagRaw) }
}

/// A reading from a scale, BP monitor, glucose meter and the like.
@Model
final class BodyReading {
    var id: UUID = UUID()
    var date: Date = Date()
    var kindRaw: String = BodyKind.weight.rawValue
    var value: Double = 0
    /// Diastolic, for blood pressure.
    var value2: Double?
    var note: String = ""

    init(kind: BodyKind, value: Double, value2: Double? = nil, date: Date = .now) {
        self.kindRaw = kind.rawValue
        self.value = value
        self.value2 = value2
        self.date = date
    }

    var kind: BodyKind { BodyKind(rawValue: kindRaw) ?? .weight }
}
