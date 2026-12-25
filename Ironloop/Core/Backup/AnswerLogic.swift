import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What kind of AI call is waiting. Controls notification wording, deep-link target,
/// and whether a finished answer is restored after iOS terminates the app.
enum AnswerKind: String, Codable, Equatable, Sendable {
    case ask
    case mealPlan
    case mealPlanSlot
    case mealChoice
    case mealRead
    case mealRecipe
    case recipe
    case labReport
    case bodyReading
    case medicineScan
    case medCabinetScan
    case productScan
    case groceryScan
    case dueScan
    case gymAdvice
    case captureSort
    case say
    case weekWords

    /// "Say it once" speaks for itself, and only when it has to ask something: see `SayNotifier`.
    var shouldNotify: Bool { self != .captureSort && self != .say && self != .weekWords }

    var isRestorable: Bool { self == .ask || self == .mealPlan }

    /// Wanted even when the app was closed meanwhile and no screen waits for it.
    var isWantedLater: Bool { isRestorable || self == .say }

    var notificationBody: String {
        switch self {
        case .ask: "Ask Ironloop"
        case .mealPlan, .mealPlanSlot: "Meal plan"
        case .mealChoice: "Meal choice"
        case .mealRead: "Meal estimate"
        case .mealRecipe, .recipe: "Recipe"
        case .labReport: "Lab report"
        case .bodyReading: "Body reading"
        case .medicineScan, .medCabinetScan: "Medicine scan"
        case .productScan: "Product scan"
        case .groceryScan: "Your shopping, ready to put away"
        case .dueScan: "Due scan"
        case .gymAdvice: "Gym coach"
        case .captureSort, .say, .weekWords: ""
        }
    }

    /// Destination key placed in notification `userInfo["open"]`.
    var openTarget: String {
        switch self {
        case .ask: "ask"
        case .mealPlan, .mealPlanSlot, .mealChoice, .mealRead, .mealRecipe: "meals"
        case .recipe: "recipes"
        case .labReport: "health"
        case .bodyReading: "body"
        case .medicineScan: "meds"
        case .medCabinetScan: "medCabinet"
        case .productScan, .groceryScan: "homeCabinet"
        case .dueScan: "dues"
        case .gymAdvice: "gym"
        case .weekWords: "week"
        case .captureSort, .say: ""
        }
    }
}

/// Transport error categories relevant to answer polling, kept portable for Linux tests.
enum AnswerErrorKind: Equatable, Sendable {
    case networkConnectionLost
    case timedOut
    case notConnectedToInternet
    case cannotConnectToHost
    case cancelled
    case other

    init(code: URLError.Code) {
        switch code {
        case .networkConnectionLost: self = .networkConnectionLost
        case .timedOut: self = .timedOut
        case .notConnectedToInternet: self = .notConnectedToInternet
        case .cannotConnectToHost: self = .cannotConnectToHost
        case .cancelled: self = .cancelled
        default: self = .other
        }
    }

    init(error: Error) {
        if error is CancellationError {
            self = .cancelled
        } else if let urlError = error as? URLError {
            self.init(code: urlError.code)
        } else {
            self = .other
        }
    }

    var isRecoverableAfterSend: Bool {
        switch self {
        case .networkConnectionLost, .timedOut, .notConnectedToInternet, .cannotConnectToHost: true
        case .cancelled, .other: false
        }
    }
}

enum AnswerFailureReason: Equatable, Sendable {
    case cancelled
    case busy
    case unreachable
}

enum AnswerInitialDecision: Equatable, Sendable {
    case fetchByID
    case retrySameID(timeoutLeft: TimeInterval)
    case fail(AnswerFailureReason)
}

enum AnswerPollDecision: Equatable, Sendable {
    case done(statusCode: Int)
    case waitAgain(waitSeconds: Int)
    case retryPoll
    case retryPostSameID(timeoutLeft: TimeInterval)
    case fail(AnswerFailureReason)
}

enum AnswerPollErrorDecision: Equatable, Sendable {
    case retryPoll
    case fail(AnswerFailureReason)
}

/// What to do with a call's id when it ends without a delivered answer.
struct AnswerEndPlan: Equatable, Sendable {
    /// Keep the id so "Try again" asks the server for the same job instead of starting a new one.
    let keepForRetry: Bool
    let sendDelete: Bool
}

/// What a background result for a relaunched app (no call in memory) should do.
enum AnswerUnwaitedDecision: Equatable, Sendable {
    case carryOn
    case discard(sendDelete: Bool)
}

/// Pure decision logic for answer-id polling, background fetch, notification gating,
/// and 30-minute answer restoration.
enum AnswerLogic {
    /// Threshold after which a reopened screen probes with wait=0 before continuing long-polls.
    static let maxWaitDuration: TimeInterval = 240
    static let foregroundPollWaitSeconds = 25
    static let foregroundPollTimeout: TimeInterval = 40
    static let backgroundPollWaitSeconds = 50
    static let backgroundPollTimeout: TimeInterval = 70
    static let restoreWindow: TimeInterval = 30 * 60
    static let minimumRetryTimeLeft: TimeInterval = 10
    static let retryDelayNanoseconds: UInt64 = 500_000_000
    static let pollErrorDelayNanoseconds: UInt64 = 1_000_000_000
    static let notFoundRetryDelayNanoseconds: UInt64 = 3_000_000_000
    /// Pauses before each new GET after a 502/503/504 from the GET; one more 5xx after the last ends the call.
    static let transientRetryDelaysSeconds: [UInt64] = [1, 3, 9]
    /// 404s from the background GET while the POST is still open before it stops re-arming.
    static let maxNotFoundWhilePostOpen = 5

    /// What to do when the initial POST throws an error.
    static func initialDecision(
        error: AnswerErrorKind,
        requestWasSent: Bool,
        hasPhotos: Bool,
        elapsed: TimeInterval,
        postTimeout: TimeInterval
    ) -> AnswerInitialDecision {
        if error == .cancelled { return .fail(.cancelled) }
        if requestWasSent, error.isRecoverableAfterSend {
            // However long the app was away: the server keeps a finished answer for half an hour.
            if elapsed < restoreWindow {
                return .fetchByID
            }
            return .fail(error == .timedOut ? .busy : .unreachable)
        }
        switch error {
        case .timedOut:
            return .fail(.busy)
        case .networkConnectionLost:
            let left = postTimeout - elapsed
            if !hasPhotos, left > minimumRetryTimeLeft {
                return .retrySameID(timeoutLeft: left)
            }
            return .fail(.unreachable)
        case .notConnectedToInternet, .cannotConnectToHost, .other:
            return .fail(.unreachable)
        case .cancelled:
            return .fail(.cancelled)
        }
    }

    /// What to do with an HTTP response from `GET v1/answers/{id}?wait=N`.
    static func pollDecision(
        statusCode: Int,
        hasPhotos: Bool,
        initialError: AnswerErrorKind,
        hasRetriedPost: Bool,
        postOpen: Bool = false,
        notFoundCount: Int = 2,
        transientErrorsInARow: Int = 1,
        elapsed: TimeInterval,
        postTimeout: TimeInterval,
        inBackground: Bool
    ) -> AnswerPollDecision {
        switch statusCode {
        case 202:
            if elapsed < restoreWindow {
                return .waitAgain(waitSeconds: inBackground ? backgroundPollWaitSeconds : foregroundPollWaitSeconds)
            }
            return .fail(.busy)
        case 502, 503, 504:
            // The GET answers 202 from the moment the POST arrives, so a 5xx from it is the job's own
            // error (a finished job's 503 is replayed for two minutes): a few quick tries, then say so.
            if transientErrorsInARow <= transientRetryDelaysSeconds.count {
                return .retryPoll
            }
            return .fail(statusCode == 502 ? .unreachable : .busy)
        case 404:
            // While the initial POST is still open, 404 means the server hasn't registered the id yet.
            if postOpen { return .retryPoll }
            // Elsewhere require two 404s a few seconds apart before retrying or failing.
            if notFoundCount < 2 { return .retryPoll }
            if initialError == .timedOut { return .fail(.busy) }
            let left = postTimeout - elapsed
            if !hasPhotos, !hasRetriedPost, left > minimumRetryTimeLeft {
                return .retryPostSameID(timeoutLeft: left)
            }
            return .fail(.unreachable)
        case 405:
            // Older server without `/v1/answers/{id}`: keep previous behaviour.
            if postOpen { return .retryPoll }
            if initialError == .timedOut { return .fail(.busy) }
            let left = postTimeout - elapsed
            if initialError == .networkConnectionLost, !hasPhotos, !hasRetriedPost, left > minimumRetryTimeLeft {
                return .retryPostSameID(timeoutLeft: left)
            }
            return .fail(.unreachable)
        default:
            return .done(statusCode: statusCode)
        }
    }

    /// `transientErrorsInARow` counts the 502/503/504 just received, so 1, 2 and 3 pause 1, 3 and 9 s.
    static func pollRetryDelayNanoseconds(statusCode: Int, transientErrorsInARow: Int = 1) -> UInt64 {
        switch statusCode {
        case 404:
            return notFoundRetryDelayNanoseconds
        case 502, 503, 504:
            let index = min(max(transientErrorsInARow, 1), transientRetryDelaysSeconds.count) - 1
            return transientRetryDelaysSeconds[index] * 1_000_000_000
        default:
            return pollErrorDelayNanoseconds
        }
    }

    /// While the POST is open a 404 from the background GET means "not registered yet", which with
    /// a current server lasts only a moment, so the 3-second re-arm loop stops after a few.
    static func rearmsAfterNotFoundWhilePostOpen(_ notFoundCount: Int) -> Bool {
        notFoundCount < maxNotFoundWhilePostOpen
    }

    /// Whether a background-session result for a call in memory is ignored: while the app is
    /// active and the foreground poll runs, that poll is the one that decides, so a leftover
    /// background GET's transport error or 404 must not end a healthy call.
    static func ignoresBackgroundResult(appActive: Bool, foregroundPollRunning: Bool, statusCode: Int?, isError: Bool) -> Bool {
        guard appActive, foregroundPollRunning else { return false }
        return isError || statusCode == 404
    }

    /// A relaunched app with no screen waiting throws a finished lab, recipe or scan answer away,
    /// so it stops polling for one at once and tells the server, instead of waiting up to 30 minutes.
    static func unwaitedDecision(kind: AnswerKind, hasWaiter: Bool, statusCode: Int?) -> AnswerUnwaitedDecision {
        guard !hasWaiter, !kind.isWantedLater else { return .carryOn }
        return .discard(sendDelete: statusCode != 200)
    }

    static func pollWaitSeconds(elapsed: TimeInterval, isFirstResumePoll: Bool, inBackground: Bool) -> Int {
        if isFirstResumePoll, elapsed >= maxWaitDuration { return 0 }
        return inBackground ? backgroundPollWaitSeconds : foregroundPollWaitSeconds
    }

    /// What to do when `GET v1/answers/{id}?wait=N` fails at the transport layer.
    static func pollErrorDecision(
        error: AnswerErrorKind,
        elapsed: TimeInterval,
        sawWorking202: Bool,
        initialError: AnswerErrorKind,
        errorsInARow: Int = .max
    ) -> AnswerPollErrorDecision {
        if error == .cancelled { return .fail(.cancelled) }
        // Back after a long time, the network needs a moment: a few tries, however late it is.
        if error.isRecoverableAfterSend, elapsed < restoreWindow, elapsed < maxWaitDuration || errorsInARow <= 5 {
            return .retryPoll
        }
        return .fail(sawWorking202 || initialError == .timedOut ? .busy : .unreachable)
    }

    /// Whether a finished answer should trigger a local notification.
    static func shouldNotify(
        kind: AnswerKind,
        statusCode: Int,
        isAppInFront: Bool,
        isTesting: Bool,
        notificationsAllowed: Bool,
        alreadyNotified: Bool,
        notify: Bool = true,
        keptOrWaiting: Bool = true
    ) -> Bool {
        guard notify, keptOrWaiting, !isTesting, !isAppInFront, !alreadyNotified else { return false }
        guard kind.shouldNotify, notificationsAllowed else { return false }
        return statusCode == 200
    }

    /// Whether `DELETE v1/answers/{id}` should be sent when a call finishes without delivering 200.
    static func shouldDelete(statusCode: Int?, reachedServer: Bool, cancelled: Bool) -> Bool {
        if statusCode == 200 { return false }
        if cancelled { return true }
        if let statusCode, statusCode != 404, statusCode != 405 { return true }
        return reachedServer
    }

    /// What happens to a call's id when it ends. `answeredStatus` is the status the server answered
    /// with, nil when no answer came (transport failure). Only an unanswered call keeps its id for
    /// "Try again", and a kept id is not deleted: DELETE makes the server forget it, so a retry would
    /// run again. A server that answered gets a fresh id next time, and the old one is deleted as before.
    static func endPlan(answeredStatus: Int?, reachedServer: Bool, cancelled: Bool, hasRetryKey: Bool) -> AnswerEndPlan {
        if answeredStatus == 200 { return AnswerEndPlan(keepForRetry: false, sendDelete: false) }
        if cancelled { return AnswerEndPlan(keepForRetry: false, sendDelete: true) }
        if answeredStatus == nil, hasRetryKey { return AnswerEndPlan(keepForRetry: true, sendDelete: false) }
        return AnswerEndPlan(
            keepForRetry: false,
            sendDelete: shouldDelete(statusCode: answeredStatus, reachedServer: reachedServer, cancelled: false)
        )
    }

    /// The body a retry is matched on: the meal context's "now" (to the minute) is left out, as Ask
    /// leaves out its own, so "Try again" a minute later still finds the first try's id. Nil when
    /// there is nothing to leave out.
    static func retryKeyBody(_ body: [String: Any]) -> [String: Any]? {
        guard var context = body["context"] as? [String: Any], context["now"] != nil else { return nil }
        context.removeValue(forKey: "now")
        var key = body
        key["context"] = context
        return key
    }

    /// Stable, compact signature for matching repeated identical requests within the 30-minute window.
    static func requestSignature(path: String, body: Data) -> String {
        var h1: UInt64 = 14_695_981_039_346_656_037
        var h2: UInt64 = 14_695_981_039_346_656_037
        for b in body {
            h1 ^= UInt64(b)
            h1 &*= 1_099_511_628_211
        }
        for b in body.reversed() {
            h2 ^= UInt64(b)
            h2 &*= 1_099_511_628_211
        }
        return "\(path)|\(body.count)|\(h1)|\(h2)"
    }

    /// Builds `GET v1/answers/{id}?wait=N` using the same auth header as `baseRequest`.
    static func answerURLRequest(baseRequest: URLRequest, id: String, wait: Int, timeout: TimeInterval) -> URLRequest? {
        guard let url = baseRequest.url, var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        comps.queryItems = [URLQueryItem(name: "wait", value: String(wait))]
        guard let finalURL = comps.url else { return nil }
        var req = baseRequest
        req.url = finalURL
        req.httpMethod = "GET"
        req.httpBody = nil
        req.timeoutInterval = timeout
        return req
    }

    /// Keeps only records within the 30-minute restoration window.
    static func pruned(_ records: [AnswerRecord], now: Date = .now) -> [AnswerRecord] {
        records.filter { now.timeIntervalSince($0.completedAt ?? $0.started) <= restoreWindow }
    }

    /// Most recent finished record for a restorable screen (`ask` or `mealPlan`) within 30 minutes.
    static func restorable(_ records: [AnswerRecord], kind: AnswerKind, now: Date = .now) -> AnswerRecord? {
        guard kind.isRestorable else { return nil }
        return pruned(records, now: now)
            .filter { $0.kind == kind && $0.responseData != nil }
            .sorted { ($0.completedAt ?? $0.started) > ($1.completedAt ?? $1.started) }
            .first
    }

    /// Most recent still-open record for a restorable screen within the 30-minute window.
    static func activeRecord(_ records: [AnswerRecord], kind: AnswerKind, now: Date = .now) -> AnswerRecord? {
        guard kind.isRestorable else { return nil }
        return pruned(records, now: now)
            .filter { $0.kind == kind && $0.responseData == nil && now.timeIntervalSince($0.started) < restoreWindow }
            .sorted { $0.started > $1.started }
            .first
    }

    static func shouldContinuePolling(_ record: AnswerRecord, now: Date = .now) -> Bool {
        record.responseData == nil && now.timeIntervalSince(record.started) < restoreWindow
    }
}

/// Remembers the `X-Answer-Id` of a request that got no answer for up to 30 minutes so "Try again"
/// can reuse the same id and avoid reading photos twice.
///
/// An entry is single-use: handing it out removes it, so two calls with the same body never share
/// one id (a second one gets a fresh id), and a failed retry records it again. Every id that leaves
/// the cache without being handed out (expired, cleared, replaced or too old to keep) is returned,
/// because the server may still be running it and the caller deletes it there.
struct AnswerRetryCache: Sendable {
    struct Entry: Equatable, Sendable {
        let id: String
        let started: Date
    }

    private var entries: [String: Entry] = [:]

    /// Ids of entries that expired here are dropped silently; call `prune` first to collect them.
    mutating func idForAttempt(key: String, now: Date = .now, makeID: () -> String) -> (id: String, started: Date) {
        prune(now: now)
        if let existing = entries.removeValue(forKey: key) {
            return (existing.id, existing.started)
        }
        return (makeID(), now)
    }

    /// Keeps `id` for the next try. Returns the ids that are not kept: an older entry it replaces,
    /// expired entries, and `id` itself when it started too long ago to be kept.
    @discardableResult
    mutating func recordFailure(key: String, id: String, started: Date, now: Date = .now) -> [String] {
        var dropped = prune(now: now)
        if let replaced = entries.removeValue(forKey: key), replaced.id != id {
            dropped.append(replaced.id)
        }
        guard now.timeIntervalSince(started) < AnswerLogic.restoreWindow else {
            dropped.append(id)
            return dropped
        }
        entries[key] = Entry(id: id, started: started)
        return dropped
    }

    @discardableResult
    mutating func clear(key: String) -> Entry? {
        entries.removeValue(forKey: key)
    }

    /// Removes entries past the 30-minute window and returns their ids.
    @discardableResult
    mutating func prune(now: Date = .now) -> [String] {
        let expired = entries.filter { now.timeIntervalSince($0.value.started) >= AnswerLogic.restoreWindow }
        guard !expired.isEmpty else { return [] }
        for key in expired.keys { entries.removeValue(forKey: key) }
        return expired.values.map(\.id).sorted()
    }
}

/// Tiny persisted state for an open or recently finished AI answer.
struct AnswerRecord: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let kind: AnswerKind
    let started: Date
    /// Kept only when `kind == .ask`.
    var question: String?
    var completedAt: Date?
    var responseData: Data?
    var notFoundCount: Int?
    /// 502/503/504s in a row from the background GET after a relaunch, so the try cap survives it.
    var transientErrorCount: Int?

    init(
        id: String,
        kind: AnswerKind,
        started: Date,
        question: String? = nil,
        completedAt: Date? = nil,
        responseData: Data? = nil,
        notFoundCount: Int? = nil,
        transientErrorCount: Int? = nil
    ) {
        self.id = id
        self.kind = kind
        self.started = started
        self.question = kind == .ask ? question : nil
        self.completedAt = completedAt
        self.responseData = responseData
        self.notFoundCount = notFoundCount
        self.transientErrorCount = transientErrorCount
    }
}

/// Persists `AnswerRecord` values under Application Support (protected, excluded from backup).
struct AnswerRecordStore: Sendable {
    let fileURL: URL

    static func defaultStore() -> AnswerRecordStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = support.appendingPathComponent("Answers", isDirectory: true)
        return AnswerRecordStore(fileURL: folder.appendingPathComponent("records.json"))
    }

    func load(now: Date = .now) -> [AnswerRecord] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([AnswerRecord].self, from: data) else { return [] }
        let kept = AnswerLogic.pruned(decoded, now: now)
        if kept.count != decoded.count { write(kept) }
        return kept
    }

    func save(_ record: AnswerRecord, now: Date = .now) {
        var all = load(now: now).filter { $0.id != record.id }
        all.append(record)
        write(AnswerLogic.pruned(all, now: now))
    }

    func markCompleted(id: String, data: Data, now: Date = .now) {
        var all = load(now: now)
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        guard all[i].kind.isRestorable else {
            all.remove(at: i)
            write(all)
            return
        }
        all[i].completedAt = now
        all[i].responseData = data
        write(AnswerLogic.pruned(all, now: now))
    }

    func remove(id: String, now: Date = .now) {
        let all = load(now: now)
        let next = all.filter { $0.id != id }
        if next.count != all.count { write(next) }
    }

    func record(id: String, now: Date = .now) -> AnswerRecord? {
        load(now: now).first { $0.id == id }
    }

    func takeFinished(kind: AnswerKind, now: Date = .now) -> AnswerRecord? {
        let all = load(now: now)
        guard let match = AnswerLogic.restorable(all, kind: kind, now: now) else { return nil }
        write(all.filter { $0.id != match.id })
        return match
    }

    func inProgress(kind: AnswerKind, now: Date = .now) -> AnswerRecord? {
        AnswerLogic.activeRecord(load(now: now), kind: kind, now: now)
    }

    func hasRestorableOrActive(kind: AnswerKind, now: Date = .now) -> Bool {
        let all = load(now: now)
        return AnswerLogic.restorable(all, kind: kind, now: now) != nil
            || AnswerLogic.activeRecord(all, kind: kind, now: now) != nil
    }

    func prune(now: Date = .now) {
        _ = load(now: now)
    }

    private func write(_ records: [AnswerRecord]) {
        let fm = FileManager.default
        let folder = fileURL.deletingLastPathComponent()
        if records.isEmpty {
            try? fm.removeItem(at: fileURL)
            return
        }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var excluded = folder
        try? excluded.setResourceValues(values)
        guard let data = try? JSONEncoder().encode(records) else { return }
        #if canImport(UIKit)
        // Accessible after first unlock so background URLSession wakes behind the lock screen can update it.
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? data.write(to: fileURL, options: [.atomic])
        #endif
    }
}
