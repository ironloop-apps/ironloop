import Foundation
import UIKit
import UserNotifications

/// Local notification shown when an AI answer finishes while Ironloop is not in front.
enum AnswerNotifier {
    static let prefix = "answer-"
    static let readyID = "answer-ready"

    private static var isTesting: Bool { ProcessInfo.processInfo.arguments.contains("-uiTesting") }

    @MainActor
    static func notifyIfReady(kind: AnswerKind, id: String, statusCode: Int, alreadyNotified: Bool) async -> Bool {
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
            alreadyNotified: alreadyNotified
        ) else { return false }

        let pending = await center.pendingNotificationRequests()
        let others = pending.filter { !$0.identifier.hasPrefix(prefix) }
        let plan = ReminderPlan.swapPlan(
            prefix: prefix,
            capturePrefix: CaptureNotifier.prefix,
            restID: RestNotifier.id,
            others: others.map { ReminderPlan.OtherRequest(id: $0.identifier, fireAt: nextDate($0)) },
            requestCount: 1
        )
        if !plan.evictCaptureIDs.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: plan.evictCaptureIDs)
        }
        guard plan.keepCount > 0 else { return false }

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
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            let ids = requests.map(\.identifier).filter { $0.hasPrefix(prefix) }
            if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
        }
        center.getDeliveredNotifications { delivered in
            let ids = delivered.map(\.request.identifier).filter { $0.hasPrefix(prefix) }
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    private static func nextDate(_ request: UNNotificationRequest) -> Date {
        if let cal = request.trigger as? UNCalendarNotificationTrigger {
            return cal.nextTriggerDate() ?? .distantFuture
        }
        if let interval = request.trigger as? UNTimeIntervalNotificationTrigger {
            return interval.nextTriggerDate() ?? .distantFuture
        }
        return .distantFuture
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
        config.timeoutIntervalForResource = AnswerLogic.maxWaitDuration + 30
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
        self.completionHandler = completionHandler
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
        currentSession.getTasksWithCompletionHandler { _, _, downloads in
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
        existing?.getTasksWithCompletionHandler { _, _, downloads in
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
        guard let id = Self.answerID(of: downloadTask) else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode
        // URLSession deletes the temporary file as soon as this delegate returns, so read it synchronously.
        let data = try? Data(contentsOf: location)
        beginWork()
        Task { @MainActor in
            defer { AnswerBackgroundSession.shared.endWork() }
            await AnswerCenter.shared.handleBackgroundResult(id: id, statusCode: status, data: data, error: nil)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let error, let id = Self.answerID(of: task) else { return }
        let status = (task.response as? HTTPURLResponse)?.statusCode
        beginWork()
        Task { @MainActor in
            defer { AnswerBackgroundSession.shared.endWork() }
            await AnswerCenter.shared.handleBackgroundResult(id: id, statusCode: status, data: nil, error: error)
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
        var requestSent = false
        var initialError: AnswerErrorKind = .other
        var hasRetriedPost = false
        var sawWorking202 = false
        var notified = false
        var isResolved = false
        var waitingForID = false
        var earlyResult: WaitOutcome?
        var postTask: Task<(Data, URLResponse), Error>?
        var pollTask: Task<Void, Never>?
        var continuation: CheckedContinuation<WaitOutcome, Never>?

        init(id: String, kind: AnswerKind, hasPhotos: Bool, started: Date, postTimeout: TimeInterval, basePostRequest: URLRequest) {
            self.id = id
            self.kind = kind
            self.hasPhotos = hasPhotos
            self.started = started
            self.postTimeout = postTimeout
            self.basePostRequest = basePostRequest
        }
    }

    private final class ResumeWaiter {
        var continuation: CheckedContinuation<Result<Data, Error>, Never>?
        var pollTask: Task<Void, Never>?
        var isResolved = false
        var sawWorking202 = false
    }

    private let store = AnswerRecordStore.defaultStore()
    private var calls: [String: ActiveCall] = [:]
    private var resumeWaiters: [String: ResumeWaiter] = [:]
    private var observers: [NSObjectProtocol] = []
    /// Handed over while the app was away. Kept on disk until it is in front again, in case iOS
    /// ends it before the answer was seen.
    private var deliveredAway: Set<String> = []

    private var isTesting: Bool { ProcessInfo.processInfo.arguments.contains("-uiTesting") }

    private init() {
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

    // MARK: Persistence helpers for views

    func pruneExpired() {
        guard !isTesting else { return }
        store.prune()
    }

    func takeFinished(kind: AnswerKind) -> AnswerRecord? {
        guard !isTesting else { return nil }
        return store.takeFinished(kind: kind)
    }

    func inProgress(kind: AnswerKind) -> AnswerRecord? {
        guard !isTesting else { return nil }
        guard let record = store.inProgress(kind: kind) else { return nil }
        // Already running in this process; no need to resume separately.
        if calls[record.id] != nil { return nil }
        return record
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
        postTimeout: TimeInterval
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
            basePostRequest: request
        )
        calls[answerID] = call
        store.save(AnswerRecord(id: answerID, kind: kind, started: started, question: question))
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

        do {
            let (data, resp) = try await withTaskCancellationHandler {
                try await postTask.value
            } onCancel: {
                postTask.cancel()
                Task { @MainActor in AnswerCenter.shared.cancelCall(id: answerID) }
            }
            try Task.checkCancellation()
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            return try await finalizeCall(id: answerID, outcome: .response(status, data))
        } catch {
            try Task.checkCancellation()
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

    /// Resumes waiting for a restorable record after the app was terminated and reopened.
    func resume(record: AnswerRecord) async throws -> Data {
        try Task.checkCancellation()
        if let existing = store.record(id: record.id), let data = existing.responseData {
            store.remove(id: record.id)
            return data
        }

        let waiter = ResumeWaiter()
        resumeWaiters[record.id] = waiter
        defer { resumeWaiters[record.id] = nil }

        let result: Result<Data, Error> = await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                if waiter.isResolved {
                    if let existing = store.record(id: record.id), let data = existing.responseData {
                        store.remove(id: record.id)
                        cont.resume(returning: .success(data))
                    } else {
                        cont.resume(returning: .failure(ServerAPI.Failure.unreachable))
                    }
                    return
                }
                waiter.continuation = cont
                if UIApplication.shared.applicationState == .background {
                    AnswerBackgroundSession.shared.startDownload(id: record.id)
                } else {
                    startResumePoll(record: record, waiter: waiter)
                }
            }
        } onCancel: {
            Task { @MainActor in AnswerCenter.shared.cancelResume(id: record.id) }
        }

        switch result {
        case .success(let data):
            store.remove(id: record.id)
            return data
        case .failure(let error):
            throw error
        }
    }

    // MARK: Lifecycle

    private func markRequestSent(id: String) {
        guard let call = calls[id], !call.isResolved else { return }
        call.requestSent = true
        if UIApplication.shared.applicationState == .background {
            AnswerBackgroundSession.shared.startDownload(id: id)
        }
    }

    private func appDidEnterBackground() {
        for call in calls.values where !call.isResolved && (call.requestSent || call.waitingForID) {
            AnswerBackgroundSession.shared.startDownload(id: call.id)
        }
        for id in resumeWaiters.keys {
            AnswerBackgroundSession.shared.startDownload(id: id)
        }
    }

    private func appDidBecomeActive() {
        for id in deliveredAway { store.remove(id: id) }
        deliveredAway = []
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
                    AnswerBackgroundSession.shared.startDownload(id: call.id)
                } else {
                    startForegroundPoll(call: call)
                }
            }
        } onCancel: {
            Task { @MainActor in AnswerCenter.shared.cancelCall(id: call.id) }
        }
    }

    private func startForegroundPoll(call: ActiveCall) {
        call.pollTask?.cancel()
        call.pollTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var errors = 0
            while !Task.isCancelled, !call.isResolved {
                if UIApplication.shared.applicationState == .background {
                    AnswerBackgroundSession.shared.startDownload(id: call.id)
                    call.pollTask = nil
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
                    let elapsed = Date().timeIntervalSince(call.started)
                    switch AnswerLogic.pollDecision(
                        statusCode: status,
                        hasPhotos: call.hasPhotos,
                        initialError: call.initialError,
                        hasRetriedPost: call.hasRetriedPost,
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
                    case .retryPostSameID(let left):
                        call.hasRetriedPost = true
                        let outcome = await self.performPostRetryOutcome(call: call, timeoutLeft: left)
                        self.resolveWait(call: call, outcome: outcome)
                        return
                    case .fail(let reason):
                        self.resolveWait(call: call, outcome: .failure(reason))
                        return
                    }
                } catch {
                    if Task.isCancelled || AnswerErrorKind(error: error) == .cancelled {
                        return
                    }
                    guard !call.isResolved else { return }
                    let elapsed = Date().timeIntervalSince(call.started)
                    errors += 1
                    switch AnswerLogic.pollErrorDecision(
                        error: AnswerErrorKind(error: error),
                        elapsed: elapsed,
                        sawWorking202: call.sawWorking202,
                        initialError: call.initialError,
                        errorsInARow: errors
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
        call?.isResolved = true
        call?.postTask?.cancel()
        call?.postTask = nil
        call?.pollTask?.cancel()
        call?.pollTask = nil
        AnswerBackgroundSession.shared.cancelDownload(id: id)
        if case .response(200, let data) = outcome, let call, call.kind.isRestorable,
           UIApplication.shared.applicationState == .background {
            store.markCompleted(id: id, data: data)
            deliveredAway.insert(id)
        } else {
            store.remove(id: id)
        }

        switch outcome {
        case .response(let status, let data):
            if let call, !call.notified {
                let hold = BackgroundHold("AnswerNotify")
                call.notified = await AnswerNotifier.notifyIfReady(
                    kind: call.kind,
                    id: id,
                    statusCode: status,
                    alreadyNotified: call.notified
                )
                hold.end()
            }
            return (data, status)
        case .failure(let reason):
            switch reason {
            case .cancelled:
                sendDelete(id: id)
                throw CancellationError()
            case .busy:
                throw ServerAPI.Failure.busy
            case .unreachable:
                throw ServerAPI.Failure.unreachable
            }
        }
    }

    private func cancelCall(id: String) {
        let call = calls.removeValue(forKey: id)
        if let call {
            call.isResolved = true
            call.postTask?.cancel()
            call.postTask = nil
            call.pollTask?.cancel()
            call.pollTask = nil
            if let cont = call.continuation {
                call.continuation = nil
                cont.resume(returning: .failure(.cancelled))
            }
        }
        AnswerBackgroundSession.shared.cancelDownload(id: id)
        store.remove(id: id)
        sendDelete(id: id)
    }

    // MARK: Background URLSession Delivery

    func handleBackgroundResult(id: String, statusCode: Int?, data: Data?, error: Error?) async {
        // Case 1: Active in-memory call waiting on `ServerAPI.post`.
        if let call = calls[id] {
            guard !call.isResolved else { return }
            if let error {
                let errKind = AnswerErrorKind(error: error)
                if errKind == .cancelled { return }
                let elapsed = Date().timeIntervalSince(call.started)
                switch AnswerLogic.pollErrorDecision(
                    error: errKind,
                    elapsed: elapsed,
                    sawWorking202: call.sawWorking202,
                    initialError: call.initialError
                ) {
                case .retryPoll:
                    if UIApplication.shared.applicationState == .background {
                        AnswerBackgroundSession.shared.startDownload(id: id)
                    }
                case .fail(let reason):
                    resolveWait(call: call, outcome: .failure(reason))
                }
                return
            }
            guard let statusCode else { return }
            let elapsed = Date().timeIntervalSince(call.started)
            let inBg = UIApplication.shared.applicationState == .background
            switch AnswerLogic.pollDecision(
                statusCode: statusCode,
                hasPhotos: call.hasPhotos,
                initialError: call.initialError,
                hasRetriedPost: call.hasRetriedPost,
                elapsed: elapsed,
                postTimeout: call.postTimeout,
                inBackground: inBg
            ) {
            case .done(let finalStatus):
                resolveWait(call: call, outcome: .response(finalStatus, data ?? Data()))
            case .waitAgain:
                call.sawWorking202 = true
                if inBg { AnswerBackgroundSession.shared.startDownload(id: id) }
            case .retryPostSameID(let left):
                call.hasRetriedPost = true
                let hold = BackgroundHold("ClaudeRetry")
                let outcome = await performPostRetryOutcome(call: call, timeoutLeft: left)
                hold.end()
                resolveWait(call: call, outcome: outcome)
            case .fail(let reason):
                resolveWait(call: call, outcome: .failure(reason))
            }
            return
        }

        // Case 2: App was terminated and woken in background (or resumed via `resume(record:)`).
        guard let record = store.record(id: id) else { return }
        if let error {
            let errKind = AnswerErrorKind(error: error)
            if errKind == .cancelled { return }
            let waiter = resumeWaiters[id]
            switch AnswerLogic.pollErrorDecision(
                error: errKind,
                elapsed: Date().timeIntervalSince(record.started),
                sawWorking202: waiter?.sawWorking202 ?? false,
                initialError: .other
            ) {
            case .retryPoll:
                if UIApplication.shared.applicationState == .background {
                    AnswerBackgroundSession.shared.startDownload(id: id)
                }
            case .fail(let reason):
                store.remove(id: id)
                resolveResume(id: id, result: .failure(reason == .busy ? ServerAPI.Failure.busy : ServerAPI.Failure.unreachable))
            }
            return
        }

        guard let statusCode else { return }
        if statusCode == 202 {
            if AnswerLogic.shouldContinuePolling(record) {
                resumeWaiters[id]?.sawWorking202 = true
                if UIApplication.shared.applicationState == .background {
                    AnswerBackgroundSession.shared.startDownload(id: id)
                }
            } else {
                store.remove(id: id)
                resolveResume(id: id, result: .failure(ServerAPI.Failure.busy))
            }
            return
        }

        if statusCode == 200, let data {
            if let waiter = resumeWaiters[id], !waiter.isResolved {
                waiter.isResolved = true
                waiter.pollTask?.cancel()
                waiter.pollTask = nil
                AnswerBackgroundSession.shared.cancelDownload(id: id)
                store.remove(id: id)
                _ = await AnswerNotifier.notifyIfReady(kind: record.kind, id: id, statusCode: 200, alreadyNotified: false)
                if let cont = waiter.continuation {
                    waiter.continuation = nil
                    cont.resume(returning: .success(data))
                }
            } else {
                store.markCompleted(id: id, data: data)
                _ = await AnswerNotifier.notifyIfReady(kind: record.kind, id: id, statusCode: 200, alreadyNotified: false)
            }
            return
        }

        // 404, 405 or stored error status after app termination: nothing to restore.
        store.remove(id: id)
        let failure: Error = switch statusCode {
        case 401: ServerAPI.Failure.badToken
        case 503: ServerAPI.Failure.busy
        case 422: ServerAPI.Failure.pageUnreadable
        case 404, 405: ServerAPI.Failure.unreachable
        default: ServerAPI.Failure.oddAnswer
        }
        resolveResume(id: id, result: .failure(failure))
    }

    // MARK: Resume Polling (reopened screen while answer still in flight)

    private func startResumePoll(record: AnswerRecord, waiter: ResumeWaiter) {
        waiter.pollTask?.cancel()
        waiter.pollTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var errors = 0
            while !Task.isCancelled, !waiter.isResolved {
                if UIApplication.shared.applicationState == .background {
                    AnswerBackgroundSession.shared.startDownload(id: record.id)
                    waiter.pollTask = nil
                    return
                }
                guard let base = ServerConfig.request("v1/answers/\(record.id)"),
                      let req = AnswerLogic.answerURLRequest(
                        baseRequest: base,
                        id: record.id,
                        wait: AnswerLogic.foregroundPollWaitSeconds,
                        timeout: AnswerLogic.foregroundPollTimeout
                      ) else {
                    self.resolveResume(id: record.id, result: .failure(ServerAPI.Failure.unreachable))
                    return
                }
                do {
                    let (data, resp) = try await URLSession.shared.data(for: req)
                    guard !waiter.isResolved else { return }
                    let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    if status == 202 {
                        waiter.sawWorking202 = true
                        if AnswerLogic.shouldContinuePolling(record) { continue }
                        self.store.remove(id: record.id)
                        self.resolveResume(id: record.id, result: .failure(ServerAPI.Failure.busy))
                        return
                    }
                    self.store.remove(id: record.id)
                    switch status {
                    case 200: self.resolveResume(id: record.id, result: .success(data))
                    case 401: self.resolveResume(id: record.id, result: .failure(ServerAPI.Failure.badToken))
                    case 503: self.resolveResume(id: record.id, result: .failure(ServerAPI.Failure.busy))
                    case 422: self.resolveResume(id: record.id, result: .failure(ServerAPI.Failure.pageUnreadable))
                    case 404, 405: self.resolveResume(id: record.id, result: .failure(ServerAPI.Failure.unreachable))
                    default: self.resolveResume(id: record.id, result: .failure(ServerAPI.Failure.oddAnswer))
                    }
                    return
                } catch {
                    if Task.isCancelled || AnswerErrorKind(error: error) == .cancelled { return }
                    guard !waiter.isResolved else { return }
                    errors += 1
                    switch AnswerLogic.pollErrorDecision(
                        error: AnswerErrorKind(error: error),
                        elapsed: Date().timeIntervalSince(record.started),
                        sawWorking202: waiter.sawWorking202,
                        initialError: .other,
                        errorsInARow: errors
                    ) {
                    case .retryPoll:
                        try? await Task.sleep(nanoseconds: AnswerLogic.pollErrorDelayNanoseconds)
                        continue
                    case .fail(let reason):
                        self.store.remove(id: record.id)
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
        waiter.pollTask?.cancel()
        waiter.pollTask = nil
        AnswerBackgroundSession.shared.cancelDownload(id: id)
        if let cont = waiter.continuation {
            waiter.continuation = nil
            cont.resume(returning: result)
        }
    }

    private func cancelResume(id: String) {
        if let waiter = resumeWaiters.removeValue(forKey: id) {
            waiter.isResolved = true
            waiter.pollTask?.cancel()
            waiter.pollTask = nil
            if let cont = waiter.continuation {
                waiter.continuation = nil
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
        Task.detached(priority: .utility) {
            _ = try? await URLSession.shared.data(for: req)
        }
    }
}
