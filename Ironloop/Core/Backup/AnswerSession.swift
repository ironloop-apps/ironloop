import Foundation
import UIKit
import UserNotifications

/// Local notification shown when an AI answer finishes while Ironloop is not in front.
enum AnswerNotifier {
    static let prefix = "answer-"
    static let readyID = "answer-ready"

    private static var isTesting: Bool { ProcessInfo.processInfo.arguments.contains("-uiTesting") }

    @MainActor
    static func notifyIfReady(
        kind: AnswerKind,
        id: String,
        statusCode: Int,
        alreadyNotified: Bool,
        notify: Bool = true,
        keptOrWaiting: Bool = true
    ) async -> Bool {
        let inFront = UIApplication.shared.applicationState == .active
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        let allowed = settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
            || settings.authorizationStatus == .ephemeral
        guard AnswerLogic.shouldNotify(
            kind: kind,
            statusCode: statusCode,
            isAppInFront: inFront,
            isTesting: isTesting,
            notificationsAllowed: allowed,
            alreadyNotified: alreadyNotified,
            notify: notify,
            keptOrWaiting: keptOrWaiting
        ) else { return false }

        let pending = await center.pendingNotificationRequests()
        let stalePending = pending.map(\.identifier).filter { $0.hasPrefix(prefix) && $0 != readyID }
        if !stalePending.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stalePending) }
        let delivered = await center.deliveredNotifications()
        let staleDelivered = delivered.map(\.request.identifier).filter { $0.hasPrefix(prefix) }
        if !staleDelivered.isEmpty { center.removeDeliveredNotifications(withIdentifiers: staleDelivered) }

        let content = UNMutableNotificationContent()
        content.title = "Your answer is ready"
        content.body = kind.notificationBody
        content.sound = .default
        content.threadIdentifier = "answers"
        content.userInfo = ["open": kind.openTarget, "answerId": id]

        try? await center.add(UNNotificationRequest(identifier: readyID, content: content, trigger: nil))
        return true
    }

    static func clear() {
        guard !isTesting else { return }
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            let pending = await center.pendingNotificationRequests()
            let pendingIDs = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
            if !pendingIDs.isEmpty { center.removePendingNotificationRequests(withIdentifiers: pendingIDs) }
            let delivered = await center.deliveredNotifications()
            let deliveredIDs = delivered.map(\.request.identifier).filter { $0.hasPrefix(prefix) }
            if !deliveredIDs.isEmpty { center.removeDeliveredNotifications(withIdentifiers: deliveredIDs) }
        }
    }
}

/// Observes when the initial POST finishes handing its bytes to the network stack.
final class PostTaskDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var _requestSent = false
    private var onSent: (@Sendable () -> Void)?

    init(onSent: @escaping @Sendable () -> Void) {
        self.onSent = onSent
    }

    var requestSent: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _requestSent
    }

    private func markSent() {
        let callback: (@Sendable () -> Void)?
        lock.lock()
        if _requestSent {
            callback = nil
        } else {
            _requestSent = true
            callback = onSent
            onSent = nil
        }
        lock.unlock()
        callback?()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        if totalBytesExpectedToSend > 0, totalBytesSent >= totalBytesExpectedToSend {
            markSent()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        if metrics.transactionMetrics.contains(where: { $0.requestEndDate != nil }) {
            markSent()
        }
    }
}

/// Single shared background URLSession for waiting on open AI answers after leaving the app.
final class AnswerBackgroundSession: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = AnswerBackgroundSession()
    static let sessionIdentifier = "app.ironloop.answers.background"

    private let lock = NSLock()
    private var _session: URLSession?
    private var completionHandler: (() -> Void)?
    private var didFinishSessionEvents = false
    private var pendingWorkCount = 0
    private var finishedDownloads: Set<Int> = []

    private override init() {
        super.init()
    }

    private var session: URLSession {
        lock.lock()
        if let existing = _session {
            lock.unlock()
            return existing
        }
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = AnswerLogic.backgroundPollTimeout
        config.timeoutIntervalForResource = AnswerLogic.restoreWindow
        let created = URLSession(configuration: config, delegate: self, delegateQueue: .main)
        _session = created
        lock.unlock()
        return created
    }

    func handleEvents(identifier: String, completionHandler: @escaping () -> Void) {
        guard identifier == Self.sessionIdentifier else {
            completionHandler()
            return
        }
        _ = session
        lock.lock()
        let previous = self.completionHandler
        self.completionHandler = {
            previous?()
            completionHandler()
        }
        self.didFinishSessionEvents = false
        lock.unlock()
    }

    func startDownload(id: String) {
        guard !ProcessInfo.processInfo.arguments.contains("-uiTesting"),
              let base = ServerConfig.request("v1/answers/\(id)"),
              let req = AnswerLogic.answerURLRequest(
                baseRequest: base,
                id: id,
                wait: AnswerLogic.backgroundPollWaitSeconds,
                timeout: AnswerLogic.backgroundPollTimeout
              ) else { return }

        let currentSession = session
        beginWork()
        currentSession.getTasksWithCompletionHandler { _, _, downloads in
            defer { self.endWork() }
            guard !downloads.contains(where: { Self.answerID(of: $0) == id && $0.state == .running }) else { return }
            let task = currentSession.downloadTask(with: req)
            task.taskDescription = id
            task.resume()
        }
    }

    func cancelDownload(id: String) {
        let existing: URLSession?
        lock.lock()
        existing = _session
        lock.unlock()
        guard let existing else { return }
        beginWork()
        existing.getTasksWithCompletionHandler { _, _, downloads in
            defer { self.endWork() }
            for task in downloads where Self.answerID(of: task) == id {
                task.cancel()
            }
        }
    }

    private static func answerID(of task: URLSessionTask) -> String? {
        if let desc = task.taskDescription, !desc.isEmpty { return desc }
        return task.originalRequest?.url?.lastPathComponent
    }

    private func beginWork() {
        lock.lock()
        pendingWorkCount += 1
        lock.unlock()
    }

    private func endWork() {
        lock.lock()
        pendingWorkCount = max(0, pendingWorkCount - 1)
        let handler = takeReadyCompletionHandlerLocked()
        lock.unlock()
        handler?()
    }

    private func takeReadyCompletionHandlerLocked() -> (() -> Void)? {
        guard didFinishSessionEvents, pendingWorkCount == 0, let handler = completionHandler else { return nil }
        completionHandler = nil
        didFinishSessionEvents = false
        return handler
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        lock.lock()
        finishedDownloads.insert(downloadTask.taskIdentifier)
        lock.unlock()
        guard let id = Self.answerID(of: downloadTask) else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode
        // URLSession deletes the temporary file as soon as this delegate returns, so read it synchronously.
        let data = try? Data(contentsOf: location)
        beginWork()
        Task { @MainActor in
            var handedOff = false
            defer { if !handedOff { AnswerBackgroundSession.shared.endWork() } }
            handedOff = await AnswerCenter.shared.handleBackgroundResult(
                id: id,
                statusCode: status,
                data: data,
                error: nil,
                onFinalize: { AnswerBackgroundSession.shared.endWork() }
            )
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        lock.lock()
        let alreadyFinished = finishedDownloads.remove(task.taskIdentifier) != nil
        lock.unlock()
        if error == nil, alreadyFinished { return }
        guard let id = Self.answerID(of: task) else { return }
        let status = (task.response as? HTTPURLResponse)?.statusCode
        beginWork()
        Task { @MainActor in
            var handedOff = false
            defer { if !handedOff { AnswerBackgroundSession.shared.endWork() } }
            handedOff = await AnswerCenter.shared.handleBackgroundResult(
                id: id,
                statusCode: status,
                data: nil,
                error: error,
                onFinalize: { AnswerBackgroundSession.shared.endWork() }
            )
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        lock.lock()
        didFinishSessionEvents = true
        let handler = takeReadyCompletionHandlerLocked()
        lock.unlock()
        handler?()
    }
}

/// Coordinates foreground polling, background URLSession fallback, deduplication,
/// local notifications, and restoration records for open AI answers.
@MainActor
final class AnswerCenter {
    static let shared = AnswerCenter()

    private enum WaitOutcome: Sendable {
        case response(Int, Data)
        case failure(AnswerFailureReason)
    }

    private final class ActiveCall {
        let id: String
        let kind: AnswerKind
        let hasPhotos: Bool
        let started: Date
        let postTimeout: TimeInterval
        let basePostRequest: URLRequest
        let notify: Bool
        let persist: Bool
        let retryKey: String?
        let retryStarted: Date
        var postOpen = true
        var requestSent = false
        var reachedServer: Bool { requestSent || sawWorking202 || waitingForID }
        var initialError: AnswerErrorKind = .other
        var hasRetriedPost = false
        var sawWorking202 = false
        /// `notFoundCount` and `transientErrorsInARow` belong to the foreground poll; the background
        /// GET keeps its own, so two 404s from different paths can't arrive back to back.
        var notFoundCount = 0
        var backgroundNotFoundCount = 0
        var postOpenNotFoundCount = 0
        var transientErrorsInARow = 0
        var backgroundTransientErrorsInARow = 0
        var pollErrorsInARow = 0
        /// The status a GET answered with when it ended the call; nil when it ended without an answer.
        var answeredStatus: Int?
        var notified = false
        var deleteSent = false
        var isResolved = false
        var waitingForID = false
        var earlyResult: WaitOutcome?
        var postTask: Task<(Data, URLResponse), Error>?
        var pollTask: Task<Void, Never>?
        var continuation: CheckedContinuation<WaitOutcome, Never>?
        var attachedContinuations: [UUID: CheckedContinuation<Result<Data, Error>, Never>] = [:]
        var onFinalize: [() -> Void] = []

        init(
            id: String,
            kind: AnswerKind,
            hasPhotos: Bool,
            started: Date,
            postTimeout: TimeInterval,
            basePostRequest: URLRequest,
            notify: Bool,
            persist: Bool,
            retryKey: String?,
            retryStarted: Date
        ) {
            self.id = id
            self.kind = kind
            self.hasPhotos = hasPhotos
            self.started = started
            self.postTimeout = postTimeout
            self.basePostRequest = basePostRequest
            self.notify = notify
            self.persist = persist
            self.retryKey = retryKey
            self.retryStarted = retryStarted
        }

        func finishWork() {
            let callbacks = onFinalize
            onFinalize.removeAll()
            for cb in callbacks { cb() }
        }
    }

    private final class ResumeWaiter {
        var continuations: [UUID: CheckedContinuation<Result<Data, Error>, Never>] = [:]
        var pollTask: Task<Void, Never>?
        var isResolved = false
        var resolvedResult: Result<Data, Error>?
        var sawWorking202 = false
        var notFoundCount = 0
        var transientErrorsInARow = 0
        var pollErrorsInARow = 0
    }

    private let store = AnswerRecordStore.defaultStore()
    private var calls: [String: ActiveCall] = [:]
    private var resumeWaiters: [String: ResumeWaiter] = [:]
    private var observers: [NSObjectProtocol] = []
    private var retryCache = AnswerRetryCache()
    private var notifiedIDs: Set<String> = []

    private var isTesting: Bool { ProcessInfo.processInfo.arguments.contains("-uiTesting") }

    private init() {
        observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { AnswerCenter.shared.appWillResignActive() }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { AnswerCenter.shared.appDidEnterBackground() }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { AnswerCenter.shared.appDidBecomeActive() }
        })
    }

    /// A kept id is handed out once (single-use), so two calls with the same body never share an id:
    /// the second gets a fresh one even before the first has registered in `calls`.
    func retryID(for key: String) -> (id: String, started: Date) {
        deleteDroppedRetryIDs(retryCache.prune())
        return retryCache.idForAttempt(key: key) { UUID().uuidString.lowercased() }
    }

    /// A kept id that leaves the retry cache unused may still be running on the server.
    private func deleteDroppedRetryIDs(_ ids: [String]) {
        for id in ids where calls[id] == nil {
            sendDelete(id: id)
        }
    }

    private func dropRetryEntry(key: String, except id: String) {
        if let entry = retryCache.clear(key: key), entry.id != id, calls[entry.id] == nil {
            sendDelete(id: entry.id)
        }
    }

    /// Keeps the id for "Try again" or deletes it, per `AnswerLogic.endPlan`.
    private func endWithoutAnswer(call: ActiveCall, answeredStatus: Int?, cancelled: Bool) {
        let plan = AnswerLogic.endPlan(
            answeredStatus: answeredStatus,
            reachedServer: call.reachedServer,
            cancelled: cancelled,
            hasRetryKey: call.retryKey != nil
        )
        if let key = call.retryKey {
            if plan.keepForRetry {
                deleteDroppedRetryIDs(retryCache.recordFailure(key: key, id: call.id, started: call.retryStarted))
            } else {
                dropRetryEntry(key: key, except: call.id)
            }
        }
        if plan.sendDelete, !call.deleteSent {
            call.deleteSent = true
            sendDelete(id: call.id)
        }
    }

    // MARK: Persistence helpers for views

    func pruneExpired() {
        guard !isTesting else { return }
        store.prune()
        deleteDroppedRetryIDs(retryCache.prune())
    }

    func takeFinished(kind: AnswerKind) -> AnswerRecord? {
        guard !isTesting else { return nil }
        return store.takeFinished(kind: kind)
    }

    func consumeFinished(id: String) {
        guard !isTesting else { return }
        store.remove(id: id)
    }

    func inProgress(kind: AnswerKind) -> AnswerRecord? {
        guard !isTesting else { return nil }
        return store.inProgress(kind: kind)
    }

    func hasRestorableOrActiveMealPlan() -> Bool {
        guard !isTesting else { return false }
        return store.hasRestorableOrActive(kind: .mealPlan)
    }

    // MARK: Foreground POST + Fallback

    func performPost(
        request: URLRequest,
        answerID: String,
        kind: AnswerKind,
        question: String?,
        hasPhotos: Bool,
        started: Date,
        postTimeout: TimeInterval,
        notify: Bool = true,
        persist: Bool = true,
        retryKey: String? = nil,
        retryStarted: Date? = nil
    ) async throws -> (data: Data, statusCode: Int) {
        try Task.checkCancellation()
        guard !isTesting else {
            let (data, resp) = try await URLSession.shared.data(for: request)
            try Task.checkCancellation()
            return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
        }

        let call = ActiveCall(
            id: answerID,
            kind: kind,
            hasPhotos: hasPhotos,
            started: started,
            postTimeout: postTimeout,
            basePostRequest: request,
            notify: notify,
            persist: persist,
            retryKey: retryKey,
            retryStarted: retryStarted ?? started
        )
        calls[answerID] = call
        if persist {
            store.save(AnswerRecord(id: answerID, kind: kind, started: started, question: question))
        }
        // Time to hand the waiting over to iOS when the app is left; short answers still come in here.
        let hold = BackgroundHold("Claude")
        defer { hold.end() }

        let delegate = PostTaskDelegate {
            Task { @MainActor in AnswerCenter.shared.markRequestSent(id: answerID) }
        }
        let postTask = Task {
            try await URLSession.shared.data(for: request, delegate: delegate)
        }
        call.postTask = postTask
        call.postOpen = true

        do {
            let (data, resp) = try await withTaskCancellationHandler {
                try await postTask.value
            } onCancel: {
                postTask.cancel()
                Task { @MainActor in AnswerCenter.shared.cancelCall(id: answerID) }
            }
            call.postOpen = false
            call.requestSent = true
            try Task.checkCancellation()
            if let early = call.earlyResult {
                return try await finalizeCall(id: answerID, outcome: early)
            }
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if status == 202 {
                call.sawWorking202 = true
                let outcome = await waitByID(call: call)
                return try await finalizeCall(id: answerID, outcome: outcome)
            }
            return try await finalizeCall(id: answerID, outcome: .response(status, data))
        } catch {
            call.postOpen = false
            if Task.isCancelled {
                cancelCall(id: answerID)
                throw CancellationError()
            }
            if let early = call.earlyResult {
                return try await finalizeCall(id: answerID, outcome: early)
            }
            if AnswerErrorKind(error: error) == .cancelled {
                cancelCall(id: answerID)
                throw CancellationError()
            }
            let sent = delegate.requestSent || call.requestSent
            call.requestSent = sent
            let kindError = AnswerErrorKind(error: error)
            call.initialError = kindError

            switch AnswerLogic.initialDecision(
                error: kindError,
                requestWasSent: sent,
                hasPhotos: hasPhotos,
                elapsed: Date().timeIntervalSince(started),
                postTimeout: postTimeout
            ) {
            case .fail(let reason):
                return try await finalizeCall(id: answerID, outcome: .failure(reason))

            case .retrySameID(let timeoutLeft):
                call.hasRetriedPost = true
                return try await retryPostOnce(call: call, timeoutLeft: timeoutLeft)

            case .fetchByID:
                let outcome = await waitByID(call: call)
                return try await finalizeCall(id: answerID, outcome: outcome)
            }
        }
    }

    /// Resumes waiting for a restorable record, attaching to an in-process call if still running
    /// or sharing a single poll across reopened screens.
    func resume(record: AnswerRecord, cancelOnTaskCancel: Bool = true) async throws -> Data {
        try Task.checkCancellation()
        if let existing = store.record(id: record.id), let data = existing.responseData {
            return data
        }

        // Attach to an active in-process call when the screen was closed and reopened quickly.
        if let call = calls[record.id], !call.isResolved {
            let token = UUID()
            let id = record.id
            let result: Result<Data, Error> = await withTaskCancellationHandler {
                await withCheckedContinuation { cont in
                    if call.isResolved {
                        if let existing = store.record(id: id), let data = existing.responseData {
                            cont.resume(returning: .success(data))
                        } else {
                            cont.resume(returning: .failure(ServerAPI.Failure.unreachable))
                        }
                        return
                    }
                    call.attachedContinuations[token] = cont
                }
            } onCancel: {
                Task { @MainActor in
                    AnswerCenter.shared.detachOrCancelCall(id: id, token: token, cancelServer: cancelOnTaskCancel)
                }
            }
            return try result.get()
        }

        let waiter = resumeWaiters[record.id] ?? {
            let created = ResumeWaiter()
            resumeWaiters[record.id] = created
            return created
        }()
        let token = UUID()
        let id = record.id

        let result: Result<Data, Error> = await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                if waiter.isResolved, let resolved = waiter.resolvedResult {
                    cont.resume(returning: resolved)
                    return
                }
                waiter.continuations[token] = cont
                if UIApplication.shared.applicationState == .background {
                    AnswerBackgroundSession.shared.startDownload(id: id)
                } else if waiter.pollTask == nil {
                    startResumePoll(record: record, waiter: waiter)
                }
            }
        } onCancel: {
            Task { @MainActor in
                AnswerCenter.shared.detachOrCancelResume(id: id, token: token, cancelServer: cancelOnTaskCancel)
            }
        }

        // Only this waiter: a newer one for the same id keeps its continuations.
        if waiter.continuations.isEmpty && waiter.isResolved && resumeWaiters[record.id] === waiter {
            resumeWaiters[record.id] = nil
        }
        return try result.get()
    }

    // MARK: Lifecycle

    private func markRequestSent(id: String) {
        guard let call = calls[id], !call.isResolved else { return }
        call.requestSent = true
        // Start the background GET while still active so iOS does not mark it discretionary.
        AnswerBackgroundSession.shared.startDownload(id: id)
    }

    private func appWillResignActive() {
        startBackgroundDownloadsForOpenWork()
    }

    private func appDidEnterBackground() {
        startBackgroundDownloadsForOpenWork()
    }

    private func startBackgroundDownloadsForOpenWork() {
        for call in calls.values where !call.isResolved && (call.requestSent || call.waitingForID) {
            call.postOpenNotFoundCount = 0
            AnswerBackgroundSession.shared.startDownload(id: call.id)
        }
        for (id, waiter) in resumeWaiters where !waiter.isResolved {
            AnswerBackgroundSession.shared.startDownload(id: id)
        }
    }

    private func appDidBecomeActive() {
        AnswerNotifier.clear()
        pruneExpired()
        for call in calls.values where call.waitingForID && !call.isResolved && call.pollTask == nil {
            startForegroundPoll(call: call)
        }
        for (id, waiter) in resumeWaiters where !waiter.isResolved && waiter.pollTask == nil {
            if let rec = store.record(id: id) {
                startResumePoll(record: rec, waiter: waiter)
            }
        }
    }

    // MARK: Waiting & Polling

    private func waitByID(call: ActiveCall) async -> WaitOutcome {
        call.waitingForID = true
        let id = call.id
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                if let early = call.earlyResult {
                    cont.resume(returning: early)
                    return
                }
                if call.isResolved {
                    cont.resume(returning: .failure(.cancelled))
                    return
                }
                call.continuation = cont
                if UIApplication.shared.applicationState == .background {
                    AnswerBackgroundSession.shared.startDownload(id: id)
                } else {
                    startForegroundPoll(call: call)
                }
            }
        } onCancel: {
            Task { @MainActor in AnswerCenter.shared.cancelCall(id: id) }
        }
    }

    private func startForegroundPoll(call: ActiveCall) {
        call.pollTask?.cancel()
        call.pollTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if !call.isResolved { call.pollTask = nil } }
            while !Task.isCancelled, !call.isResolved {
                if UIApplication.shared.applicationState == .background {
                    AnswerBackgroundSession.shared.startDownload(id: call.id)
                    return
                }
                guard let base = ServerConfig.request("v1/answers/\(call.id)"),
                      let req = AnswerLogic.answerURLRequest(
                        baseRequest: base,
                        id: call.id,
                        wait: AnswerLogic.foregroundPollWaitSeconds,
                        timeout: AnswerLogic.foregroundPollTimeout
                      ) else {
                    self.resolveWait(call: call, outcome: .failure(.unreachable))
                    return
                }
                do {
                    let (data, resp) = try await URLSession.shared.data(for: req)
                    guard !call.isResolved else { return }
                    let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    call.pollErrorsInARow = 0
                    if status == 404 { call.notFoundCount += 1 } else { call.notFoundCount = 0 }
                    if status == 502 || status == 503 || status == 504 {
                        call.transientErrorsInARow += 1
                    } else {
                        call.transientErrorsInARow = 0
                    }
                    let elapsed = Date().timeIntervalSince(call.started)
                    switch AnswerLogic.pollDecision(
                        statusCode: status,
                        hasPhotos: call.hasPhotos,
                        initialError: call.initialError,
                        hasRetriedPost: call.hasRetriedPost,
                        postOpen: call.postOpen,
                        notFoundCount: call.notFoundCount,
                        transientErrorsInARow: call.transientErrorsInARow,
                        elapsed: elapsed,
                        postTimeout: call.postTimeout,
                        inBackground: false
                    ) {
                    case .done(let finalStatus):
                        self.resolveWait(call: call, outcome: .response(finalStatus, data))
                        return
                    case .waitAgain:
                        call.sawWorking202 = true
                        continue
                    case .retryPoll:
                        try? await Task.sleep(nanoseconds: AnswerLogic.pollRetryDelayNanoseconds(
                            statusCode: status, transientErrorsInARow: call.transientErrorsInARow
                        ))
                        continue
                    case .retryPostSameID(let left):
                        call.hasRetriedPost = true
                        let outcome = await self.performPostRetryOutcome(call: call, timeoutLeft: left)
                        self.resolveWait(call: call, outcome: outcome)
                        return
                    case .fail(let reason):
                        call.answeredStatus = status
                        self.resolveWait(call: call, outcome: .failure(reason))
                        return
                    }
                } catch {
                    if Task.isCancelled { return }
                    guard !call.isResolved else { return }
                    let rawKind = AnswerErrorKind(error: error)
                    // Spurious URLError.cancelled from URLSession must not stall the poll loop forever.
                    let errKind: AnswerErrorKind = rawKind == .cancelled ? .networkConnectionLost : rawKind
                    let elapsed = Date().timeIntervalSince(call.started)
                    call.pollErrorsInARow += 1
                    switch AnswerLogic.pollErrorDecision(
                        error: errKind,
                        elapsed: elapsed,
                        sawWorking202: call.sawWorking202,
                        initialError: call.initialError,
                        errorsInARow: call.pollErrorsInARow
                    ) {
                    case .retryPoll:
                        try? await Task.sleep(nanoseconds: AnswerLogic.pollErrorDelayNanoseconds)
                        continue
                    case .fail(let reason):
                        self.resolveWait(call: call, outcome: .failure(reason))
                        return
                    }
                }
            }
        }
    }

    private func retryPostOnce(call: ActiveCall, timeoutLeft: TimeInterval) async throws -> (Data, Int) {
        let outcome = await performPostRetryOutcome(call: call, timeoutLeft: timeoutLeft)
        return try await finalizeCall(id: call.id, outcome: outcome)
    }

    private func performPostRetryOutcome(call: ActiveCall, timeoutLeft: TimeInterval) async -> WaitOutcome {
        do {
            try await Task.sleep(nanoseconds: AnswerLogic.retryDelayNanoseconds)
            try Task.checkCancellation()
            var retryReq = call.basePostRequest
            retryReq.timeoutInterval = timeoutLeft
            let (data, resp) = try await URLSession.shared.data(for: retryReq)
            try Task.checkCancellation()
            return .response((resp as? HTTPURLResponse)?.statusCode ?? 0, data)
        } catch {
            let errKind = AnswerErrorKind(error: error)
            if Task.isCancelled || errKind == .cancelled { return .failure(.cancelled) }
            return .failure(errKind == .timedOut ? .busy : .unreachable)
        }
    }

    private func resolveWait(call: ActiveCall, outcome: WaitOutcome) {
        guard !call.isResolved else { return }
        call.isResolved = true
        call.postOpen = false
        call.postTask?.cancel()
        call.postTask = nil
        call.pollTask?.cancel()
        call.pollTask = nil
        AnswerBackgroundSession.shared.cancelDownload(id: call.id)
        if let cont = call.continuation {
            call.continuation = nil
            cont.resume(returning: outcome)
        } else {
            call.earlyResult = outcome
        }
    }

    private func finalizeCall(id: String, outcome: WaitOutcome) async throws -> (Data, Int) {
        let call = calls.removeValue(forKey: id)
        defer { call?.finishWork() }
        call?.isResolved = true
        call?.postOpen = false
        call?.postTask?.cancel()
        call?.postTask = nil
        call?.pollTask?.cancel()
        call?.pollTask = nil
        AnswerBackgroundSession.shared.cancelDownload(id: id)

        let attached = call?.attachedContinuations ?? [:]
        call?.attachedContinuations.removeAll()

        switch outcome {
        case .response(let status, let data):
            if status == 200 {
                if let call, let key = call.retryKey { dropRetryEntry(key: key, except: id) }
                if let call, call.persist, call.kind.isRestorable {
                    store.markCompleted(id: id, data: data)
                } else {
                    store.remove(id: id)
                }
                if let call, !call.notified, !notifiedIDs.contains(id) {
                    let hold = BackgroundHold("AnswerNotify")
                    let didNotify = await AnswerNotifier.notifyIfReady(
                        kind: call.kind,
                        id: id,
                        statusCode: status,
                        alreadyNotified: call.notified || notifiedIDs.contains(id),
                        notify: call.notify,
                        keptOrWaiting: true
                    )
                    if didNotify {
                        call.notified = true
                        notifiedIDs.insert(id)
                    }
                    hold.end()
                }
            } else {
                store.remove(id: id)
                // The server answered: the next try is a new run, and this id is deleted as before.
                if let call { endWithoutAnswer(call: call, answeredStatus: status, cancelled: false) }
            }
            for cont in attached.values {
                if status == 200 {
                    cont.resume(returning: .success(data))
                } else {
                    cont.resume(returning: .failure(ServerAPI.failure(forStatusCode: status)))
                }
            }
            return (data, status)

        case .failure(let reason):
            store.remove(id: id)
            // No call here means `cancelCall` already ended it and sent the DELETE: don't send it twice.
            if let call {
                endWithoutAnswer(call: call, answeredStatus: call.answeredStatus, cancelled: reason == .cancelled)
            }
            let thrown: Error = switch reason {
            case .cancelled: CancellationError()
            case .busy: ServerAPI.Failure.busy
            case .unreachable: ServerAPI.Failure.unreachable
            }
            for cont in attached.values {
                cont.resume(returning: .failure(thrown))
            }
            throw thrown
        }
    }

    private func detachOrCancelCall(id: String, token: UUID, cancelServer: Bool) {
        if cancelServer {
            cancelCall(id: id)
            return
        }
        guard let call = calls[id], let cont = call.attachedContinuations.removeValue(forKey: token) else { return }
        cont.resume(returning: .failure(CancellationError()))
    }

    private func cancelCall(id: String) {
        let call = calls.removeValue(forKey: id)
        defer { call?.finishWork() }
        if let call {
            call.isResolved = true
            call.postOpen = false
            call.postTask?.cancel()
            call.postTask = nil
            call.pollTask?.cancel()
            call.pollTask = nil
            if let key = call.retryKey { dropRetryEntry(key: key, except: id) }
            if let cont = call.continuation {
                call.continuation = nil
                cont.resume(returning: .failure(.cancelled))
            }
            let attached = call.attachedContinuations
            call.attachedContinuations.removeAll()
            for cont in attached.values {
                cont.resume(returning: .failure(CancellationError()))
            }
            if call.persist { store.remove(id: id) }
            if !call.deleteSent {
                call.deleteSent = true
                sendDelete(id: id)
            }
        } else {
            store.remove(id: id)
        }
        AnswerBackgroundSession.shared.cancelDownload(id: id)
    }

    // MARK: Background URLSession Delivery

    func handleBackgroundResult(
        id: String,
        statusCode: Int?,
        data: Data?,
        error: Error?,
        onFinalize: @escaping () -> Void = {}
    ) async -> Bool {
        // Case 1: Active in-memory call waiting on `ServerAPI.post`.
        if let call = calls[id] {
            guard !call.isResolved else { return false }
            let inBg = UIApplication.shared.applicationState == .background
            if AnswerLogic.ignoresBackgroundResult(
                appActive: UIApplication.shared.applicationState == .active,
                foregroundPollRunning: call.pollTask != nil,
                statusCode: statusCode,
                isError: error != nil
            ) {
                return false
            }
            if let error {
                let errKind = AnswerErrorKind(error: error)
                if errKind == .cancelled { return false }
                if call.postOpen {
                    if errKind.isRecoverableAfterSend {
                        try? await Task.sleep(nanoseconds: AnswerLogic.pollErrorDelayNanoseconds)
                        guard !call.isResolved else { return false }
                        if UIApplication.shared.applicationState == .background || call.postOpen {
                            AnswerBackgroundSession.shared.startDownload(id: id)
                        }
                    }
                    return false
                }
                let elapsed = Date().timeIntervalSince(call.started)
                call.pollErrorsInARow += 1
                switch AnswerLogic.pollErrorDecision(
                    error: errKind,
                    elapsed: elapsed,
                    sawWorking202: call.sawWorking202,
                    initialError: call.initialError,
                    errorsInARow: call.pollErrorsInARow
                ) {
                case .retryPoll:
                    if inBg {
                        AnswerBackgroundSession.shared.startDownload(id: id)
                    }
                    return false
                case .fail(let reason):
                    call.onFinalize.append(onFinalize)
                    resolveWait(call: call, outcome: .failure(reason))
                    return true
                }
            }
            guard let statusCode else { return false }
            call.pollErrorsInARow = 0
            if statusCode == 405, call.postOpen { return false }
            if statusCode == 404 {
                if call.postOpen {
                    call.postOpenNotFoundCount += 1
                } else {
                    call.backgroundNotFoundCount += 1
                }
            } else {
                call.backgroundNotFoundCount = 0
                call.postOpenNotFoundCount = 0
            }
            if statusCode == 502 || statusCode == 503 || statusCode == 504 {
                call.backgroundTransientErrorsInARow += 1
            } else {
                call.backgroundTransientErrorsInARow = 0
            }
            let elapsed = Date().timeIntervalSince(call.started)
            switch AnswerLogic.pollDecision(
                statusCode: statusCode,
                hasPhotos: call.hasPhotos,
                initialError: call.initialError,
                hasRetriedPost: call.hasRetriedPost,
                postOpen: call.postOpen,
                notFoundCount: call.backgroundNotFoundCount,
                transientErrorsInARow: call.backgroundTransientErrorsInARow,
                elapsed: elapsed,
                postTimeout: call.postTimeout,
                inBackground: inBg
            ) {
            case .done(let finalStatus):
                call.onFinalize.append(onFinalize)
                resolveWait(call: call, outcome: .response(finalStatus, data ?? Data()))
                return true
            case .waitAgain:
                call.sawWorking202 = true
                if inBg || call.postOpen { AnswerBackgroundSession.shared.startDownload(id: id) }
                return false
            case .retryPoll:
                if statusCode == 404, call.postOpen,
                   !AnswerLogic.rearmsAfterNotFoundWhilePostOpen(call.postOpenNotFoundCount) {
                    // The POST is still open and will answer itself; stop the 3-second GET loop.
                    return false
                }
                try? await Task.sleep(nanoseconds: AnswerLogic.pollRetryDelayNanoseconds(
                    statusCode: statusCode, transientErrorsInARow: call.backgroundTransientErrorsInARow
                ))
                guard !call.isResolved else { return false }
                if UIApplication.shared.applicationState == .background || call.postOpen {
                    AnswerBackgroundSession.shared.startDownload(id: id)
                }
                return false
            case .retryPostSameID(let left):
                call.hasRetriedPost = true
                let hold = BackgroundHold("ClaudeRetry")
                let outcome = await performPostRetryOutcome(call: call, timeoutLeft: left)
                hold.end()
                guard !call.isResolved else { return false }
                call.onFinalize.append(onFinalize)
                resolveWait(call: call, outcome: outcome)
                return true
            case .fail(let reason):
                call.answeredStatus = statusCode
                call.onFinalize.append(onFinalize)
                resolveWait(call: call, outcome: .failure(reason))
                return true
            }
        }

        // Case 2: App was terminated and woken in background (or resumed via `resume(record:)`).
        guard let record = store.record(id: id) else { return false }
        if let error, AnswerErrorKind(error: error) == .cancelled { return false }
        let inBg = UIApplication.shared.applicationState == .background
        let waiter = resumeWaiters[id]
        // Already completed (e.g. POST won the race in Case 1): keep the stored record and do not notify twice.
        if record.responseData != nil { return false }
        // Nothing would show a finished lab, recipe or scan answer now: stop here instead of polling for it.
        if case .discard(let delete) = AnswerLogic.unwaitedDecision(
            kind: record.kind,
            hasWaiter: waiter != nil,
            statusCode: error == nil ? statusCode : nil
        ) {
            store.remove(id: id)
            if delete { sendDelete(id: id) }
            return false
        }
        // Same rule as case 1: a reopened screen's own poll decides while the app is active.
        if AnswerLogic.ignoresBackgroundResult(
            appActive: UIApplication.shared.applicationState == .active,
            foregroundPollRunning: waiter?.pollTask != nil,
            statusCode: statusCode,
            isError: error != nil
        ) {
            return false
        }
        if let error {
            let errKind = AnswerErrorKind(error: error)
            let errors = (waiter?.pollErrorsInARow ?? 0) + 1
            waiter?.pollErrorsInARow = errors
            switch AnswerLogic.pollErrorDecision(
                error: errKind,
                elapsed: Date().timeIntervalSince(record.started),
                sawWorking202: waiter?.sawWorking202 ?? false,
                initialError: .other,
                errorsInARow: errors
            ) {
            case .retryPoll:
                if inBg { AnswerBackgroundSession.shared.startDownload(id: id) }
            case .fail(let reason):
                store.remove(id: id)
                sendDelete(id: id)
                resolveResume(id: id, result: .failure(reason == .busy ? ServerAPI.Failure.busy : ServerAPI.Failure.unreachable))
            }
            return false
        }

        guard let statusCode else { return false }
        waiter?.pollErrorsInARow = 0

        if statusCode == 200, let data {
            if let waiter, !waiter.isResolved {
                if record.kind.isRestorable {
                    store.markCompleted(id: id, data: data)
                } else {
                    store.remove(id: id)
                }
                let keptOrWaiting = !waiter.continuations.isEmpty || record.kind.isRestorable
                if !notifiedIDs.contains(id) {
                    let didNotify = await AnswerNotifier.notifyIfReady(
                        kind: record.kind,
                        id: id,
                        statusCode: 200,
                        alreadyNotified: notifiedIDs.contains(id),
                        keptOrWaiting: keptOrWaiting
                    )
                    if didNotify { notifiedIDs.insert(id) }
                }
                resolveResume(id: id, result: .success(data))
            } else if record.kind.isRestorable {
                store.markCompleted(id: id, data: data)
                if !notifiedIDs.contains(id) {
                    let didNotify = await AnswerNotifier.notifyIfReady(
                        kind: record.kind,
                        id: id,
                        statusCode: 200,
                        alreadyNotified: notifiedIDs.contains(id),
                        keptOrWaiting: true
                    )
                    if didNotify { notifiedIDs.insert(id) }
                }
            } else {
                // Non-restorable records are discarded when no screen is waiting; never notify.
                store.remove(id: id)
                // What was said is logged right here, at the time it was said, not hours later.
                if record.kind == .say { SayEngine.shared.arrived(id: id, data: data) }
            }
            return false
        }

        let nf = statusCode == 404 ? (waiter?.notFoundCount ?? record.notFoundCount ?? 0) + 1 : 0
        waiter?.notFoundCount = nf
        let te = (statusCode == 502 || statusCode == 503 || statusCode == 504)
            ? (waiter?.transientErrorsInARow ?? record.transientErrorCount ?? 0) + 1 : 0
        waiter?.transientErrorsInARow = te

        switch AnswerLogic.pollDecision(
            statusCode: statusCode,
            hasPhotos: true,
            initialError: .other,
            hasRetriedPost: true,
            postOpen: false,
            notFoundCount: nf,
            transientErrorsInARow: te,
            elapsed: Date().timeIntervalSince(record.started),
            postTimeout: 0,
            inBackground: inBg
        ) {
        case .waitAgain:
            waiter?.sawWorking202 = true
            if record.notFoundCount != nil || record.transientErrorCount != nil {
                var updated = record
                updated.notFoundCount = nil
                updated.transientErrorCount = nil
                store.save(updated)
            }
            if inBg { AnswerBackgroundSession.shared.startDownload(id: id) }
        case .retryPoll:
            // Persisted so the 404 and 5xx caps survive a relaunch between re-arms.
            var updated = record
            updated.notFoundCount = nf
            updated.transientErrorCount = te
            store.save(updated)
            try? await Task.sleep(nanoseconds: AnswerLogic.pollRetryDelayNanoseconds(
                statusCode: statusCode, transientErrorsInARow: te
            ))
            // A record removed meanwhile (cancelled, consumed) must not be re-armed.
            guard let current = store.record(id: id), current.responseData == nil else { return false }
            if UIApplication.shared.applicationState == .background {
                AnswerBackgroundSession.shared.startDownload(id: id)
            }
        case .done(let finalStatus):
            store.remove(id: id)
            if AnswerLogic.shouldDelete(statusCode: finalStatus, reachedServer: true, cancelled: false) {
                sendDelete(id: id)
            }
            resolveResume(id: id, result: .failure(ServerAPI.failure(forStatusCode: finalStatus)))
        case .fail(let reason):
            store.remove(id: id)
            if AnswerLogic.shouldDelete(statusCode: statusCode, reachedServer: true, cancelled: false) {
                sendDelete(id: id)
            }
            resolveResume(id: id, result: .failure(reason == .busy ? ServerAPI.Failure.busy : ServerAPI.Failure.unreachable))
        case .retryPostSameID:
            break
        }
        return false
    }

    // MARK: Resume Polling (reopened screen while answer still in flight)

    private func startResumePoll(record: AnswerRecord, waiter: ResumeWaiter) {
        waiter.pollTask?.cancel()
        waiter.pollTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if !waiter.isResolved { waiter.pollTask = nil } }
            var isFirstPoll = true
            while !Task.isCancelled, !waiter.isResolved {
                if UIApplication.shared.applicationState == .background {
                    AnswerBackgroundSession.shared.startDownload(id: record.id)
                    return
                }
                let elapsed = Date().timeIntervalSince(record.started)
                let waitSeconds = AnswerLogic.pollWaitSeconds(
                    elapsed: elapsed,
                    isFirstResumePoll: isFirstPoll,
                    inBackground: false
                )
                isFirstPoll = false
                guard let base = ServerConfig.request("v1/answers/\(record.id)"),
                      let req = AnswerLogic.answerURLRequest(
                        baseRequest: base,
                        id: record.id,
                        wait: waitSeconds,
                        timeout: AnswerLogic.foregroundPollTimeout
                      ) else {
                    self.resolveResume(id: record.id, result: .failure(ServerAPI.Failure.unreachable))
                    return
                }
                do {
                    let (data, resp) = try await URLSession.shared.data(for: req)
                    guard !waiter.isResolved else { return }
                    let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    waiter.pollErrorsInARow = 0
                    if status == 200 {
                        if record.kind.isRestorable {
                            self.store.markCompleted(id: record.id, data: data)
                        } else {
                            self.store.remove(id: record.id)
                        }
                        self.resolveResume(id: record.id, result: .success(data))
                        return
                    }
                    if status == 404 { waiter.notFoundCount += 1 } else { waiter.notFoundCount = 0 }
                    if status == 502 || status == 503 || status == 504 {
                        waiter.transientErrorsInARow += 1
                    } else {
                        waiter.transientErrorsInARow = 0
                    }
                    let decision = AnswerLogic.pollDecision(
                        statusCode: status,
                        hasPhotos: true,
                        initialError: .other,
                        hasRetriedPost: true,
                        postOpen: false,
                        notFoundCount: waiter.notFoundCount,
                        transientErrorsInARow: waiter.transientErrorsInARow,
                        elapsed: Date().timeIntervalSince(record.started),
                        postTimeout: 0,
                        inBackground: false
                    )
                    switch decision {
                    case .waitAgain:
                        waiter.sawWorking202 = true
                        continue
                    case .retryPoll:
                        try? await Task.sleep(nanoseconds: AnswerLogic.pollRetryDelayNanoseconds(
                            statusCode: status, transientErrorsInARow: waiter.transientErrorsInARow
                        ))
                        continue
                    case .done(let finalStatus):
                        self.store.remove(id: record.id)
                        if AnswerLogic.shouldDelete(statusCode: finalStatus, reachedServer: true, cancelled: false) {
                            self.sendDelete(id: record.id)
                        }
                        self.resolveResume(id: record.id, result: .failure(ServerAPI.failure(forStatusCode: finalStatus)))
                        return
                    case .fail(let reason):
                        self.store.remove(id: record.id)
                        if AnswerLogic.shouldDelete(statusCode: status, reachedServer: true, cancelled: false) {
                            self.sendDelete(id: record.id)
                        }
                        self.resolveResume(
                            id: record.id,
                            result: .failure(reason == .busy ? ServerAPI.Failure.busy : ServerAPI.Failure.unreachable)
                        )
                        return
                    case .retryPostSameID:
                        return
                    }
                } catch {
                    if Task.isCancelled { return }
                    guard !waiter.isResolved else { return }
                    let rawKind = AnswerErrorKind(error: error)
                    let errKind: AnswerErrorKind = rawKind == .cancelled ? .networkConnectionLost : rawKind
                    waiter.pollErrorsInARow += 1
                    switch AnswerLogic.pollErrorDecision(
                        error: errKind,
                        elapsed: Date().timeIntervalSince(record.started),
                        sawWorking202: waiter.sawWorking202,
                        initialError: .other,
                        errorsInARow: waiter.pollErrorsInARow
                    ) {
                    case .retryPoll:
                        try? await Task.sleep(nanoseconds: AnswerLogic.pollErrorDelayNanoseconds)
                        continue
                    case .fail(let reason):
                        self.store.remove(id: record.id)
                        self.sendDelete(id: record.id)
                        self.resolveResume(id: record.id, result: .failure(reason == .busy ? ServerAPI.Failure.busy : ServerAPI.Failure.unreachable))
                        return
                    }
                }
            }
        }
    }

    private func resolveResume(id: String, result: Result<Data, Error>) {
        guard let waiter = resumeWaiters[id], !waiter.isResolved else { return }
        waiter.isResolved = true
        waiter.resolvedResult = result
        waiter.pollTask?.cancel()
        waiter.pollTask = nil
        AnswerBackgroundSession.shared.cancelDownload(id: id)
        let conts = waiter.continuations
        waiter.continuations.removeAll()
        for cont in conts.values {
            cont.resume(returning: result)
        }
        resumeWaiters[id] = nil
    }

    private func detachOrCancelResume(id: String, token: UUID, cancelServer: Bool) {
        if cancelServer {
            cancelResume(id: id)
            return
        }
        guard let waiter = resumeWaiters[id], let cont = waiter.continuations.removeValue(forKey: token) else { return }
        cont.resume(returning: .failure(CancellationError()))
    }

    private func cancelResume(id: String) {
        if let waiter = resumeWaiters.removeValue(forKey: id) {
            waiter.isResolved = true
            waiter.resolvedResult = .failure(CancellationError())
            waiter.pollTask?.cancel()
            waiter.pollTask = nil
            let conts = waiter.continuations
            waiter.continuations.removeAll()
            for cont in conts.values {
                cont.resume(returning: .failure(CancellationError()))
            }
        }
        AnswerBackgroundSession.shared.cancelDownload(id: id)
        store.remove(id: id)
        sendDelete(id: id)
    }

    private func sendDelete(id: String) {
        guard !isTesting, var req = ServerConfig.request("v1/answers/\(id)", method: "DELETE") else { return }
        req.timeoutInterval = 10
        let request = req
        Task.detached(priority: .utility) {
            _ = try? await URLSession.shared.data(for: request)
        }
    }
}
