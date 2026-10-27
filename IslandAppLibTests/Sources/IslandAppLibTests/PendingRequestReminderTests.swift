import XCTest
import UserNotifications
@testable import IslandCore
@testable import IslandAppLib

final class PendingRequestReminderTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testRemindersDefaultOffAndRejectInvalidIntervals() {
        let suite = "PendingRequestReminderTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        TaskNotificationPreferences.registerDefaults(in: defaults)
        XCTAssertFalse(defaults.bool(forKey: TaskNotificationPreferences.followUpRemindersKey))
        XCTAssertEqual(defaults.integer(forKey: TaskNotificationPreferences.followUpReminderMinutesKey), 1)
        for minutes in [1, 2, 3, 5] {
            XCTAssertEqual(PendingRequestReminderPolicy.normalizedMinutes(minutes), minutes)
        }
        for invalid in [0, -1, 4, Int.max] {
            XCTAssertEqual(PendingRequestReminderPolicy.normalizedMinutes(invalid), 1)
        }
    }

    func testUnchangedPendingRequestRemindsExactlyOnceAfterEachAllowedInterval() {
        let request = reminder("one")
        for minutes in [1, 2, 3, 5] {
            var policy = PendingRequestReminderPolicy()
            let seconds = Double(minutes * 60)
            XCTAssertTrue(policy.reconcile([request], enabled: true, minutes: minutes, now: start).isEmpty)
            XCTAssertEqual(policy.nextDeadline, start.addingTimeInterval(seconds))
            XCTAssertTrue(policy.reconcile([request], enabled: true, minutes: minutes,
                                            now: start.addingTimeInterval(seconds - 1)).isEmpty)
            XCTAssertEqual(policy.reconcile([request], enabled: true, minutes: minutes,
                                            now: start.addingTimeInterval(seconds)), [request])
            XCTAssertTrue(policy.reconcile([request], enabled: true, minutes: minutes,
                                            now: start.addingTimeInterval(seconds * 4)).isEmpty)
            XCTAssertNil(policy.nextDeadline)
        }
    }

    func testAnsweredRequestCannotFireFromAnOldDeadline() {
        var policy = PendingRequestReminderPolicy()
        _ = policy.reconcile([reminder("one")], enabled: true, minutes: 1, now: start)
        XCTAssertTrue(policy.reconcile([], enabled: true, minutes: 1, now: start.addingTimeInterval(60)).isEmpty)
        XCTAssertNil(policy.nextDeadline)
    }

    func testSleepAndDisableCancelInsteadOfCatchingUpOnResume() {
        for useDisable in [false, true] {
            var policy = PendingRequestReminderPolicy()
            let request = reminder("one")
            _ = policy.reconcile([request], enabled: true, minutes: 1, now: start)
            if useDisable {
                XCTAssertTrue(policy.reconcile([request], enabled: false, minutes: 1,
                                                now: start.addingTimeInterval(30)).isEmpty)
            } else { policy.cancel() }
            XCTAssertNil(policy.nextDeadline)
            XCTAssertTrue(policy.reconcile([request], enabled: true, minutes: 1,
                                            now: start.addingTimeInterval(600)).isEmpty)
            XCTAssertEqual(policy.nextDeadline, start.addingTimeInterval(660))
            XCTAssertEqual(policy.reconcile([request], enabled: true, minutes: 1,
                                            now: start.addingTimeInterval(660)), [request])
            policy.cancel()
            XCTAssertTrue(policy.reconcile([request], enabled: true, minutes: 1,
                                            now: start.addingTimeInterval(1_200)).isEmpty,
                          "A delivered reminder stays once-only after sleep or a toggle")
        }
    }

    func testNativeReconnectStartsFreshWaitWithoutRepeatingAnEmittedReminder() {
        var policy = PendingRequestReminderPolicy()
        let request = reminder("one")
        _ = policy.reconcile([request], enabled: true, minutes: 1, now: start)
        _ = policy.reconcile([], enabled: true, minutes: 1, now: start.addingTimeInterval(59))
        XCTAssertTrue(policy.reconcile([request], enabled: true, minutes: 1,
                                        now: start.addingTimeInterval(61)).isEmpty)
        XCTAssertEqual(policy.nextDeadline, start.addingTimeInterval(121))
        XCTAssertEqual(policy.reconcile([request], enabled: true, minutes: 1,
                                        now: start.addingTimeInterval(121)), [request])
        _ = policy.reconcile([], enabled: true, minutes: 1, now: start.addingTimeInterval(122))
        XCTAssertTrue(policy.reconcile([request], enabled: true, minutes: 1,
                                        now: start.addingTimeInterval(200)).isEmpty)
        XCTAssertNil(policy.nextDeadline)
    }

    func testExpirationBeforeOrExactlyAtDeadlineNeverReminds() {
        for expiresAfter in [30.0, 60.0] {
            var policy = PendingRequestReminderPolicy()
            let request = reminder("one", expiry: start.addingTimeInterval(expiresAfter))
            _ = policy.reconcile([request], enabled: true, minutes: 1, now: start)
            XCTAssertEqual(policy.nextDeadline, start.addingTimeInterval(expiresAfter))
            XCTAssertTrue(policy.reconcile([request], enabled: true, minutes: 1,
                                            now: start.addingTimeInterval(60)).isEmpty)
            XCTAssertNil(policy.nextDeadline)
        }
    }

    func testBatchCombinesOnlyRequestsThatAreDueAndKeepsNewRequestClock() {
        var policy = PendingRequestReminderPolicy()
        let first = reminder("first"), second = reminder("second"), later = reminder("later")
        _ = policy.reconcile([first, second], enabled: true, minutes: 1, now: start)
        _ = policy.reconcile([later, second, first], enabled: true, minutes: 1, now: start.addingTimeInterval(45))
        XCTAssertEqual(Set(policy.reconcile([first, later, second], enabled: true, minutes: 1,
                                            now: start.addingTimeInterval(60))), Set([first, second]))
        XCTAssertEqual(policy.nextDeadline, start.addingTimeInterval(105))
        XCTAssertEqual(policy.reconcile([first, later, second], enabled: true, minutes: 1,
                                        now: start.addingTimeInterval(105)), [later])
    }

    func testCapacityDoesNotEvictOnceOnlyHistoryOrStartAnUnboundedTimerQueue() {
        var policy = PendingRequestReminderPolicy()
        let requests = (0..<PendingRequestReminderPolicy.maximumRememberedRequests).map { reminder("\($0)") }
        _ = policy.reconcile(requests, enabled: true, minutes: 1, now: start)
        XCTAssertEqual(policy.reconcile(requests, enabled: true, minutes: 1,
                                       now: start.addingTimeInterval(60)).count, requests.count)
        XCTAssertTrue(policy.reconcile([reminder("new"), requests[0]], enabled: true, minutes: 1,
                                        now: start.addingTimeInterval(120)).isEmpty)
        XCTAssertNil(policy.nextDeadline)
    }

    func testCodexOldUnsupportedSendingAndUnknownQuestionsNeverRemind() {
        let allowed = snapshot(native: [codex()]).requests
        XCTAssertEqual(allowed.count, 1)
        for state in [CodexQuestionState.submitting, .awaitingConfirmation, .outcomeUnknown, .answered, .withdrawn] {
            XCTAssertTrue(snapshot(native: [codex(state: state)]).requests.isEmpty)
        }
        for availability in [CodexQuestionAvailability.turnEnded, .unsupported, .waitingForSnapshot, .disconnected] {
            XCTAssertTrue(snapshot(native: [codex(availability: availability)]).requests.isEmpty)
        }
        XCTAssertTrue(snapshot(native: [codex()], connected: false).requests.isEmpty)
        var changedDraft = codex()
        changedDraft.drafts["question"] = .init(mode: .text, text: "Private answer never enters reminder")
        XCTAssertEqual(snapshot(native: [changedDraft]).requests, allowed)
    }

    func testHermesRequiresCurrentReadinessAndPendingNativeState() {
        XCTAssertEqual(snapshot(hermes: [hermes()]).requests.count, 1)
        XCTAssertTrue(snapshot(hermes: [hermes()], connected: false).requests.isEmpty)
        for state in [HermesNativeApprovalState.sending, .confirmed(.once), .confirmed(.deny), .handledElsewhere, .unconfirmed, .unavailable] {
            XCTAssertTrue(snapshot(hermes: [hermes(state: state)]).requests.isEmpty)
        }
    }

    func testOpenClawQuestionsUseTheirOwnConnectionWithApprovalsDisabled() {
        let result = snapshot(openClawQuestions: [openClawQuestion()], connected: false,
                              openClawQuestionsConnected: true).requests
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.id, .openClawQuestion(request: "item", question: "question"))
        XCTAssertEqual(result.first?.taskIdentity, .init(source: "openclaw", id: "conversation"))
        XCTAssertEqual(result.first?.expiresAt, start.addingTimeInterval(600))
        XCTAssertTrue(snapshot(openClawQuestions: [openClawQuestion()],
                               openClawQuestionsConnected: false).requests.isEmpty,
                      "A connected Codex or approval service cannot make OpenClaw questions ready")
    }

    func testOpenClawAndCodexQuestionsWithEqualIDsRemainIndependent() {
        let result = snapshot(native: [codex()], openClawQuestions: [openClawQuestion()]).requests
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(Set(result.map(\.id)).count, 2)
        XCTAssertEqual(Set(result.compactMap(\.taskIdentity)), [
            .init(source: "codex", id: "conversation"), .init(source: "openclaw", id: "conversation")
        ])
        XCTAssertTrue(snapshot(openClawQuestions: [codex()]).requests.isEmpty)
    }

    func testOpenClawSendingResolvedAndUnavailableQuestionsNeverRemind() {
        for state in [CodexQuestionState.submitting, .awaitingConfirmation, .outcomeUnknown, .answered, .withdrawn] {
            XCTAssertTrue(snapshot(openClawQuestions: [openClawQuestion(state: state)]).requests.isEmpty)
        }
        for availability in [CodexQuestionAvailability.turnEnded, .unsupported, .waitingForSnapshot,
                             .disconnected, .writeNotVerified] {
            XCTAssertTrue(snapshot(openClawQuestions: [openClawQuestion(availability: availability)]).requests.isEmpty)
        }
        var draft = openClawQuestion()
        draft.drafts["question"] = .init(mode: .text, text: "Private answer is not reminder data")
        XCTAssertEqual(snapshot(openClawQuestions: [draft]).requests,
                       snapshot(openClawQuestions: [openClawQuestion()]).requests)
    }

    func testOpenClawQuestionExpirySuppressesReminderBeforeNextNativeRefresh() {
        let entry = openClawQuestion()
        XCTAssertTrue(snapshot(openClawQuestions: [entry], openClawQuestionExpirations: [:]).requests.isEmpty)
        for expiresAfter in [30.0, 60.0] {
            let expiresAt = start.addingTimeInterval(expiresAfter)
            let requests = snapshot(openClawQuestions: [entry],
                                    openClawQuestionExpirations: [entry.id: expiresAt]).requests
            XCTAssertEqual(requests.count, 1)
            var policy = PendingRequestReminderPolicy()
            _ = policy.reconcile(requests, enabled: true, minutes: 1, now: start)
            XCTAssertEqual(policy.nextDeadline, expiresAt)
            XCTAssertTrue(policy.reconcile(requests, enabled: true, minutes: 1,
                                            now: start.addingTimeInterval(60)).isEmpty,
                          "A stale list between the native eight-second reads must not remind after expiry")
            XCTAssertNil(policy.nextDeadline)
            XCTAssertTrue(snapshot(openClawQuestions: [entry],
                                   openClawQuestionExpirations: [entry.id: expiresAt], now: expiresAt).requests.isEmpty)
        }
    }

    func testOpenClawQuestionReconnectRestartsWaitWithoutRepeatingAReceivedReminder() {
        var policy = PendingRequestReminderPolicy()
        let original = snapshot(openClawQuestions: [openClawQuestion()]).requests
        let reconnected = snapshot(openClawQuestions: [openClawQuestion()]).requests
        XCTAssertEqual(original, reconnected, "Connection epochs must not replace the native reminder identity")
        _ = policy.reconcile(original, enabled: true, minutes: 1, now: start)
        let disconnected = snapshot(openClawQuestions: [openClawQuestion()],
                                    openClawQuestionsConnected: false).requests
        _ = policy.reconcile(disconnected, enabled: true, minutes: 1, now: start.addingTimeInterval(59))
        XCTAssertTrue(policy.reconcile(reconnected, enabled: true, minutes: 1,
                                        now: start.addingTimeInterval(61)).isEmpty)
        XCTAssertEqual(policy.nextDeadline, start.addingTimeInterval(121))
        XCTAssertEqual(policy.reconcile(reconnected, enabled: true, minutes: 1,
                                        now: start.addingTimeInterval(121)), reconnected)
        _ = policy.reconcile(disconnected, enabled: true, minutes: 1, now: start.addingTimeInterval(122))
        XCTAssertTrue(policy.reconcile(reconnected, enabled: true, minutes: 1,
                                        now: start.addingTimeInterval(200)).isEmpty)
        XCTAssertNil(policy.nextDeadline)
    }

    func testOpenClawMissingSessionStillRemindsButExpiryAndNativeUncertaintyDoNot() {
        let request = openClaw()
        XCTAssertEqual(snapshot(openClaw: [request]).requests.count, 1)
        XCTAssertNil(snapshot(openClaw: [request]).requests.first?.taskIdentity)
        XCTAssertTrue(snapshot(openClaw: [request], connected: false).requests.isEmpty)
        XCTAssertTrue(snapshot(openClaw: [openClaw(expiry: start)]).requests.isEmpty)
        for state in [OpenClawApprovalState.sending, .confirmed(.once), .handledElsewhere, .expired, .unconfirmed, .unavailable] {
            XCTAssertTrue(snapshot(openClaw: [openClaw(state: state)]).requests.isEmpty)
        }
    }

    func testOpenClawReconnectDoesNotRepeatForSameKindAndNativeRequestID() {
        var policy = PendingRequestReminderPolicy()
        let original = snapshot(openClaw: [openClaw(entryID: "instance-A:plugin:native")]).requests
        let reconnected = snapshot(openClaw: [openClaw(entryID: "instance-B:plugin:native")]).requests
        XCTAssertEqual(original.map(\.id), reconnected.map(\.id))
        _ = policy.reconcile(original, enabled: true, minutes: 1, now: start)
        XCTAssertEqual(policy.reconcile(original, enabled: true, minutes: 1,
                                       now: start.addingTimeInterval(60)).count, 1)
        _ = policy.reconcile([], enabled: true, minutes: 1, now: start.addingTimeInterval(65))
        XCTAssertTrue(policy.reconcile(reconnected, enabled: true, minutes: 1,
                                       now: start.addingTimeInterval(120)).isEmpty)
        XCTAssertNil(policy.nextDeadline)
    }

    func testStartupCleanupSelectsOnlyTaggedReminderNotifications() {
        func request(_ id: String, marker: Bool?) -> UNNotificationRequest {
            let content = UNMutableNotificationContent()
            if let marker { content.userInfo = ["pendingRequestReminder": marker] }
            return UNNotificationRequest(identifier: id, content: content, trigger: nil)
        }
        let old = request("pending-reminder-old", marker: true)
        let ordinary = request("task-waiting-codex:session", marker: nil)
        let unmarked = request("pending-reminder-unmarked", marker: nil)
        let falseMarker = request("pending-reminder-false", marker: false)
        XCTAssertEqual(PendingRequestReminderNotificationCleanup.identifiers(
            in: [old, ordinary, unmarked, falseMarker]), [old.identifier])
    }

    func testStartupCleanupTimesOutWithoutBlockingOrAutomaticallyRetrying() throws {
        var gate = PendingRequestReminderStartupGate()
        let generation = try XCTUnwrap(gate.begin(now: 10))
        XCTAssertFalse(gate.isReady)
        XCTAssertNil(gate.begin(now: 11, retry: true), "Only one cleanup attempt can be current")
        XCTAssertFalse(gate.timeOut(generation, now: 14.9))
        XCTAssertTrue(gate.timeOut(generation, now: 15))
        XCTAssertEqual(gate.state, .unavailable)
        XCTAssertNil(gate.begin(now: 16), "A pending-state refresh must not become a retry loop")
        XCTAssertFalse(gate.complete(generation, now: 16), "A late daemon response cannot perform cleanup")
    }

    func testExplicitRetryRejectsOldCleanupAndOldTimeout() throws {
        var gate = PendingRequestReminderStartupGate()
        let first = try XCTUnwrap(gate.begin(now: 10))
        XCTAssertTrue(gate.timeOut(first, now: 15))
        let second = try XCTUnwrap(gate.begin(now: 20, retry: true))
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(gate.complete(first, now: 21))
        XCTAssertFalse(gate.timeOut(first, now: 30))
        XCTAssertEqual(gate.state, .checking(second))
        XCTAssertTrue(gate.complete(second, now: 22))
        XCTAssertTrue(gate.isReady)
        XCTAssertFalse(gate.complete(first, now: 23), "Old results must not remove newly emitted reminders")
        XCTAssertFalse(gate.timeOut(second, now: 25), "Successful cleanup cannot later time out")
    }

    func testCleanupCompletionChecksDeadlineEvenBeforeDelayedTimeoutCallback() throws {
        var gate = PendingRequestReminderStartupGate()
        let generation = try XCTUnwrap(gate.begin(now: 100))
        XCTAssertFalse(gate.complete(generation, now: 105))
        XCTAssertEqual(gate.state, .unavailable)
        XCTAssertFalse(gate.isReady)
    }

    func testSuccessfulStartupCleanupCannotRunAgainAndDeleteCurrentNotifications() throws {
        var gate = PendingRequestReminderStartupGate()
        let generation = try XCTUnwrap(gate.begin(now: 0))
        XCTAssertTrue(gate.complete(generation, now: 1))
        XCTAssertFalse(gate.complete(generation, now: 2))
        XCTAssertNil(gate.begin(now: 3, retry: true))
        XCTAssertTrue(gate.isReady)
    }

    func testHookExpirationsAreKeptAndSameSessionRequestsRemainDistinct() {
        let current = AgentActionRequest(source: "claude-code", sessionId: "session", kind: .permission,
            title: "Private title", message: "Private body", createdAt: start)
        let second = AgentActionRequest(source: "claude-code", sessionId: "session", kind: .question,
            title: "Private title", message: "Private body", createdAt: start)
        let expired = AgentActionRequest(source: "claude-code", sessionId: "session", kind: .permission,
            title: "Old", message: "Old", createdAt: start.addingTimeInterval(-180))
        let result = snapshot(hooks: [current, second, expired]).requests
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(Set(result.map(\.id)).count, 2)
        XCTAssertEqual(result.first?.expiresAt, current.expiresAt)
    }

    private func reminder(_ id: String, expiry: Date? = nil) -> PendingRequestReminder {
        .init(id: .hermes(id), taskIdentity: .init(source: "hermes", id: "session"), expiresAt: expiry)
    }

    private func snapshot(hooks: [AgentActionRequest] = [], native: [CodexQuestionEntry] = [],
                          hermes: [HermesNativeApprovalEntry] = [], openClaw: [OpenClawApprovalEntry] = [],
                          openClawQuestions: [CodexQuestionEntry] = [], connected: Bool = true,
                          openClawQuestionsConnected: Bool = true,
                          openClawQuestionExpirations: [String: Date]? = nil,
                          now: Date? = nil) -> PendingRequestReminderSnapshot {
        .init(requests: hooks, nativeEntries: native, codexConnected: connected,
              hermesEntries: hermes, hermesReady: connected,
              openClawEntries: openClaw, openClawReady: connected, now: now ?? start,
              openClawQuestionEntries: openClawQuestions,
              openClawQuestionsConnected: openClawQuestionsConnected,
              openClawQuestionExpirations: openClawQuestionExpirations
                ?? Dictionary(uniqueKeysWithValues: openClawQuestions.map { ($0.id, start.addingTimeInterval(600)) }))
    }

    private func codex(availability: CodexQuestionAvailability = .ready,
                       state: CodexQuestionState = .editing) -> CodexQuestionEntry {
        .init(group: .init(id: "group", hostID: "local", conversationID: "conversation", turnID: "turn",
                          sourceItemID: "item", kind: .asynchronous,
                          questions: [.init(id: "question", header: "", prompt: "Private prompt", options: [])]),
              drafts: [:], pageIndex: 0, states: ["question": state], availability: availability,
              binding: .init(epoch: UUID(), ownerClientID: "owner"), revision: 1)
    }

    private func hermes(state: HermesNativeApprovalState = .pending) -> HermesNativeApprovalEntry {
        .init(id: "native-hermes", revision: "revision", taskIdentity: .init(source: "hermes", id: "session"),
              command: "Private command", detail: "Private details", choices: [.once, .deny], state: state)
    }

    private func openClawQuestion(availability: CodexQuestionAvailability = .ready,
                                  state: CodexQuestionState = .editing) -> CodexQuestionEntry {
        .init(group: .init(id: "group", hostID: "openclaw-local", conversationID: "conversation", turnID: "turn",
                          sourceItemID: "item", kind: .blocking,
                          questions: [.init(id: "question", header: "", prompt: "Private prompt", options: [])],
                          requestID: .string("item"), requestFingerprint: "revision"),
              drafts: [:], pageIndex: 0, states: ["question": state], availability: availability,
              binding: .init(epoch: UUID(), ownerClientID: "openclaw-local"), revision: 1)
    }

    private func openClaw(state: OpenClawApprovalState = .pending, expiry: Date? = nil,
                         entryID: String = "instance:plugin:native") -> OpenClawApprovalEntry {
        .init(id: entryID, nativeID: "native", revision: "revision", kind: .plugin,
              sessionKey: nil, command: nil, host: nil, nodeID: nil, cwd: nil, warningText: nil,
              title: "Private plugin title", description: "Private description", severity: nil, toolName: nil,
              choices: [.once, .deny], expiresAt: expiry ?? start.addingTimeInterval(600), state: state)
    }
}
