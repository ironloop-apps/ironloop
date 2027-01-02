import Foundation

/// The followed subjects, kept here as they were last seen so that they open without a connection.
@MainActor
final class FollowStore: ObservableObject {
    static let shared = FollowStore()

    @Published private(set) var subjects: [FollowedSubject] = []
    @Published private(set) var problem: String?
    @Published private(set) var loading = false

    private struct Kept: Codable {
        var subjects: [FollowedSubject] = []
        /// Up to where each was read, until the server knows.
        var read: [String: String] = [:]
        var fetched: Date?
    }

    private var kept = Kept()
    /// A change made here makes every list asked for before it out of date.
    private var change = 0
    private var running: Task<Void, Never>?
    private let file = URL.applicationSupportDirectory.appending(path: "follow.json")
    private let testing = ProcessInfo.processInfo.arguments.contains("-uiTesting")

    private init() {
        if testing {
            subjects = FollowLogic.sorted(FollowSample.subjects)
        } else if let raw = try? Data(contentsOf: file), let k = try? JSONDecoder().decode(Kept.self, from: raw) {
            kept = k
            show()
        }
    }

    private func show() { subjects = FollowLogic.sorted(FollowLogic.merge(kept.subjects, read: kept.read)) }

    private func save() {
        guard !testing, let raw = try? JSONEncoder().encode(kept) else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? raw.write(to: file, options: .atomic)
    }

    /// Something is being looked into right now: worth asking again soon.
    var busy: Bool { subjects.contains { $0.checking || $0.starting } }

    func refreshIfOld() async {
        guard Date.now.timeIntervalSince(kept.fetched ?? .distantPast) > 20 * 60 else {
            // Read without a connection: told as soon as there is one.
            if !kept.read.isEmpty, !testing { await send() }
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
            var asked = change, list = try await ServerAPI.followed()
            if asked != change {
                asked = change
                list = try await ServerAPI.followed()
                guard asked == change else { return }
            }
            kept.subjects = list
            kept.fetched = .now
            problem = nil
            show()
            save()
        } catch {
            problem = error.localizedDescription
        }
    }

    private func send() async {
        for (id, at) in kept.read {
            do { try await ServerAPI.followRead(id, upTo: at) } catch ServerAPI.Failure.notThere {} catch { return }
            change += 1
            if let n = kept.subjects.firstIndex(where: { $0.id == id }) { kept.subjects[n].read = at }
            if kept.read[id] == at { kept.read[id] = nil }
            save()
        }
    }

    func markRead(_ id: String) {
        guard let s = subjects.first(where: { $0.id == id }), let newest = s.fresh.first?.at else { return }
        if testing {
            if let n = subjects.firstIndex(where: { $0.id == id }) { subjects[n].read = newest }
            return
        }
        kept.read[id] = newest
        show()
        save()
        Task { await send() }
    }

    func add(_ name: String) async throws {
        if testing {
            subjects.append(FollowedSubject(id: "new", name: name, added: "2027-01-02T08:00:00Z", checking: true))
            return
        }
        // The server says so too, but not in words the app hears.
        if subjects.count >= 8, !subjects.contains(where: { $0.name.lowercased() == name.lowercased() }) { throw TooMany() }
        let new = try await ServerAPI.follow(name)
        change += 1
        if !kept.subjects.contains(where: { $0.id == new.id }) { kept.subjects.append(new) }
        show()
        save()
    }

    struct TooMany: LocalizedError {
        var errorDescription: String? { "You follow 8 subjects already. Stop one of them first." }
    }

    func remove(_ id: String) async throws {
        if !testing {
            do { try await ServerAPI.unfollow(id) } catch ServerAPI.Failure.notThere {}
        }
        change += 1
        kept.subjects.removeAll { $0.id == id }
        kept.read[id] = nil
        subjects.removeAll { $0.id == id }
        save()
    }
}

/// Made-up subjects for the tests' pictures.
enum FollowSample {
    private static func line(_ text: String, _ when: String?, _ quote: String, _ page: String = "The Harbour Gazette") -> FollowedSubject.Line {
        .init(text: text, when: when, quote: quote, source: .init(title: page, url: "https://www.example.com/harbour", published: "2027-01-01T00:00:00Z"))
    }

    static let subjects: [FollowedSubject] = [
        FollowedSubject(id: "ferry", name: "The night ferry to the islands", added: "2026-12-01T08:00:00Z", checked: "2027-01-02T01:30:00.123456789Z", read: "2026-12-20T08:00:00Z", checking: false,
                        gist: "The old ferry stopped in October. A smaller one is meant to sail from March, but it has no licence for the night yet.",
                        updates: [
                            .init(at: "2027-01-02T01:30:00.123456789Z", lines: [line("The new ship passed its sea trial.", "30 December", "The vessel completed its trial on Wednesday without a fault."),
                                                                                 line("Tickets go on sale on 1 February, at 1,450 a berth.", nil, "Berths will be sold from 1 February at 1,450 each.", "Island Ferries")]),
                            .init(at: "2026-12-18T01:30:00Z", lines: [line("The islands' council voted for the night sailing.", "17 December", "The council approved the night service by nine votes to two.")]),
                        ],
                        story: [line("The old ferry was taken out of service for rust in its hull.", "October 2026", "Inspectors found corrosion along the hull and withdrew the ship at once."),
                                line("Since then only a day boat sails, twice a week.", "November 2026", "A day boat now makes the crossing on Tuesdays and Saturdays.")],
                        disputed: [line("How many berths there will be: the company says 120, the council 96.", nil, "The council puts the number of berths at 96.")],
                        watch: [line("The licence for night sailing is decided.", "by 20 January", "A decision on the night licence is due by 20 January.")]),
        FollowedSubject(id: "clock", name: "The town hall clock", added: "2026-12-10T08:00:00Z", checked: "2027-01-02T01:40:00Z", read: "2027-01-01T08:00:00Z", checking: false,
                        gist: "The clock is being repaired and is expected back in spring.", updates: [.init(at: "2026-12-28T01:30:00Z", lines: [line("The hands were taken down.", nil, "Workers took the hands down on Monday.")])],
                        story: [line("It stopped in a storm.", "June 2026", "The clock stopped at 4.10 during the storm.")], disputed: [], watch: []),
    ]
}
