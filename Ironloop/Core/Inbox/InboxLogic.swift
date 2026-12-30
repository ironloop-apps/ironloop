import Foundation

/// Kind of item waiting in the server's inbox.
enum InboxKind: String, Codable, Equatable, Hashable, Sendable {
    case recipe, due, note
}

/// One item fetched from `GET v1/inbox`.
struct InboxItem: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let kind: InboxKind
    let url: String
    let text: String
    let filename: String
    let size: Int
    let createdAt: Date?

    init(
        id: String,
        kind: InboxKind,
        url: String = "",
        text: String = "",
        filename: String = "",
        size: Int = 0,
        createdAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.url = url
        self.text = text
        self.filename = filename
        self.size = size
        self.createdAt = createdAt
    }

    var isLink: Bool { RecipeLogic.isLink(url) }

    var isPDF: Bool {
        filename.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasSuffix(".pdf")
    }
}

/// Pure, Foundation-only logic for the server inbox.
enum InboxLogic {
    static let maxFiledIDs = 200
    static let filedIDsKey = "inbox.filedNoteIDs"
    static let minimumRefreshInterval: TimeInterval = 20

    private struct Response: Decodable {
        let items: [RawItem]
    }

    private struct RawItem: Decodable {
        let id: String?
        let kind: String?
        let url: String?
        let text: String?
        let filename: String?
        let size: Int?
        let createdAt: String?
    }

    /// Decodes the `GET v1/inbox` payload, skipping unknown kinds from newer servers.
    static func decode(_ data: Data) -> [InboxItem]? {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        return response.items.compactMap { raw in
            guard let id = raw.id, !id.isEmpty,
                  let kindRaw = raw.kind, let kind = InboxKind(rawValue: kindRaw) else { return nil }
            return InboxItem(
                id: id,
                kind: kind,
                url: raw.url ?? "",
                text: raw.text ?? "",
                filename: raw.filename ?? "",
                size: raw.size ?? 0,
                createdAt: raw.createdAt.flatMap(date(from:))
            )
        }
    }

    /// Parses RFC 3339 timestamps with or without fractional seconds (including 9-digit nanoseconds).
    static func date(from string: String) -> Date? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var base = trimmed
        var subseconds: TimeInterval = 0
        if let tIndex = trimmed.firstIndex(where: { $0 == "T" || $0 == "t" }) {
            let afterT = trimmed[tIndex...]
            if let dotIndex = afterT.firstIndex(of: ".") {
                let fracStart = trimmed.index(after: dotIndex)
                let fracEnd = trimmed[fracStart...].firstIndex(where: { !$0.isNumber }) ?? trimmed.endIndex
                let fracDigits = trimmed[fracStart..<fracEnd]
                guard !fracDigits.isEmpty else { return nil }
                subseconds = Double("0." + fracDigits) ?? 0
                base = String(trimmed[..<dotIndex]) + String(trimmed[fracEnd...])
            }
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        guard let parsed = formatter.date(from: base) else { return nil }
        return parsed.addingTimeInterval(subseconds)
    }

    /// Combines a shared note's text and URL, appending the URL on a new line only if not already present.
    static func noteText(text: String, url: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return u }
        if u.isEmpty { return t }
        if t.contains(u) { return t }
        return "\(t)\n\(u)"
    }

    /// Appends `id` to the bounded list of filed note IDs, keeping the most recent `limit`.
    static func recordFiled(_ id: String, in existing: [String], limit: Int = maxFiledIDs) -> [String] {
        guard !id.isEmpty, limit > 0 else { return [] }
        var next = existing.filter { $0 != id }
        next.append(id)
        if next.count > limit {
            next.removeFirst(next.count - limit)
        }
        return next
    }

    static func hasFiled(_ id: String, defaults: UserDefaults = .standard) -> Bool {
        (defaults.stringArray(forKey: filedIDsKey) ?? []).contains(id)
    }

    static func markFiled(_ id: String, defaults: UserDefaults = .standard) {
        let current = defaults.stringArray(forKey: filedIDsKey) ?? []
        defaults.set(recordFiled(id, in: current), forKey: filedIDsKey)
    }

    /// What the server said when asked to remove an item.
    enum Removal { case removed, gone, unknown }
    enum Claim { case file, leave, later }

    static func removal(status: Int) -> Removal {
        switch status {
        case 200..<300: .removed
        case 404: .gone
        default: .unknown
        }
    }

    /// Whether this device files a note it asked the server to remove. One already gone was taken by
    /// another device, unless this one had asked before and never heard back: then it was most likely
    /// its own doing, and a note twice is better than a note lost.
    static func claim(_ removal: Removal, askedBefore: Bool) -> Claim {
        switch removal {
        case .removed: .file
        case .gone: askedBefore ? .file : .leave
        case .unknown: .later
        }
    }

    static let pendingKey = "inbox.pendingNotes"

    /// A note from the server's inbox, not filed yet. `tried`: the server was asked to remove it.
    struct PendingNote: Codable, Equatable {
        let id: String
        let text: String
        let said: Date
        var tried = false
    }

    static func pendingNotes(defaults: UserDefaults = .standard) -> [PendingNote] {
        guard let data = defaults.data(forKey: pendingKey) else { return [] }
        return (try? JSONDecoder().decode([PendingNote].self, from: data)) ?? []
    }

    static func keepPending(_ id: String, text: String, said: Date, defaults: UserDefaults = .standard) {
        var all = pendingNotes(defaults: defaults)
        guard !all.contains(where: { $0.id == id }) else { return }
        all.append(PendingNote(id: id, text: text, said: said))
        savePending(all, defaults)
    }

    static func markTried(_ id: String, defaults: UserDefaults = .standard) {
        var all = pendingNotes(defaults: defaults)
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        all[i].tried = true
        savePending(all, defaults)
    }

    static func dropPending(_ id: String, defaults: UserDefaults = .standard) {
        savePending(pendingNotes(defaults: defaults).filter { $0.id != id }, defaults)
    }

    private static func savePending(_ all: [PendingNote], _ defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(all), forKey: pendingKey)
    }

    /// Display title for a waiting inbox row: URL host without `www.`, filename, or a kind fallback.
    static func rowTitle(for item: InboxItem) -> String {
        let trimmedURL = item.url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedURL.isEmpty, let host = URL(string: trimmedURL)?.host, !host.isEmpty {
            if host.lowercased().hasPrefix("www."), host.count > 4 {
                return String(host.dropFirst(4))
            }
            return host
        }
        let file = item.filename.trimmingCharacters(in: .whitespacesAndNewlines)
        if !file.isEmpty {
            let name = URL(fileURLWithPath: file).lastPathComponent
            if !name.isEmpty, name != "/" { return name }
        }
        switch item.kind {
        case .recipe: return "Shared recipe"
        case .due: return "Shared bill"
        case .note: return "Shared note"
        }
    }

    /// What the row is, and what a tap does.
    static func rowSubtitle(for item: InboxItem) -> String {
        let what = item.kind == .recipe ? "Shared recipe" : "Shared bill"
        return rowTitle(for: item) == what ? "Tap to read it" : "\(what), tap to read it"
    }

    static func shouldRefresh(lastChecked: Date?, now: Date, force: Bool, minimumInterval: TimeInterval = minimumRefreshInterval) -> Bool {
        if force { return true }
        guard let lastChecked else { return true }
        return now.timeIntervalSince(lastChecked) >= minimumInterval
    }

    static func isPDF(contentType: String?, filename: String, data: Data) -> Bool {
        if let ct = contentType?.lowercased(), ct.contains("application/pdf") { return true }
        if filename.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasSuffix(".pdf") { return true }
        return data.starts(with: [0x25, 0x50, 0x44, 0x46])
    }
}
