import Foundation

/// One weekly issue, as the server lists it.
struct MagazineIssue: Codable, Identifiable, Equatable {
    /// The Sunday it came out, "2027-01-03".
    var id: String
    var number: Int
    var title: String
    var deck: String
    var inside: String
    /// The cover's colour and the writing on it, "#10241e".
    var color: String
    var ink: String
    var minutes: Int
    /// When this version of the page was made: a mended issue is fetched again.
    var made: Int
    var read: Bool
    var place: String?

    var started: Bool { !(place ?? "").isEmpty }

    var day: Date? {
        let p = id.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12))
    }
}

/// How far an issue was read.
struct MagazinePlace: Codable, Equatable {
    var place: String
    var read: Bool
}

enum MagazineShelf {
    /// The server's list, with what this device read since it last got through.
    static func merge(_ server: [MagazineIssue], waiting: [String: MagazinePlace]) -> [MagazineIssue] {
        server.map { issue in
            guard let w = waiting[issue.id] else { return issue }
            var i = issue
            i.place = w.place
            i.read = i.read || w.read
            return i
        }
        .sorted { $0.id > $1.id }
    }

    /// Home's one line.
    static func status(_ issues: [MagazineIssue], now: Date) -> String {
        guard let latest = issues.max(by: { $0.id < $1.id }) else { return "A new issue every Sunday" }
        if latest.started { return "Carry on with No. \(latest.number)" }
        if !latest.read { return "New: \(latest.title)" }
        return Calendar.current.component(.weekday, from: now) == 1 ? "Read. Next one in a week" : "Next issue on Sunday"
    }

    /// Red, green and blue of "#10241e", each 0 to 1.
    static func rgb(_ hex: String) -> (Double, Double, Double)? {
        let h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard h.count == 6, let n = Int(h, radix: 16) else { return nil }
        return (Double(n >> 16 & 255) / 255, Double(n >> 8 & 255) / 255, Double(n & 255) / 255)
    }

    /// Nothing in an issue may be fetched from outside, also not by a mistake in it.
    static func sealed(_ html: String) -> String {
        let rule = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src data:; font-src data:; style-src 'unsafe-inline'\">"
        guard let head = html.range(of: "<head>", options: .caseInsensitive) else { return rule + html }
        return html.replacingCharacters(in: head, with: "<head>" + rule)
    }
}
