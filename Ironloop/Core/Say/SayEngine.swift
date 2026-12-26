import Foundation
import Network
import Observation
import SwiftData
import UIKit
import UserNotifications

/// "Say it once": one sentence in, everything in it logged. Typed, dictated or through Siri, it all
/// comes here, and it carries on when the app is left. What was said is on file before it is sent, so
/// nothing is lost offline or when iOS closes the app.
@MainActor
@Observable
final class SayEngine {
    static let shared = SayEngine()

    nonisolated static var isTesting: Bool { ProcessInfo.processInfo.arguments.contains("-uiTesting") }
    /// Without a server Capture files notes by its own rules, as it always did.
    static var isOn: Bool { ServerConfig.isConfigured || isTesting }
    /// Longer than this is something to keep, not something to log.
    static let longest = 1500

    private(set) var sayings: [Saying] = []
    /// The list the last plain note went to, for the hint under the cards.
    var filedIn: String?
    /// Counts what gets logged, for the haptic.
    private(set) var logged = 0

    @ObservationIgnored private let store = SayStore.standard()
    @ObservationIgnored private var running: [UUID: Task<Void, Never>] = [:]
    /// Siri is still waiting to say these out loud, so no notification repeats them.
    @ObservationIgnored private var withSiri: Set<UUID> = []
    /// What became an ordinary note while Siri was waiting, by sentence: she answers as she always did.
    @ObservationIgnored private var plain: [UUID: UUID] = [:]
    @ObservationIgnored private var recovered = false
    @ObservationIgnored private var sending = false
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private let network = NWPathMonitor()

    private var context: ModelContext { WidgetSync.context }

    private init() {
        guard !Self.isTesting else { return }
        sayings = store.load()
        network.pathUpdateHandler = { path in
            guard path.status == .satisfied else { return }
            MainActor.assumeIsolated { SayEngine.shared.soon(after: 1) }
        }
        network.start(queue: .main)
    }

    // MARK: Sending

    enum Sent {
        case reading(UUID)
        case note(CaptureItem)
        /// "Cancel that", and what came of it.
        case answered(String)
    }

    /// Never call it with a card number in it: `CaptureRules.looksLikeCardNumber` comes first.
    func send(_ text: String, siri: Bool = false) -> Sent {
        recover()
        travelled()
        if SayShelf.isCancel(text), let reply = cancelLast() { return .answered(reply) }
        guard Self.isOn, text.count <= Self.longest else {
            return .note(note(text, said: .now, promised: siri))
        }
        let s = Saying(text: text, at: .now)
        sayings.append(s)
        save()
        if siri { withSiri.insert(s.id) }
        start(s.id)
        return .reading(s.id)
    }

    /// Everything not read yet, oldest first. Runs when the app comes forward, when the network does,
    /// and on background refresh.
    func sendWaiting() async {
        check()
        guard !sending else { return }
        sending = true
        defer { sending = false }
        var busy = 0
        for s in sayings.filter({ $0.phase != .done }).sorted(by: { $0.at < $1.at }) where running[s.id] == nil {
            guard saying(s.id)?.phase != .done, saying(s.id) != nil else { continue }
            start(s.id)
            await running[s.id]?.value
            guard let after = saying(s.id), after.phase == .waiting else { continue }
            // Out of reach: the others are too. One slow answer doesn't hold up the rest.
            guard after.busy == true else { return }
            busy += 1
            if busy == 2 { return }
        }
    }

    private func soon(after seconds: Double) {
        guard sayings.contains(where: { $0.phase != .done }) else { return }
        retry?.cancel()
        retry = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            await sendWaiting()
        }
    }

    private func start(_ id: UUID) {
        guard running[id] == nil else { return }
        // It clears itself as its last step; see `CaptureSorter.run`.
        running[id] = Task {
            await ask(id)
            running[id] = nil
        }
    }

    private func ask(_ id: UUID) async {
        guard let s = saying(id), s.phase != .done else { return }
        change(id) { $0.phase = .reading }
        let hold = BackgroundHold("Say it once")
        defer { hold.end() }
        do {
            let read = try await ServerAPI.say(s.text, said: s.at, names: SaySource.names(context), answerID: s.answerID) { answer in
                SayEngine.shared.change(id) { $0.answerID = answer }
            }
            finish(id, read)
        } catch let failure as ServerAPI.Failure {
            switch failure {
            case .unreachable, .busy:
                change(id) { $0.phase = .waiting; $0.answerID = nil; $0.busy = failure == .busy }
                // Busy passes; coming back online is noticed by itself.
                if failure == .busy, UIApplication.shared.applicationState == .active { soon(after: 30) }
            case .oddAnswer, .pageUnreadable:
                keepAsNote(id, because: "Couldn't be read just now")
            case .notConfigured, .badToken, .notThere:
                // No assistant, or an older server: a plain note, as before.
                let item = note(s.text, said: s.at, promised: withSiri.contains(id))
                if withSiri.contains(id) { plain[id] = item.id } else { filedIn = item.bucketRaw }
                sayings.removeAll { $0.id == id }
                save()
            }
        } catch {
            // Cancelled: by you, and then it's gone from here; otherwise it waits.
            change(id) { $0.phase = .waiting; $0.answerID = nil }
        }
    }

    /// The answer came while the app was closed, and iOS woke it up with it.
    func arrived(id: String, data: Data) {
        recover()
        guard let s = sayings.first(where: { $0.answerID == id }), running[s.id] == nil,
              let read: SayRead = try? ServerAPI.decodeResponse(data: data, statusCode: 200) else { return }
        finish(s.id, read)
    }

    private func finish(_ id: UUID, _ read: SayRead) {
        // One answer is acted on once, however often it arrives.
        guard var s = saying(id), s.phase != .done else { return }
        let now = Date()
        let rows = SayPlan.rows(read, SaySource.facts(s, context: context, now: now))
        let note = s.noteID
        s.rows = rows.map { r in
            var r = r
            if r.state == .sure, let action = r.action { r.before = SayDoer.count(for: action, context: context) }
            return r
        }
        s.late = SayPlan.isLate(said: s.at, now: now)
        s.phase = .done
        s.doneAt = now
        s.zone = DayZone.current
        s.answerID = nil
        s.noteID = nil
        s.busy = nil
        // On file first, see `SayRow.State.sure`.
        change(id) { $0 = s }
        settle(id, tapped: false)
        // It was kept as a note until now.
        if let note, !rows.isEmpty { _ = SayDoer.undo(.item(note), context: context) }
        // Now, not after the save debounce: the app may be asleep again by then.
        WidgetSync.refresh()
        if !withSiri.contains(id) { SayNotifier.ask(saying(id)?.rows ?? []) }
    }

    // MARK: The card

    /// Writes every row that is certain. They are on file by now.
    private func settle(_ card: UUID, tapped: Bool, again: Bool = false) {
        guard var s = saying(card) else { return }
        for i in s.rows.indices where s.rows[i].state == .sure {
            let beside = s.rows.compactMap(\.ref)
            write(&s.rows[i], said: s.at, tapped: tapped, again: again, beside: beside)
        }
        change(card) { $0.rows = s.rows }
    }

    private func write(_ row: inout SayRow, said: Date, tapped: Bool, again: Bool, beside: [SayRef]) {
        guard let action = row.action else { return row.state = .failed }
        switch SayDoer.perform(action, said: said, tapped: tapped, id: row.record ?? row.id, before: again ? row.before : nil, again: again, undone: row.undone, beside: beside, context: context) {
        case .done(let ref):
            row.ref = ref
            row.state = .logged
            logged += 1
        case .already(let why):
            row.state = .nothing
            row.detail = why
        case .failed:
            row.state = .failed
            row.detail = "Couldn't be saved. Try it in its own section."
        }
        row.before = nil
    }

    /// iOS closed the app in the middle of writing: the rest of the card is written now, and what was
    /// written already is recognised.
    private func recover() {
        guard !recovered else { return }
        recovered = true
        for s in sayings where s.rows.contains(where: { $0.state == .sure }) { settle(s.id, tapped: false, again: true) }
    }

    /// The doses on a card from before you changed time zone are still those.
    private func travelled() {
        for s in sayings { change(s.id) { $0 = $0.here() } }
    }

    private func onRow(_ card: UUID, _ row: UUID, _ work: (inout SayRow, Saying) -> Void) {
        guard let s = saying(card), let i = s.rows.firstIndex(where: { $0.id == row }) else { return }
        var changed = s.rows[i]
        work(&changed, s)
        change(card) { $0.rows[i] = changed }
        WidgetSync.refresh()
    }

    func choose(_ choice: SayRow.Choice, row: UUID, in card: UUID) {
        guard let s = saying(card), let i = s.rows.firstIndex(where: { $0.id == row }), s.rows[i].state == .asking else { return }
        let answered = s.rows[i].answered(choice).map { r in
            var r = r
            if r.state == .sure, let action = r.action { r.before = SayDoer.count(for: action, context: context) }
            return r
        }
        change(card) { $0.rows.replaceSubrange(i...i, with: answered) }
        settle(card, tapped: true)
        WidgetSync.refresh()
    }

    /// "Don't log".
    func leave(_ row: UUID, in card: UUID) {
        onRow(card, row) { r, _ in
            guard r.state == .asking else { return }
            r.state = .left
            r.detail = "Not logged"
        }
    }

    func undo(_ row: UUID, in card: UUID) {
        onRow(card, row) { r, _ in takeBack(&r) }
    }

    private func takeBack(_ r: inout SayRow) {
        guard r.state == .logged, let ref = r.ref else { return }
        let undone = SayDoer.undo(ref, context: context)
        r.ref = nil
        r.state = .undone
        r.undone = undone ? .now : nil
    }

    func putBack(_ row: UUID, in card: UUID) {
        onRow(card, row) { r, _ in
            guard r.state == .undone, let action = r.action else { return }
            // A record of its own: the undone one may still be on its way out on the other device.
            r.record = UUID()
            r.before = SayDoer.count(for: action, context: context)
            r.state = .sure
        }
        settle(card, tapped: true)
        WidgetSync.refresh()
    }

    /// Something old, and all of it is right.
    func logAll(_ card: UUID) {
        for r in saying(card)?.rows ?? [] where r.isHeldBack { choose(r.choices[0], row: r.id, in: card) }
    }

    func replaceRef(_ row: UUID, in card: UUID, with ref: SayRef, detail: String) {
        onRow(card, row) { r, _ in
            r.ref = ref
            r.detail = detail
        }
    }

    /// Deleted in its own form, or undone in its own module: the card doesn't go on saying it's logged.
    func check() {
        recover()
        travelled()
        for s in sayings {
            for r in s.rows where r.state == .logged && r.ref.map({ !SayDoer.stands($0, context: context) }) == true {
                onRow(s.id, r.id) { r, _ in
                    r.ref = nil
                    r.state = .undone
                    r.undone = nil
                }
            }
        }
    }

    /// Puts the card away. What is logged stays logged; one still being read is called off.
    func close(_ card: UUID) {
        sayings.removeAll { $0.id == card }
        save()
        running[card]?.cancel()
    }

    /// For one that waits, or that couldn't be read. Nothing said is lost.
    func keepAsNote(_ card: UUID, because why: String? = nil) {
        guard let s = saying(card), s.phase != .done else { return }
        // Tried once more, and it's a note already.
        let item = s.noteID.flatMap { SayDoer.item($0, context) } ?? note(s.text, said: s.at, promised: withSiri.contains(card))
        guard let why else {
            filedIn = item.bucketRaw
            return close(card)
        }
        let list = ((try? context.fetch(FetchDescriptor<CaptureList>())) ?? []).first { $0.key == item.bucketRaw }?.name ?? "Inbox"
        var row = SayRow(area: "lists", title: item.text, detail: "\(why), so it's a note in \(list)", state: .logged)
        row.ref = .item(item.id)
        change(card) {
            $0.phase = .done
            $0.doneAt = .now
            $0.answerID = nil
            $0.noteID = item.id
            $0.rows = [row]
        }
        // Coming forward again may bring a better list, as for any note.
        CaptureNotifier.reschedule(context: context)
    }

    /// Reads a note again that couldn't be read before. It stays a note until that works.
    func tryAgain(_ card: UUID) {
        guard let s = saying(card), s.noteID != nil else { return }
        change(card) {
            $0.phase = .reading
            $0.rows = []
        }
        start(card)
    }

    private func note(_ text: String, said: Date, promised: Bool) -> CaptureItem {
        let item = CaptureFiling.file(text, said: said, promised: promised, context: context)
        CaptureNotifier.reschedule(context: context)
        Task { await CaptureSorter.run(context: context) }
        return item
    }

    // MARK: "Cancel that"

    /// Nil when there is nothing recent to take back; then it is a sentence like any other.
    private func cancelLast() -> String? {
        guard let s = SayShelf.cancelled(sayings) else { return nil }
        guard s.phase == .done else {
            close(s.id)
            return "Cancelled. Nothing was logged."
        }
        let names = s.rows.filter { $0.state == .logged }.map(\.title)
        for r in s.rows {
            undo(r.id, in: s.id)
            leave(r.id, in: s.id)
        }
        return names.isEmpty ? "Cancelled. Nothing was logged." : "Undone: \(names.joined(separator: ", "))."
    }

    // MARK: Siri

    /// Comes back once the sentence is settled one way or the other.
    func settled(_ id: UUID) async { await running[id]?.value }

    /// The plain note it became, without an assistant to read it.
    func plainNote(_ id: UUID) -> CaptureItem? {
        plain.removeValue(forKey: id).flatMap { SayDoer.item($0, context) }
    }

    /// What Siri answers, and from then on the card speaks for itself.
    func spoken(_ id: UUID) -> String {
        withSiri.remove(id)
        guard let s = saying(id) else { return "Kept as a note in Capture." }
        switch s.phase {
        case .reading: return "Got it. Ironloop is still working it out, look under Capture."
        case .waiting: return "Ironloop can't reach your server, so nothing is logged yet. It's kept, and sent when you're back online."
        case .done:
            if s.noteID != nil { return "I couldn't read that just now, so it's kept as a note." }
            let reminds = s.rows.contains { if case .note(_, _, .some)? = $0.action { return $0.state == .logged } else { return false } }
            let elsewhere = reminds && !DeviceSettings.remindersHere
                ? (CloudSync.isAvailable ? " Reminders come from your other device." : " Reminders are off on this device.") : ""
            return SayShelf.spoken(s.rows) + elsewhere
        }
    }

    // MARK: On file

    func saying(_ id: UUID) -> Saying? { sayings.first { $0.id == id } }

    private func change(_ id: UUID, _ work: (inout Saying) -> Void) {
        guard let i = sayings.firstIndex(where: { $0.id == id }) else { return }
        var s = sayings[i]
        work(&s)
        guard s != sayings[i] else { return }
        sayings[i] = s
        save()
    }

    private func save() {
        guard !Self.isTesting else { return }
        let kept = SayShelf.kept(sayings)
        if kept.count != sayings.count { sayings = kept }
        store.save(kept)
    }
}

/// The one notification of "Say it once": something you said isn't logged, because only you know which
/// one it is. Never for what went well.
@MainActor
enum SayNotifier {
    static let id = "say-question"

    static func ask(_ rows: [SayRow]) {
        guard !SayEngine.isTesting, UIApplication.shared.applicationState != .active, let notice = SayShelf.notice(rows) else { return }
        let hold = BackgroundHold("Say it once")
        Task {
            defer { hold.end() }
            let center = UNUserNotificationCenter.current()
            guard await center.notificationSettings().authorizationStatus == .authorized else { return }
            let c = UNMutableNotificationContent()
            c.title = notice.title
            c.body = notice.body
            c.sound = .default
            // Opens Capture when tapped.
            c.threadIdentifier = "capture"
            try? await center.add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
        }
    }

    static func clear() {
        guard !SayEngine.isTesting else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
    }
}
