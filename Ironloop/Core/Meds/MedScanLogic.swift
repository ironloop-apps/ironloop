import Foundation

/// Turns what Claude read off a medicine pack into form values.
enum MedScanLogic {
    /// Packs print an expiry month; the medicine is good until the end of that month.
    static func expiryDate(_ yyyyMM: String?, calendar: Calendar = .current) -> Date? {
        guard let parts = yyyyMM?.split(separator: "-"), parts.count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), (2000...2100).contains(y), (1...12).contains(m),
              let first = calendar.date(from: DateComponents(year: y, month: m, day: 1)),
              let next = calendar.date(byAdding: .month, value: 1, to: first),
              let last = calendar.date(byAdding: .day, value: -1, to: next) else { return nil }
        return last
    }

    /// Useful extra details for the notes field, one per line.
    static func notes(_ s: ServerAPI.MedScan) -> String {
        var lines: [String] = []
        if !s.generic.isEmpty, s.generic.caseInsensitiveCompare(s.name) != .orderedSame { lines.append(s.generic) }
        if s.prescription_only { lines.append("Prescription only") }
        if !s.manufacturer.isEmpty { lines.append("By \(s.manufacturer)") }
        if !s.batch.isEmpty { lines.append("Batch \(s.batch)") }
        lines += s.warnings.filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }

    /// Adds scanned notes to whatever is already typed, without repeating lines.
    static func merge(existing: String, scanned: String) -> String {
        let have = Set(existing.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        let new = scanned.split(separator: "\n").map(String.init).filter { !have.contains($0.lowercased()) }
        return ([existing.trimmingCharacters(in: .whitespacesAndNewlines)] + new).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    static func form(_ raw: String) -> MedForm {
        MedForm(rawValue: raw) ?? .other
    }

    /// Shrinks a photo so the label stays readable but the upload is small.
    static let maxPhotoSide: CGFloat = 1600

    /// True on an iPad when the window is in Split View, Slide Over, or narrower than the screen.
    static func isPadMultitasking(isPad: Bool, isCompactWidth: Bool, windowWidth: Double?, screenWidth: Double?) -> Bool {
        guard isPad else { return false }
        if isCompactWidth { return true }
        if let w = windowWidth, let s = screenWidth, abs(w - s) > 1 { return true }
        return false
    }

    /// Avoids opening the camera automatically in iPad multitasking where the camera is often unavailable.
    static func shouldAutoOpenCamera(
        cameraAvailable: Bool,
        hasPhotos: Bool,
        isPad: Bool,
        isCompactWidth: Bool,
        windowWidth: Double?,
        screenWidth: Double?
    ) -> Bool {
        guard cameraAvailable, !hasPhotos else { return false }
        return !isPadMultitasking(isPad: isPad, isCompactWidth: isCompactWidth, windowWidth: windowWidth, screenWidth: screenWidth)
    }
}
