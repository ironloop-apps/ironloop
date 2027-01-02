import Foundation

/// The issues on this device. Pages are kept here, so reading needs no connection; how far each was
/// read goes to the server, which hands it to the other device.
@MainActor
final class MagazineStore: ObservableObject {
    static let shared = MagazineStore()

    @Published private(set) var issues: [MagazineIssue] = []
    @Published private(set) var problem: String?
    @Published private(set) var loading = false

    private struct Kept: Codable {
        var issues: [MagazineIssue] = []
        var waiting: [String: MagazinePlace] = [:]
        /// Which version of each page is here.
        var pages: [String: Int] = [:]
        var fetched: Date?
    }

    private var kept = Kept()
    /// A place the server was told of makes every list asked for before it out of date.
    private var told = 0
    private var running: Task<Void, Never>?
    private let folder: URL
    private let testing = ProcessInfo.processInfo.arguments.contains("-uiTesting")

    private init() {
        var dir = URL.applicationSupportDirectory.appending(path: "Magazine", directoryHint: .isDirectory)
        folder = dir
        if testing {
            issues = MagazineSample.issues
            return
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // The server has them all: no need to fill the device's backup.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        if let raw = try? Data(contentsOf: index), let k = try? JSONDecoder().decode(Kept.self, from: raw) {
            kept = k
            issues = MagazineShelf.merge(k.issues, waiting: k.waiting)
        }
    }

    private var index: URL { folder.appending(path: "index.json") }
    private func file(_ id: String) -> URL { folder.appending(path: id + ".html") }

    private func save() {
        guard let raw = try? JSONEncoder().encode(kept) else { return }
        try? raw.write(to: index, options: .atomic)
    }

    func refreshIfOld() async {
        guard Date.now.timeIntervalSince(kept.fetched ?? .distantPast) > 30 * 60 else {
            // Read without a connection: told as soon as there is one.
            if !kept.waiting.isEmpty { await send() }
            return
        }
        await refresh()
    }

    /// It goes on when the page that asked is left, and whoever asks meanwhile waits for the same answer.
    func refresh() async {
        if let running { return await running.value }
        let task = Task { await load() }
        running = task
        await task.value
        running = nil
    }

    private func load() async {
        guard !testing else { return }
        loading = true
        defer { loading = false }
        await send()
        do {
            var asked = told, list = try await ServerAPI.magazine()
            if asked != told {
                asked = told
                list = try await ServerAPI.magazine()
                guard asked == told else { return }
            }
            kept.issues = list
            kept.fetched = .now
            issues = MagazineShelf.merge(list, waiting: kept.waiting)
            save()
            problem = nil
        } catch {
            problem = error.localizedDescription
            return
        }
        // The newest first: that is the one to be read on the train.
        for issue in issues where !has(issue) {
            guard (try? await fetch(issue)) != nil else { break }
        }
    }

    private func has(_ i: MagazineIssue) -> Bool {
        kept.pages[i.id] == i.made && FileManager.default.fileExists(atPath: file(i.id).path)
    }

    private func fetch(_ i: MagazineIssue) async throws {
        let page = try await ServerAPI.magazinePage(i.id)
        try page.write(to: file(i.id), options: .atomic)
        kept.pages[i.id] = i.made
        save()
    }

    /// The page, from here if it is here. An older version is better than none without a connection.
    func page(_ i: MagazineIssue) async throws -> String {
        if testing { return MagazineSample.page(i) }
        if !has(i) {
            do { try await fetch(i) } catch {
                guard FileManager.default.fileExists(atPath: file(i.id).path) else { throw error }
            }
        }
        return try String(contentsOf: file(i.id), encoding: .utf8)
    }

    func keep(_ id: String, place: String, read: Bool) {
        guard let at = issues.firstIndex(where: { $0.id == id }) else { return }
        let was = issues[at]
        guard (was.place ?? "") != place || read && !was.read else { return }
        issues[at].place = place
        issues[at].read = was.read || read
        kept.waiting[id] = MagazinePlace(place: place, read: issues[at].read)
        if !testing { save() }
    }

    /// Tells the server what was read. What doesn't get through waits for the next time.
    func send() async {
        guard !testing else { return }
        for (id, p) in kept.waiting {
            // An issue taken off the shelf must not hold up the others.
            do { try await ServerAPI.keepMagazine(id, p) } catch ServerAPI.Failure.notThere {} catch { return }
            told += 1
            // Read on meanwhile: that is still to be told.
            if kept.waiting[id] == p { kept.waiting[id] = nil }
            if let n = kept.issues.firstIndex(where: { $0.id == id }) {
                kept.issues[n].place = p.place
                kept.issues[n].read = p.read || kept.issues[n].read
            }
            save()
        }
    }
}

/// Made-up issues for the tests' pictures.
enum MagazineSample {
    static let issues: [MagazineIssue] = [
        issue("2027-01-17", 3, "The lighthouse that moved", "How a tower of 4,000 tonnes went for a walk", "A film for Friday, and lemon rice", "#0d1233", "#dfe4ff", nil, false),
        issue("2027-01-10", 2, "Why maps lie, and have to", "Every flat map gives something up", "The longest word in the world, and a walk by the lake", "#f4b41a", "#2b1700", "9:0.2", false),
        issue("2027-01-03", 1, "The first ticket", "Who bought it, and where it led", "A clock with one hand, and stuffed okra", "#10241e", "#eef3d2", nil, true),
    ]

    private static func issue(_ id: String, _ n: Int, _ title: String, _ deck: String, _ inside: String, _ color: String, _ ink: String, _ place: String?, _ read: Bool) -> MagazineIssue {
        MagazineIssue(id: id, number: n, title: title, deck: deck, inside: inside, color: color, ink: ink, minutes: 25, made: 1, read: read, place: place)
    }

    static func page(_ i: MagazineIssue) -> String {
        let text = (1...24).map { "<p>Paragraph \($0). The keeper climbed the stairs each evening, counted them, and wrote the number down, although it never changed.</p>" }.joined()
        return """
        <!DOCTYPE html><html><head><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><style>
        body{margin:0;background:\(i.color);color:\(i.ink);font:1.2rem/1.6 ui-serif,Georgia,serif}section{padding:4rem max(1.5rem,calc(50vw - 21rem))}
        .cover{min-height:100svh;box-sizing:border-box;display:flex;flex-direction:column;justify-content:space-between}h1{font-size:3.4rem;line-height:1.05}a{color:inherit}</style></head><body>
        <section class="cover"><p>Sunday · No. \(i.number)</p><h1>\(i.title)</h1><p>\(i.deck)</p></section><section><h2>\(i.title)</h2>\(text)</section>
        <section><h2>Sources</h2><p><a href="https://example.com/">Where this comes from</a></p><p>That’s the end.</p></section></body></html>
        """
    }
}
