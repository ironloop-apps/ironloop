import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import Ironloop

final class AnswerLogicTests: XCTestCase {
    // MARK: - Initial POST error decisions

    func testInitialErrorAfterRequestSentFetchesByIDForAllFourCodes() {
        let codes: [AnswerErrorKind] = [.networkConnectionLost, .timedOut, .notConnectedToInternet, .cannotConnectToHost]
        for code in codes {
            let decision = AnswerLogic.initialDecision(
                error: code,
                requestWasSent: true,
                hasPhotos: false,
                elapsed: 12,
                postTimeout: 95
            )
            XCTAssertEqual(decision, .fetchByID, "expected fetchByID for \(code)")

            let withPhotos = AnswerLogic.initialDecision(
                error: code,
                requestWasSent: true,
                hasPhotos: true,
                elapsed: 12,
                postTimeout: 95
            )
            XCTAssertEqual(withPhotos, .fetchByID, "photos must also fetch by id for \(code)")
        }
    }

    func testInitialErrorAfterRequestSentPastFourMinutesFails() {
        XCTAssertEqual(
            AnswerLogic.initialDecision(error: .timedOut, requestWasSent: true, hasPhotos: false, elapsed: 1800, postTimeout: 95),
            .fail(.busy)
        )
        XCTAssertEqual(
            AnswerLogic.initialDecision(error: .networkConnectionLost, requestWasSent: true, hasPhotos: true, elapsed: 1805, postTimeout: 95),
            .fail(.unreachable)
        )
    }

    func testInitialErrorBeforeRequestSentDoesNotHangFourMinutes() {
        XCTAssertEqual(
            AnswerLogic.initialDecision(error: .notConnectedToInternet, requestWasSent: false, hasPhotos: false, elapsed: 0.1, postTimeout: 95),
            .fail(.unreachable)
        )
        XCTAssertEqual(
            AnswerLogic.initialDecision(error: .cannotConnectToHost, requestWasSent: false, hasPhotos: false, elapsed: 0.1, postTimeout: 95),
            .fail(.unreachable)
        )
        XCTAssertEqual(
            AnswerLogic.initialDecision(error: .timedOut, requestWasSent: false, hasPhotos: false, elapsed: 95, postTimeout: 95),
            .fail(.busy)
        )
        XCTAssertEqual(
            AnswerLogic.initialDecision(error: .networkConnectionLost, requestWasSent: false, hasPhotos: false, elapsed: 20, postTimeout: 95),
            .retrySameID(timeoutLeft: 75)
        )
        XCTAssertEqual(
            AnswerLogic.initialDecision(error: .networkConnectionLost, requestWasSent: false, hasPhotos: true, elapsed: 20, postTimeout: 95),
            .fail(.unreachable)
        )
        XCTAssertEqual(
            AnswerLogic.initialDecision(error: .cancelled, requestWasSent: true, hasPhotos: false, elapsed: 5, postTimeout: 95),
            .fail(.cancelled)
        )
    }

    // MARK: - Poll response decisions

    func testPoll202Waits25sInForegroundAnd50sInBackgroundUpToRestoreWindow() {
        XCTAssertLessThanOrEqual(AnswerLogic.foregroundPollWaitSeconds, 50)
        XCTAssertLessThanOrEqual(AnswerLogic.backgroundPollWaitSeconds, 50)
        XCTAssertEqual(AnswerLogic.backgroundPollWaitSeconds, 50)
        XCTAssertEqual(AnswerLogic.backgroundPollTimeout, 70)

        XCTAssertEqual(
            AnswerLogic.pollDecision(
                statusCode: 202, hasPhotos: false, initialError: .networkConnectionLost,
                hasRetriedPost: false, elapsed: 30, postTimeout: 95, inBackground: false
            ),
            .waitAgain(waitSeconds: 25)
        )
        XCTAssertEqual(
            AnswerLogic.pollDecision(
                statusCode: 202, hasPhotos: true, initialError: .timedOut,
                hasRetriedPost: false, elapsed: 120, postTimeout: 180, inBackground: true
            ),
            .waitAgain(waitSeconds: 50)
        )
        // Past 240 s the server still holds the job up to the 30-minute window.
        XCTAssertEqual(
            AnswerLogic.pollDecision(
                statusCode: 202, hasPhotos: true, initialError: .networkConnectionLost,
                hasRetriedPost: false, elapsed: 240, postTimeout: 180, inBackground: false
            ),
            .waitAgain(waitSeconds: 25)
        )
        XCTAssertEqual(
            AnswerLogic.pollDecision(
                statusCode: 202, hasPhotos: true, initialError: .networkConnectionLost,
                hasRetriedPost: false, elapsed: 1800, postTimeout: 180, inBackground: false
            ),
            .fail(.busy)
        )
    }

    func testPoll404WhilePostOpenAlwaysRearmsAndNeverRetriesPost() {
        for hasPhotos in [false, true] {
            for count in [1, 2, 5] {
                XCTAssertEqual(
                    AnswerLogic.pollDecision(
                        statusCode: 404, hasPhotos: hasPhotos, initialError: .other,
                        hasRetriedPost: false, postOpen: true, notFoundCount: count,
                        elapsed: 10, postTimeout: 95, inBackground: true
                    ),
                    .retryPoll
                )
            }
        }
        XCTAssertEqual(
            AnswerLogic.pollDecision(
                statusCode: 405, hasPhotos: false, initialError: .other,
                hasRetriedPost: false, postOpen: true, notFoundCount: 1,
                elapsed: 10, postTimeout: 95, inBackground: true
            ),
            .retryPoll
        )
    }

    func testPoll404RequiresTwoMissesBeforeRetryingOrFailing() {
        // First 404 after POST closed waits and retries the GET instead of failing or retrying POST.
        XCTAssertEqual(
            AnswerLogic.pollDecision(
                statusCode: 404, hasPhotos: false, initialError: .networkConnectionLost,
                hasRetriedPost: false, postOpen: false, notFoundCount: 1,
                elapsed: 35, postTimeout: 95, inBackground: false
            ),
            .retryPoll
        )
        XCTAssertEqual(
            AnswerLogic.pollDecision(
                statusCode: 404, hasPhotos: true, initialError: .networkConnectionLost,
                hasRetriedPost: false, postOpen: false, notFoundCount: 1,
                elapsed: 35, postTimeout: 95, inBackground: false
            ),
            .retryPoll
        )
        XCTAssertEqual(AnswerLogic.pollRetryDelayNanoseconds(statusCode: 404), 3_000_000_000)

        // Second 404 acts as confirmed missing.
        XCTAssertEqual(
            AnswerLogic.pollDecision(
                statusCode: 404, hasPhotos: false, initialError: .networkConnectionLost,
                hasRetriedPost: false, postOpen: false, notFoundCount: 2,
                elapsed: 35, postTimeout: 95, inBackground: false
            ),
            .retryPostSameID(timeoutLeft: 60)
        )
        XCTAssertEqual(
            AnswerLogic.pollDecision(
                statusCode: 404, hasPhotos: false, initialError: .networkConnectionLost,
                hasRetriedPost: true, postOpen: false, notFoundCount: 2,
                elapsed: 35, postTimeout: 95, inBackground: false
            ),
            .fail(.unreachable)
        )
        XCTAssertEqual(
            AnswerLogic.pollDecision(
                statusCode: 404, hasPhotos: true, initialError: .networkConnectionLost,
                hasRetriedPost: false, postOpen: false, notFoundCount: 2,
                elapsed: 35, postTimeout: 95, inBackground: false
            ),
            .fail(.unreachable)
        )
        XCTAssertEqual(
            AnswerLogic.pollDecision(
                statusCode: 404, hasPhotos: false, initialError: .timedOut,
                hasRetriedPost: false, postOpen: false, notFoundCount: 2,
                elapsed: 95, postTimeout: 95, inBackground: false
            ),
            .fail(.busy)
        )
    }

    func testPoll5xxRetriesThreeTimesWithOneThreeNineSecondPausesThenFails() {
        // A finished job's 503 is replayed by the GET, so "busy" must show within seconds,
        // however early or late it is.
        for status in [502, 503, 504] {
            for count in 1...3 {
                for elapsed: TimeInterval in [5, 300, 1805] {
                    XCTAssertEqual(
                        AnswerLogic.pollDecision(
                            statusCode: status, hasPhotos: true, initialError: .networkConnectionLost,
                            hasRetriedPost: false, transientErrorsInARow: count,
                            elapsed: elapsed, postTimeout: 95, inBackground: count == 2
                        ),
                        .retryPoll
                    )
                }
            }
            XCTAssertEqual(AnswerLogic.pollRetryDelayNanoseconds(statusCode: status), 1_000_000_000)
            XCTAssertEqual(AnswerLogic.pollRetryDelayNanoseconds(statusCode: status, transientErrorsInARow: 1), 1_000_000_000)
            XCTAssertEqual(AnswerLogic.pollRetryDelayNanoseconds(statusCode: status, transientErrorsInARow: 2), 3_000_000_000)
            XCTAssertEqual(AnswerLogic.pollRetryDelayNanoseconds(statusCode: status, transientErrorsInARow: 3), 9_000_000_000)
        }
        for elapsed: TimeInterval in [5, 50] {
            XCTAssertEqual(
                AnswerLogic.pollDecision(
                    statusCode: 502, hasPhotos: true, initialError: .networkConnectionLost,
                    hasRetriedPost: false, transientErrorsInARow: 4,
                    elapsed: elapsed, postTimeout: 95, inBackground: false
                ),
                .fail(.unreachable)
            )
            XCTAssertEqual(
                AnswerLogic.pollDecision(
                    statusCode: 503, hasPhotos: true, initialError: .networkConnectionLost,
                    hasRetriedPost: false, transientErrorsInARow: 4,
                    elapsed: elapsed, postTimeout: 95, inBackground: true
                ),
                .fail(.busy)
            )
            XCTAssertEqual(
                AnswerLogic.pollDecision(
                    statusCode: 504, hasPhotos: false, initialError: .other,
                    hasRetriedPost: false, postOpen: true, transientErrorsInARow: 4,
                    elapsed: elapsed, postTimeout: 95, inBackground: false
                ),
                .fail(.busy)
            )
        }
        // Other retry delays are unchanged.
        XCTAssertEqual(AnswerLogic.pollRetryDelayNanoseconds(statusCode: 404, transientErrorsInARow: 3), 3_000_000_000)
        XCTAssertEqual(AnswerLogic.pollRetryDelayNanoseconds(statusCode: 405), 1_000_000_000)
    }

    func testBackgroundNotFoundLoopWhilePostOpenStopsAfterFive() {
        for count in 1...4 {
            XCTAssertTrue(AnswerLogic.rearmsAfterNotFoundWhilePostOpen(count))
        }
        XCTAssertFalse(AnswerLogic.rearmsAfterNotFoundWhilePostOpen(5))
        XCTAssertFalse(AnswerLogic.rearmsAfterNotFoundWhilePostOpen(6))
    }

    func testBackgroundErrorsAnd404sAreIgnoredWhileTheForegroundPollRuns() {
        // Active with the foreground poll running: transport errors and 404s from a leftover background GET don't count.
        XCTAssertTrue(AnswerLogic.ignoresBackgroundResult(appActive: true, foregroundPollRunning: true, statusCode: nil, isError: true))
        XCTAssertTrue(AnswerLogic.ignoresBackgroundResult(appActive: true, foregroundPollRunning: true, statusCode: 404, isError: false))
        XCTAssertTrue(AnswerLogic.ignoresBackgroundResult(appActive: true, foregroundPollRunning: true, statusCode: 200, isError: true))
        // An answer, a 202 or a 5xx still counts.
        for status in [200, 202, 422, 503] {
            XCTAssertFalse(AnswerLogic.ignoresBackgroundResult(appActive: true, foregroundPollRunning: true, statusCode: status, isError: false))
        }
        // In the background, or with no foreground poll, the background GET is the one that decides.
        XCTAssertFalse(AnswerLogic.ignoresBackgroundResult(appActive: false, foregroundPollRunning: true, statusCode: 404, isError: false))
        XCTAssertFalse(AnswerLogic.ignoresBackgroundResult(appActive: false, foregroundPollRunning: true, statusCode: nil, isError: true))
        XCTAssertFalse(AnswerLogic.ignoresBackgroundResult(appActive: true, foregroundPollRunning: false, statusCode: 404, isError: false))
        XCTAssertFalse(AnswerLogic.ignoresBackgroundResult(appActive: true, foregroundPollRunning: false, statusCode: nil, isError: true))
    }

    func testRelaunchedAppDiscardsUnwaitedNonRestorableAnswersAtOnce() {
        for kind in [AnswerKind.labReport, .mealRead, .mealChoice, .recipe, .mealPlanSlot, .medicineScan, .captureSort] {
            XCTAssertEqual(AnswerLogic.unwaitedDecision(kind: kind, hasWaiter: false, statusCode: 202), .discard(sendDelete: true))
            XCTAssertEqual(AnswerLogic.unwaitedDecision(kind: kind, hasWaiter: false, statusCode: 503), .discard(sendDelete: true))
            XCTAssertEqual(AnswerLogic.unwaitedDecision(kind: kind, hasWaiter: false, statusCode: nil), .discard(sendDelete: true))
            // Finished: nothing left to cancel on the server.
            XCTAssertEqual(AnswerLogic.unwaitedDecision(kind: kind, hasWaiter: false, statusCode: 200), .discard(sendDelete: false))
            XCTAssertEqual(AnswerLogic.unwaitedDecision(kind: kind, hasWaiter: true, statusCode: 202), .carryOn)
        }
        // Ask and meal plans are kept for the screen that reopens.
        for kind in [AnswerKind.ask, .mealPlan] {
            for waiting in [false, true] {
                XCTAssertEqual(AnswerLogic.unwaitedDecision(kind: kind, hasWaiter: waiting, statusCode: 202), .carryOn)
                XCTAssertEqual(AnswerLogic.unwaitedDecision(kind: kind, hasWaiter: waiting, statusCode: 200), .carryOn)
            }
        }
    }

    /// What you said is still wanted when the app was closed on it, without a notice of its own.
    func testWhatWasSaidIsWaitedForAfterARelaunch() {
        for status in [200, 202, 503] {
            XCTAssertEqual(AnswerLogic.unwaitedDecision(kind: .say, hasWaiter: false, statusCode: status), .carryOn)
        }
        XCTAssertFalse(AnswerKind.say.shouldNotify)
        XCTAssertFalse(AnswerKind.say.isRestorable)
    }

    func testAnOlderServerSaysItDoesntKnowThePath() {
        for (status, want) in [(404, ServerAPI.Failure.notThere), (405, .notThere), (502, .oddAnswer), (503, .busy), (401, .badToken)] {
            XCTAssertThrowsError(try ServerAPI.decodeResponse(data: Data(), statusCode: status) as SayRead) { XCTAssertEqual($0 as? ServerAPI.Failure, want) }
        }
    }

    func testOlderServer405KeepsPreviousBehaviour() {
        XCTAssertEqual(
            AnswerLogic.pollDecision(
                statusCode: 405, hasPhotos: false, initialError: .timedOut,
                hasRetriedPost: false, elapsed: 95, postTimeout: 95, inBackground: false
            ),
            .fail(.busy)
        )
        XCTAssertEqual(
            AnswerLogic.pollDecision(
                statusCode: 405, hasPhotos: false, initialError: .networkConnectionLost,
                hasRetriedPost: false, elapsed: 30, postTimeout: 95, inBackground: false
            ),
            .retryPostSameID(timeoutLeft: 65)
        )
        XCTAssertEqual(
            AnswerLogic.pollDecision(
                statusCode: 405, hasPhotos: false, initialError: .notConnectedToInternet,
                hasRetriedPost: false, elapsed: 30, postTimeout: 95, inBackground: false
            ),
            .fail(.unreachable)
        )
    }

    func testPollStoredTerminalStatusesReturnDone() {
        for status in [200, 401, 422, 500] {
            XCTAssertEqual(
                AnswerLogic.pollDecision(
                    statusCode: status, hasPhotos: true, initialError: .networkConnectionLost,
                    hasRetriedPost: false, elapsed: 50, postTimeout: 95, inBackground: false
                ),
                .done(statusCode: status)
            )
        }
    }

    func testPollTransportErrorsRetryWithinFourMinutes() {
        XCTAssertEqual(
            AnswerLogic.pollErrorDecision(error: .notConnectedToInternet, elapsed: 60, sawWorking202: false, initialError: .networkConnectionLost),
            .retryPoll
        )
        XCTAssertEqual(
            AnswerLogic.pollErrorDecision(error: .timedOut, elapsed: 245, sawWorking202: true, initialError: .networkConnectionLost),
            .fail(.busy)
        )
        XCTAssertEqual(
            AnswerLogic.pollErrorDecision(error: .notConnectedToInternet, elapsed: 245, sawWorking202: false, initialError: .networkConnectionLost),
            .fail(.unreachable)
        )
        XCTAssertEqual(
            AnswerLogic.pollErrorDecision(error: .cancelled, elapsed: 10, sawWorking202: false, initialError: .networkConnectionLost),
            .fail(.cancelled)
        )
    }

    // MARK: - Notifications

    func testNotificationGating() {
        XCTAssertTrue(AnswerLogic.shouldNotify(
            kind: .ask, statusCode: 200, isAppInFront: false, isTesting: false, notificationsAllowed: true, alreadyNotified: false
        ))
        XCTAssertFalse(AnswerLogic.shouldNotify(
            kind: .captureSort, statusCode: 200, isAppInFront: false, isTesting: false, notificationsAllowed: true, alreadyNotified: false
        ))
        XCTAssertFalse(AnswerLogic.shouldNotify(
            kind: .mealPlan, statusCode: 200, isAppInFront: true, isTesting: false, notificationsAllowed: true, alreadyNotified: false
        ))
        XCTAssertFalse(AnswerLogic.shouldNotify(
            kind: .mealPlan, statusCode: 200, isAppInFront: false, isTesting: true, notificationsAllowed: true, alreadyNotified: false
        ))
        XCTAssertFalse(AnswerLogic.shouldNotify(
            kind: .mealPlan, statusCode: 200, isAppInFront: false, isTesting: false, notificationsAllowed: false, alreadyNotified: false
        ))
        XCTAssertFalse(AnswerLogic.shouldNotify(
            kind: .mealPlan, statusCode: 200, isAppInFront: false, isTesting: false, notificationsAllowed: true, alreadyNotified: true
        ))
        XCTAssertFalse(AnswerLogic.shouldNotify(
            kind: .labReport, statusCode: 503, isAppInFront: false, isTesting: false, notificationsAllowed: true, alreadyNotified: false
        ))
        XCTAssertFalse(AnswerLogic.shouldNotify(
            kind: .ask, statusCode: 200, isAppInFront: false, isTesting: false, notificationsAllowed: true, alreadyNotified: false,
            notify: false
        ))
        XCTAssertFalse(AnswerLogic.shouldNotify(
            kind: .labReport, statusCode: 200, isAppInFront: false, isTesting: false, notificationsAllowed: true, alreadyNotified: false,
            keptOrWaiting: false
        ))
    }

    func testNotificationLabelsCarryOnlyKindNeverContent() {
        XCTAssertEqual(AnswerKind.ask.notificationBody, "Ask Ironloop")
        XCTAssertEqual(AnswerKind.mealPlan.notificationBody, "Meal plan")
        XCTAssertEqual(AnswerKind.labReport.notificationBody, "Lab report")
        XCTAssertEqual(AnswerKind.ask.openTarget, "ask")
        XCTAssertEqual(AnswerKind.mealPlan.openTarget, "meals")
        XCTAssertEqual(AnswerKind.labReport.openTarget, "health")
    }

    // MARK: - URL Construction

    func testAnswerURLRequestUsesQueryParameterAndPreservesAuth() {
        var base = URLRequest(url: URL(string: "https://example.invalid/v1/answers/abc-123")!)
        base.httpMethod = "POST"
        base.httpBody = Data("{}".utf8)
        base.setValue("Bearer secret", forHTTPHeaderField: "Authorization")

        let req = AnswerLogic.answerURLRequest(baseRequest: base, id: "abc-123", wait: 50, timeout: 70)
        XCTAssertEqual(req?.httpMethod, "GET")
        XCTAssertNil(req?.httpBody)
        XCTAssertEqual(req?.url?.absoluteString, "https://example.invalid/v1/answers/abc-123?wait=50")
        XCTAssertEqual(req?.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
        XCTAssertEqual(req?.timeoutInterval, 70)
    }

    // MARK: - Records & 30-Minute Restoration

    func testRecordStoresQuestionOnlyForAsk() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let ask = AnswerRecord(id: "1", kind: .ask, started: now, question: "How much protein?")
        let plan = AnswerRecord(id: "2", kind: .mealPlan, started: now, question: "Should not be stored")
        XCTAssertEqual(ask.question, "How much protein?")
        XCTAssertNil(plan.question)
    }

    func testPrunesRecordsOlderThanThirtyMinutesAndRestoresOnlyAskAndMealPlan() {
        let base = Date(timeIntervalSince1970: 1_000_000)
        let old = AnswerRecord(id: "old", kind: .ask, started: base, question: "Old", completedAt: base, responseData: Data("{}".utf8))
        let freshAsk = AnswerRecord(id: "ask", kind: .ask, started: base.addingTimeInterval(1500), question: "Fresh",
                                    completedAt: base.addingTimeInterval(1510), responseData: Data("{}".utf8))
        let freshPlan = AnswerRecord(id: "plan", kind: .mealPlan, started: base.addingTimeInterval(1600),
                                     completedAt: base.addingTimeInterval(1620), responseData: Data("{}".utf8))
        let freshLab = AnswerRecord(id: "lab", kind: .labReport, started: base.addingTimeInterval(1600),
                                    completedAt: base.addingTimeInterval(1620), responseData: Data("{}".utf8))

        let checkAt = base.addingTimeInterval(1900) // 1900s > 1800s for `old`, <= 1800s for others
        let pruned = AnswerLogic.pruned([old, freshAsk, freshPlan, freshLab], now: checkAt)
        XCTAssertEqual(pruned.map(\.id), ["ask", "plan", "lab"])
        XCTAssertEqual(AnswerLogic.restorable(pruned, kind: .ask, now: checkAt)?.id, "ask")
        XCTAssertEqual(AnswerLogic.restorable(pruned, kind: .mealPlan, now: checkAt)?.id, "plan")
        XCTAssertNil(AnswerLogic.restorable(pruned, kind: .labReport, now: checkAt))
    }

    func testRecordStorePersistsConsumesAndCleansExpiredRecords() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AnswerRecordStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AnswerRecordStore(fileURL: dir.appendingPathComponent("records.json"))
        let t0 = Date(timeIntervalSince1970: 2_000_000)

        store.save(AnswerRecord(id: "a1", kind: .ask, started: t0, question: "Q1"), now: t0)
        store.save(AnswerRecord(id: "m1", kind: .mealPlan, started: t0), now: t0)
        store.save(AnswerRecord(id: "l1", kind: .labReport, started: t0), now: t0)

        store.markCompleted(id: "a1", data: Data("{\"answer\":\"yes\",\"used\":[]}".utf8), now: t0.addingTimeInterval(10))
        store.markCompleted(id: "m1", data: Data("{\"summary\":\"ok\",\"meals\":[]}".utf8), now: t0.addingTimeInterval(10))
        store.markCompleted(id: "l1", data: Data("{\"lab\":\"x\"}".utf8), now: t0.addingTimeInterval(10))

        // Non-restorable kinds are removed once completed.
        XCTAssertNil(store.record(id: "l1", now: t0.addingTimeInterval(20)))

        // Restoring Ask consumes it once.
        let takenAsk = store.takeFinished(kind: .ask, now: t0.addingTimeInterval(600))
        XCTAssertEqual(takenAsk?.id, "a1")
        XCTAssertEqual(takenAsk?.question, "Q1")
        XCTAssertNil(store.takeFinished(kind: .ask, now: t0.addingTimeInterval(601)))

        // Meal plan expires after 30 minutes.
        XCTAssertNil(store.takeFinished(kind: .mealPlan, now: t0.addingTimeInterval(10 + 1801)))
        XCTAssertTrue(store.load(now: t0.addingTimeInterval(10 + 1801)).isEmpty)
    }

    func testBackAfterALongTimeStillAsksTheServer() {
        XCTAssertEqual(
            AnswerLogic.initialDecision(error: .networkConnectionLost, requestWasSent: true, hasPhotos: true, elapsed: 900, postTimeout: 95),
            .fetchByID
        )
        // the first tries after coming back may fail while the network wakes up
        XCTAssertEqual(
            AnswerLogic.pollErrorDecision(error: .networkConnectionLost, elapsed: 900, sawWorking202: false, initialError: .networkConnectionLost, errorsInARow: 1),
            .retryPoll
        )
        XCTAssertEqual(
            AnswerLogic.pollErrorDecision(error: .networkConnectionLost, elapsed: 900, sawWorking202: false, initialError: .networkConnectionLost, errorsInARow: 6),
            .fail(.unreachable)
        )
        XCTAssertEqual(
            AnswerLogic.pollErrorDecision(error: .networkConnectionLost, elapsed: 1805, sawWorking202: true, initialError: .networkConnectionLost, errorsInARow: 1),
            .fail(.busy)
        )
    }

    // MARK: - 30-Minute Open Record Resume, DELETE & Retry Cache

    func testActiveRecordAndPollingStayOpenAcrossFullThirtyMinutes() {
        let t0 = Date(timeIntervalSince1970: 3_000_000)
        let ask = AnswerRecord(id: "a1", kind: .ask, started: t0, question: "Still running?")
        let lab = AnswerRecord(id: "l1", kind: .labReport, started: t0)
        let finished = AnswerRecord(id: "a2", kind: .ask, started: t0, completedAt: t0.addingTimeInterval(10), responseData: Data("{}".utf8))

        let at600 = t0.addingTimeInterval(600) // past 240 s, inside 1800 s
        XCTAssertEqual(AnswerLogic.activeRecord([ask, lab, finished], kind: .ask, now: at600)?.id, "a1")
        XCTAssertNil(AnswerLogic.activeRecord([ask, lab, finished], kind: .labReport, now: at600))
        XCTAssertTrue(AnswerLogic.shouldContinuePolling(ask, now: at600))

        let at1801 = t0.addingTimeInterval(1801)
        XCTAssertNil(AnswerLogic.activeRecord([ask], kind: .ask, now: at1801))
        XCTAssertFalse(AnswerLogic.shouldContinuePolling(ask, now: at1801))
    }

    func testResumeUsesWaitZeroOncePast240SecondsThenNormalLongPoll() {
        XCTAssertEqual(AnswerLogic.pollWaitSeconds(elapsed: 60, isFirstResumePoll: true, inBackground: false), 25)
        XCTAssertEqual(AnswerLogic.pollWaitSeconds(elapsed: 300, isFirstResumePoll: true, inBackground: false), 0)
        XCTAssertEqual(AnswerLogic.pollWaitSeconds(elapsed: 300, isFirstResumePoll: false, inBackground: false), 25)
        XCTAssertEqual(AnswerLogic.pollWaitSeconds(elapsed: 300, isFirstResumePoll: false, inBackground: true), 50)
    }

    func testShouldDeleteSendsDeleteWheneverReachedServerEndsWithout200() {
        XCTAssertFalse(AnswerLogic.shouldDelete(statusCode: 200, reachedServer: true, cancelled: false))
        XCTAssertTrue(AnswerLogic.shouldDelete(statusCode: nil, reachedServer: false, cancelled: true))
        XCTAssertTrue(AnswerLogic.shouldDelete(statusCode: nil, reachedServer: true, cancelled: false))
        XCTAssertFalse(AnswerLogic.shouldDelete(statusCode: nil, reachedServer: false, cancelled: false))
        XCTAssertTrue(AnswerLogic.shouldDelete(statusCode: 500, reachedServer: true, cancelled: false))
        XCTAssertTrue(AnswerLogic.shouldDelete(statusCode: 422, reachedServer: false, cancelled: false))
        XCTAssertTrue(AnswerLogic.shouldDelete(statusCode: 404, reachedServer: true, cancelled: false))
        XCTAssertFalse(AnswerLogic.shouldDelete(statusCode: 404, reachedServer: false, cancelled: false))
    }

    func testRetryCacheReusesLastIDWithinThirtyMinutesAndClearsOnSuccess() {
        var cache = AnswerRetryCache()
        let sig1 = AnswerLogic.requestSignature(path: "v1/scan/lab", body: Data("img1".utf8))
        let sig2 = AnswerLogic.requestSignature(path: "v1/scan/lab", body: Data("img2".utf8))
        XCTAssertNotEqual(sig1, sig2)

        let t0 = Date(timeIntervalSince1970: 4_000_000)
        let first = cache.idForAttempt(key: sig1, now: t0) { "id-1" }
        XCTAssertEqual(first.id, "id-1")
        cache.recordFailure(key: sig1, id: first.id, started: first.started, now: t0.addingTimeInterval(60))

        // Try again 10 minutes later reuses id-1 and preserves original started timestamp.
        let retry = cache.idForAttempt(key: sig1, now: t0.addingTimeInterval(600)) { "id-2" }
        XCTAssertEqual(retry.id, "id-1")
        XCTAssertEqual(retry.started, t0)

        // Different request gets a new id.
        let other = cache.idForAttempt(key: sig2, now: t0.addingTimeInterval(600)) { "id-other" }
        XCTAssertEqual(other.id, "id-other")

        // Past 30 minutes it expires and generates a fresh id.
        let expired = cache.idForAttempt(key: sig1, now: t0.addingTimeInterval(1800)) { "id-3" }
        XCTAssertEqual(expired.id, "id-3")

        // Clearing on 200 forces a fresh id next time.
        cache.recordFailure(key: sig1, id: "id-4", started: t0.addingTimeInterval(2000), now: t0.addingTimeInterval(2010))
        cache.clear(key: sig1)
        let afterClear = cache.idForAttempt(key: sig1, now: t0.addingTimeInterval(2020)) { "id-5" }
        XCTAssertEqual(afterClear.id, "id-5")
    }

    func testEndPlanKeepsTheIDOnlyWhenTheServerNeverAnswered() {
        // No answer (transport failure): keep the id for "Try again" and don't DELETE it.
        XCTAssertEqual(
            AnswerLogic.endPlan(answeredStatus: nil, reachedServer: true, cancelled: false, hasRetryKey: true),
            AnswerEndPlan(keepForRetry: true, sendDelete: false)
        )
        XCTAssertEqual(
            AnswerLogic.endPlan(answeredStatus: nil, reachedServer: false, cancelled: false, hasRetryKey: true),
            AnswerEndPlan(keepForRetry: true, sendDelete: false)
        )
        // Without a retry key nothing can be kept: delete as before.
        XCTAssertEqual(
            AnswerLogic.endPlan(answeredStatus: nil, reachedServer: true, cancelled: false, hasRetryKey: false),
            AnswerEndPlan(keepForRetry: false, sendDelete: true)
        )
        XCTAssertEqual(
            AnswerLogic.endPlan(answeredStatus: nil, reachedServer: false, cancelled: false, hasRetryKey: false),
            AnswerEndPlan(keepForRetry: false, sendDelete: false)
        )
        // The server answered: the next try is a new run, and the id is deleted as before.
        for status in [500, 503, 422, 202] {
            XCTAssertEqual(
                AnswerLogic.endPlan(answeredStatus: status, reachedServer: true, cancelled: false, hasRetryKey: true),
                AnswerEndPlan(keepForRetry: false, sendDelete: true)
            )
        }
        XCTAssertEqual(
            AnswerLogic.endPlan(answeredStatus: 404, reachedServer: false, cancelled: false, hasRetryKey: true),
            AnswerEndPlan(keepForRetry: false, sendDelete: false)
        )
        XCTAssertEqual(
            AnswerLogic.endPlan(answeredStatus: 404, reachedServer: true, cancelled: false, hasRetryKey: true),
            AnswerEndPlan(keepForRetry: false, sendDelete: true)
        )
        // Delivered: nothing kept, nothing deleted. Cancelled: deleted, never kept.
        XCTAssertEqual(
            AnswerLogic.endPlan(answeredStatus: 200, reachedServer: true, cancelled: false, hasRetryKey: true),
            AnswerEndPlan(keepForRetry: false, sendDelete: false)
        )
        XCTAssertEqual(
            AnswerLogic.endPlan(answeredStatus: nil, reachedServer: false, cancelled: true, hasRetryKey: true),
            AnswerEndPlan(keepForRetry: false, sendDelete: true)
        )
    }

    func testRetryCacheHandsAKeptIDOutOnceAndReportsIDsItDrops() {
        var cache = AnswerRetryCache()
        let t0 = Date(timeIntervalSince1970: 5_000_000)
        XCTAssertEqual(cache.recordFailure(key: "k", id: "id-1", started: t0, now: t0.addingTimeInterval(10)), [])

        // Single-use: the first call gets id-1, a second call with the same body at the same time gets a fresh id.
        XCTAssertEqual(cache.idForAttempt(key: "k", now: t0.addingTimeInterval(60)) { "id-2" }.id, "id-1")
        XCTAssertEqual(cache.idForAttempt(key: "k", now: t0.addingTimeInterval(61)) { "id-3" }.id, "id-3")

        // Both fail without an answer: the later one replaces the earlier, which is reported for DELETE.
        XCTAssertEqual(cache.recordFailure(key: "k", id: "id-3", started: t0.addingTimeInterval(61), now: t0.addingTimeInterval(90)), [])
        XCTAssertEqual(cache.recordFailure(key: "k", id: "id-1", started: t0, now: t0.addingTimeInterval(95)), ["id-3"])
        // Recording the same id again drops nothing.
        XCTAssertEqual(cache.recordFailure(key: "k", id: "id-1", started: t0, now: t0.addingTimeInterval(96)), [])

        // Clearing returns the entry so its id can be deleted.
        XCTAssertEqual(cache.clear(key: "k"), AnswerRetryCache.Entry(id: "id-1", started: t0))
        XCTAssertNil(cache.clear(key: "k"))

        // Expired entries are reported by prune, and an id too old to keep is reported at once.
        cache.recordFailure(key: "a", id: "id-a", started: t0, now: t0.addingTimeInterval(100))
        cache.recordFailure(key: "b", id: "id-b", started: t0.addingTimeInterval(600), now: t0.addingTimeInterval(700))
        XCTAssertEqual(cache.prune(now: t0.addingTimeInterval(1799)), [])
        XCTAssertEqual(cache.prune(now: t0.addingTimeInterval(1800)), ["id-a"])
        XCTAssertEqual(cache.prune(now: t0.addingTimeInterval(2400)), ["id-b"])
        XCTAssertEqual(cache.recordFailure(key: "c", id: "id-c", started: t0, now: t0.addingTimeInterval(1800)), ["id-c"])
        XCTAssertEqual(cache.idForAttempt(key: "c", now: t0.addingTimeInterval(1801)) { "id-fresh" }.id, "id-fresh")
    }

    func testRetryKeyLeavesOutTheMealContextNowOnly() throws {
        func body(now: String, images: [String] = []) -> [String: Any] {
            ["text": "Coffee", "images": images, "context": ["now": now, "weekday": "Friday", "people": 2] as [String: Any]]
        }
        func signature(_ b: [String: Any]) throws -> String {
            let key = AnswerLogic.retryKeyBody(b) ?? b
            return AnswerLogic.requestSignature(
                path: "v1/meal/choose",
                body: try JSONSerialization.data(withJSONObject: key, options: [.sortedKeys])
            )
        }

        let key = try XCTUnwrap(AnswerLogic.retryKeyBody(body(now: "2026-12-25 09:41")))
        let context = try XCTUnwrap(key["context"] as? [String: Any])
        XCTAssertNil(context["now"])
        XCTAssertEqual(context["weekday"] as? String, "Friday")
        XCTAssertEqual(context["people"] as? Int, 2)
        XCTAssertEqual(key["text"] as? String, "Coffee")

        // A minute later still matches; another request or other photos do not.
        XCTAssertEqual(try signature(body(now: "2026-12-25 09:41")), try signature(body(now: "2026-12-25 09:42")))
        XCTAssertNotEqual(try signature(body(now: "2026-12-25 09:41", images: ["a"])), try signature(body(now: "2026-12-25 09:42", images: ["b"])))

        // Nothing to leave out: no key body, so the request body itself is the key.
        XCTAssertNil(AnswerLogic.retryKeyBody(["text": "Coffee", "images": [String](), "context": [String: Any]()]))
        XCTAssertNil(AnswerLogic.retryKeyBody(["text": "Coffee", "now": "2026-12-25 09:41"]))
    }

    func testAnswerRecordKeepsItsTransientErrorCount() throws {
        let record = AnswerRecord(id: "r2", kind: .ask, started: Date(timeIntervalSince1970: 1000), notFoundCount: 1, transientErrorCount: 2)
        let decoded = try JSONDecoder().decode(AnswerRecord.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(decoded, record)
        XCTAssertEqual(decoded.transientErrorCount, 2)
    }

    func testAnswerRecordDecodesLegacyJSONWithoutNotFoundCount() throws {
        let json = #"{"id":"r1","kind":"ask","started":1000}"#
        let decoded = try JSONDecoder().decode(AnswerRecord.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.id, "r1")
        XCTAssertEqual(decoded.kind, .ask)
        XCTAssertNil(decoded.notFoundCount)
        XCTAssertNil(decoded.transientErrorCount)
    }
}
