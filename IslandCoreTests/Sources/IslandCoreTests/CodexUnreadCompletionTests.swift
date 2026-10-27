import Foundation
import XCTest
@testable import IslandCore

final class CodexCompletionReadProjectionTests: XCTestCase {
    private let thread = "11111111-2222-3333-4444-555555555555"
    private let binding = CodexQuestionBinding(epoch: UUID(), ownerClientID: "owner")

    func testUnreadRequiresAnExactBooleanAndCompletionAnExplicitStatus() {
        for (value, expected) in [(CodexIPCValue.bool(true), true as Bool?), (.bool(false), false),
                                  (.null, nil), (.integer(1), nil), (.string("true"), nil)] {
            let projection = parse(state(unread: value)).completionRead
            XCTAssertEqual(projection?.hasUnreadTurn, expected)
            XCTAssertEqual(projection?.phase, .completed)
            XCTAssertEqual(projection?.authoritative, true)
        }
        XCTAssertNil(parse(state(unread: nil)).completionRead?.hasUnreadTurn)
        for status in ["failed", "interrupted", "unknown", "cancelled", ""] {
            XCTAssertNotEqual(parse(state(status: status)).completionRead?.phase, .completed)
        }
    }

    func testCanonicalGapNeverUsesTheCompletedLegacyArray() {
        var raw = state().objectValue!
        raw["turnHistory"] = .object(["kind": .string("canonical"), "history": .object([
            "entitiesByKey": .object(["entity": turn(status: "completed")]),
            "islands": .array([.object(["entries": .array([.object(["value": .string("entity")])]),
                "newerBoundary": .object(["status": .string("unknown")])])])
        ])])
        XCTAssertEqual(parse(.object(raw)).completionRead?.authoritative, false)
        XCTAssertNil(parse(.object(raw)).completionRead?.turnID)
        raw["turnHistory"] = .object(["kind": .string("future")])
        XCTAssertEqual(parse(.object(raw)).completionRead?.authoritative, false)
    }

    func testKnownCanonicalLatestAndPendingReplacementAreProjectedWithoutContent() {
        var raw = state().objectValue!
        raw["turnHistory"] = .object(["kind": .string("canonical"), "history": .object([
            "entitiesByKey": .object(["entity": turn(status: "completed")]),
            "islands": .array([.object(["entries": .array([.object(["value": .string("entity")])]),
                "newerBoundary": .object(["status": .string("exhausted")])])])
        ])])
        XCTAssertEqual(parse(.object(raw)).completionRead?.authoritative, true)
        raw["unconfirmedTurnSubmissions"] = .array([.object(["terminal": .bool(false)])])
        XCTAssertEqual(parse(.object(raw)).completionRead?.hasPendingWork, true)
        raw["unconfirmedTurnSubmissions"] = .array([.object(["terminal": .bool(true)])])
        XCTAssertEqual(parse(.object(raw)).completionRead?.hasPendingWork, false)
        raw["requests"] = .array([.object(["method": .string("item/tool/requestUserInput")])])
        XCTAssertEqual(parse(.object(raw)).completionRead?.hasPendingWork, true)
    }

    func testWrongIdentityAndOversizedTurnNeverGrantEvidence() {
        var raw = state().objectValue!
        raw["hostId"] = .string("remote")
        XCTAssertEqual(parse(.object(raw)).completionRead?.authoritative, false)
        raw = state().objectValue!
        raw["turns"] = .array([.object(["turnId": .string(String(repeating: "x", count: 2_049)),
                                      "status": .string("completed"), "items": .array([])])])
        XCTAssertEqual(parse(.object(raw)).completionRead?.authoritative, false)
    }

    private func state(status: String = "completed", unread: CodexIPCValue? = .bool(true)) -> CodexIPCValue {
        var object: [String: CodexIPCValue] = ["id": .string(thread), "hostId": .string("local"),
            "requests": .array([]), "turns": .array([turn(status: status)])]
        object["hasUnreadTurn"] = unread
        return .object(object)
    }
    private func turn(status: String) -> CodexIPCValue {
        .object(["turnId": .string("turn"), "status": .string(status), "items": .array([])])
    }
    private func parse(_ state: CodexIPCValue) -> CodexQuestionSnapshot {
        CodexNativeQuestionParser.parse(conversationState: state, hostID: "local", conversationID: thread,
                                       revision: 1, binding: binding)
    }
}

final class CodexUnreadCompletionPolicyTests: XCTestCase {
    private let thread = "11111111-2222-3333-4444-555555555555"
    private let binding = CodexQuestionBinding(epoch: UUID(), ownerClientID: "owner")

    func testOnlyWitnessedFutureCompletionArmsAndDuplicateKeepsDeadline() throws {
        var policy = configured()
        policy.apply(snapshot(.completed), now: 1)
        XCTAssertTrue(policy.candidates.isEmpty)
        policy.apply(snapshot(.inProgress, turn: "next"), now: 2)
        policy.apply(snapshot(.completed, turn: "next"), now: 3)
        let candidate = try XCTUnwrap(policy.candidates.first)
        policy.apply(snapshot(.completed, turn: "next"), now: 50)
        XCTAssertEqual(policy.candidates, [candidate])
        XCTAssertEqual(candidate.firstEligibleUptime, 3)
    }

    func testFalseDuringRunningDoesNotInventATerminalReadReceipt() {
        var policy = configured()
        policy.apply(snapshot(.inProgress, unread: false), now: 1)
        policy.apply(snapshot(.completed), now: 2)
        XCTAssertEqual(policy.candidates.count, 1)
    }

    func testSameRevisionFalseOrUnknownRetiresForeverAcrossLifecycle() {
        for unread in [false as Bool?, nil] {
            var policy = configured()
            policy.apply(snapshot(.inProgress), now: 1)
            policy.apply(snapshot(.completed), now: 2)
            policy.apply(snapshot(.completed, unread: unread), now: 3)
            policy.apply(snapshot(.completed), now: 4)
            XCTAssertTrue(policy.candidates.isEmpty)
            policy.setEnabled(false); policy.setEnabled(true); policy.disconnect()
            policy.apply(snapshot(.inProgress), now: 5)
            policy.apply(snapshot(.completed), now: 6)
            XCTAssertTrue(policy.candidates.isEmpty)
        }
    }

    func testContinuousDirtyPreservesRunningButGapDoesNot() {
        for continuous in [true, false] {
            var policy = configured()
            policy.apply(snapshot(.inProgress), now: 1)
            policy.invalidate(thread, continuous: continuous)
            policy.apply(snapshot(.completed), now: 2)
            XCTAssertEqual(policy.candidates.count, continuous ? 1 : 0)
        }
        var policy = configured()
        policy.apply(snapshot(.inProgress), now: 1)
        policy.apply(snapshot(.completed, valid: false), now: 2)
        policy.apply(snapshot(.completed), now: 3)
        XCTAssertTrue(policy.candidates.isEmpty)
    }

    func testNewTurnOrOwnerCannotBorrowAnOldRunningBaseline() {
        var policy = configured()
        policy.apply(snapshot(.inProgress), now: 1)
        policy.apply(snapshot(.completed, turn: "other"), now: 2)
        XCTAssertTrue(policy.candidates.isEmpty)
        policy.apply(snapshot(.inProgress, turn: "third"), now: 3)
        let other = CodexQuestionBinding(epoch: binding.epoch, ownerClientID: "replacement")
        policy.apply(snapshot(.completed, turn: "third", owner: other), now: 4)
        XCTAssertTrue(policy.candidates.isEmpty)
    }

    func testPositiveNewWorkBoundaryTombstonesOldRunningUnlikeSleep() {
        var policy = configured()
        policy.apply(snapshot(.inProgress), now: 1)
        XCTAssertTrue(policy.observeTurnBoundary(thread: thread, turnID: nil))
        policy.apply(snapshot(.inProgress), now: 2)
        policy.apply(snapshot(.completed), now: 3)
        XCTAssertTrue(policy.candidates.isEmpty)
        policy.apply(snapshot(.inProgress, turn: "next"), now: 4)
        XCTAssertFalse(policy.observeTurnBoundary(thread: thread, turnID: "next"))
        policy.apply(snapshot(.completed, turn: "next"), now: 5)
        XCTAssertEqual(policy.candidates.count, 1)

        policy.apply(snapshot(.inProgress, turn: "after-sleep"), now: 6)
        policy.disconnect()
        policy.apply(snapshot(.inProgress, turn: "after-sleep"), now: 7)
        policy.apply(snapshot(.completed, turn: "after-sleep"), now: 8)
        XCTAssertEqual(policy.candidates.first?.turnID, "after-sleep")
    }

    func testFailurePendingRequestAndPendingReplacementCannotQualify() {
        for phase in [CodexCompletionReadProjection.Phase.failed, .interrupted, .unknown] {
            var policy = configured()
            policy.apply(snapshot(.inProgress), now: 1)
            policy.apply(snapshot(phase), now: 2)
            policy.apply(snapshot(.completed), now: 3)
            XCTAssertTrue(policy.candidates.isEmpty)
        }
        var policy = configured()
        policy.apply(snapshot(.inProgress), now: 1)
        policy.apply(snapshot(.completed, pending: true), now: 2)
        policy.apply(snapshot(.completed), now: 3)
        XCTAssertTrue(policy.candidates.isEmpty)
    }

    func testConfirmationAndClaimAreOnceOnlyAndSourceRetiresExactEmission() throws {
        var policy = configured()
        policy.apply(snapshot(.inProgress), now: 1)
        policy.apply(snapshot(.completed), now: 2)
        let candidate = try XCTUnwrap(policy.candidates.first)
        XCTAssertNil(policy.claim(candidate))
        let token = try XCTUnwrap(policy.beginConfirmation(candidate))
        XCTAssertNil(policy.beginConfirmation(candidate))
        XCTAssertEqual(policy.finishConfirmation(candidate, token: token, receivedSnapshot: true), candidate)
        let claim = try XCTUnwrap(policy.claim(candidate))
        XCTAssertTrue(policy.isCurrent(claim))
        XCTAssertTrue(policy.candidates.isEmpty)
        XCTAssertNil(policy.claim(candidate))
        policy.apply(snapshot(.completed, unread: false), now: 3)
        XCTAssertFalse(policy.isCurrent(claim))
        policy.apply(snapshot(.completed), now: 4)
        XCTAssertFalse(policy.isCurrent(claim))
    }

    func testHintStormHasFiniteBudgetAndDoesNotSpendDeadlineConfirmation() throws {
        var policy = configured()
        XCTAssertFalse(policy.admitHint(thread: thread, now: 0))
        policy.apply(snapshot(.inProgress), now: 1)
        policy.apply(snapshot(.completed), now: 2)
        let candidate = try XCTUnwrap(policy.candidates.first)
        for index in 0..<4 {
            let now = Double(3 + index * 5)
            XCTAssertTrue(policy.admitHint(thread: thread, now: now))
            XCTAssertFalse(policy.admitHint(thread: thread, now: now + 1))
            policy.apply(snapshot(.completed), now: now + 2)
        }
        XCTAssertFalse(policy.admitHint(thread: thread, now: 40))
        XCTAssertNotNil(policy.beginConfirmation(candidate))
    }

    func testHintDuringConfirmationInvalidatesLateResultAndNeverRearms() throws {
        var policy = configured()
        policy.apply(snapshot(.inProgress), now: 1)
        policy.apply(snapshot(.completed), now: 2)
        let candidate = try XCTUnwrap(policy.candidates.first)
        let token = try XCTUnwrap(policy.beginConfirmation(candidate))
        XCTAssertTrue(policy.admitHint(thread: thread, now: 3))
        policy.apply(snapshot(.completed), now: 4)
        XCTAssertNil(policy.finishConfirmation(candidate, token: token, receivedSnapshot: true))
        policy.apply(snapshot(.completed), now: 5)
        XCTAssertTrue(policy.candidates.isEmpty)
    }

    func testTerminalLedgerSaturatesInsteadOfEvictingAndRepeating() {
        var policy = configured()
        for index in 0...CodexUnreadCompletionPolicy.maximumTerminalIdentities {
            let turn = "turn-\(index)"
            policy.apply(snapshot(.inProgress, turn: turn), now: 1)
            policy.apply(snapshot(.completed, turn: turn), now: 2)
            XCTAssertEqual(policy.candidates.count,
                index < CodexUnreadCompletionPolicy.maximumTerminalIdentities ? 1 : 0)
            if let candidate = policy.candidates.first { policy.retire(candidate) }
        }
        policy.disconnect()
        policy.apply(snapshot(.inProgress, turn: "turn-0"), now: 3)
        policy.apply(snapshot(.completed, turn: "turn-0"), now: 4)
        XCTAssertTrue(policy.candidates.isEmpty)
    }

    func testDisabledUntrackedAndExpiredCandidatesStayInert() {
        var policy = CodexUnreadCompletionPolicy()
        policy.setScope([thread])
        policy.apply(snapshot(.inProgress), now: 1)
        policy.setEnabled(true)
        policy.apply(snapshot(.completed), now: 2)
        XCTAssertTrue(policy.candidates.isEmpty)
        policy.apply(snapshot(.inProgress, turn: "next"), now: 3)
        policy.apply(snapshot(.completed, turn: "next"), now: 4)
        policy.apply(snapshot(.completed, turn: "next"), now: 905)
        XCTAssertTrue(policy.candidates.isEmpty)
        policy.setScope([])
        policy.apply(snapshot(.inProgress, turn: "third"), now: 906)
        policy.apply(snapshot(.completed, turn: "third"), now: 907)
        XCTAssertTrue(policy.candidates.isEmpty)
    }

    private func configured() -> CodexUnreadCompletionPolicy {
        var policy = CodexUnreadCompletionPolicy()
        policy.setScope([thread]); policy.setEnabled(true)
        return policy
    }

    private func snapshot(_ phase: CodexCompletionReadProjection.Phase, turn: String = "turn",
                          unread: Bool? = true, pending: Bool = false, valid: Bool = true,
                          owner: CodexQuestionBinding? = nil) -> CodexQuestionSnapshot {
        .init(hostID: "local", conversationID: thread, revision: 1, binding: owner ?? binding, groups: [],
              completionRead: .init(turnID: turn, phase: phase, hasUnreadTurn: unread,
                                    hasPendingWork: pending, authoritative: valid))
    }
}

@MainActor
final class CodexUnreadCompletionCoordinatorTests: XCTestCase {
    private let thread = "11111111-2222-3333-4444-555555555555"
    private let binding = CodexQuestionBinding(epoch: UUID(), ownerClientID: "owner")

    func testHeldConfirmationCannotSurviveDisableReenable() async throws {
        let coordinator = configured()
        coordinator.apply(snapshot: snapshot(.inProgress))
        coordinator.apply(snapshot: snapshot(.completed))
        let candidate = try XCTUnwrap(coordinator.completionReminderCandidates.first)
        let held = HeldRefresh()
        coordinator.configureCompletionReminderTransport { _, _ in await held.wait() }
        let operation = Task { await coordinator.confirmUnreadCompletion(candidate) }
        await held.waitUntilStarted()
        coordinator.setCompletionReminderTrackingEnabled(false)
        coordinator.setCompletionReminderTrackingEnabled(true)
        coordinator.apply(snapshot: snapshot(.completed))
        held.resume(snapshot(.completed))
        let result = await operation.value
        XCTAssertNil(result)
        XCTAssertTrue(coordinator.completionReminderCandidates.isEmpty)
        XCTAssertNil(coordinator.claimUnreadCompletion(candidate))
    }

    func testOldBackgroundProjectionCannotRestoreAfterSameRevisionHint() throws {
        let coordinator = configured()
        coordinator.apply(snapshot: snapshot(.inProgress))
        coordinator.apply(snapshot: snapshot(.completed))
        let token = coordinator.completionObservationToken(thread)
        XCTAssertTrue(coordinator.admitCompletionReadHint(conversationID: thread))
        coordinator.apply(snapshot: snapshot(.completed, unread: false))
        coordinator.apply(snapshot: snapshot(.completed), completionToken: token)
        XCTAssertTrue(coordinator.completionReminderCandidates.isEmpty)
    }

    func testConfirmedClaimIsInvalidatedSynchronouslyOnScopeLoss() async throws {
        let coordinator = configured()
        coordinator.apply(snapshot: snapshot(.inProgress))
        let completed = snapshot(.completed)
        coordinator.apply(snapshot: completed)
        let candidate = try XCTUnwrap(coordinator.completionReminderCandidates.first)
        coordinator.configureCompletionReminderTransport { _, _ in
            coordinator.apply(snapshot: completed)
            return completed
        }
        let result = await coordinator.confirmUnreadCompletion(candidate)
        XCTAssertEqual(result, candidate)
        let claim = try XCTUnwrap(coordinator.claimUnreadCompletion(candidate))
        var changes = 0
        coordinator.onCompletionReminderChange = { changes += 1 }
        coordinator.setCompletionReminderScope([])
        XCTAssertFalse(coordinator.isCompletionEmissionCurrent(claim))
        XCTAssertGreaterThan(changes, 0)
    }

    func testUnrelatedQuestionInvalidationDoesNotEraseContinuousRunningEvidenceTwice() {
        let coordinator = configured()
        coordinator.apply(snapshot: snapshot(.inProgress))
        coordinator.invalidate(conversationID: thread, completionContinuity: true)
        coordinator.apply(snapshot: snapshot(.completed))
        XCTAssertEqual(coordinator.completionReminderCandidates.count, 1)
    }

    private func configured() -> CodexQuestionCoordinator {
        let coordinator = CodexQuestionCoordinator(completionNow: { 42 })
        coordinator.bind(epoch: binding.epoch)
        coordinator.setDesktopConnectionState(.connected)
        coordinator.setCompletionReminderScope([thread])
        coordinator.setCompletionReminderTrackingEnabled(true)
        return coordinator
    }
    private func snapshot(_ phase: CodexCompletionReadProjection.Phase, unread: Bool? = true) -> CodexQuestionSnapshot {
        .init(hostID: "local", conversationID: thread, revision: 1, binding: binding, groups: [],
              completionRead: .init(turnID: "turn", phase: phase, hasUnreadTurn: unread))
    }

    @MainActor private final class HeldRefresh {
        private var continuation: CheckedContinuation<CodexQuestionSnapshot?, Never>?
        private var started: CheckedContinuation<Void, Never>?
        func wait() async -> CodexQuestionSnapshot? {
            await withCheckedContinuation {
                continuation = $0; started?.resume(); started = nil
            }
        }
        func waitUntilStarted() async {
            guard continuation == nil else { return }
            await withCheckedContinuation { started = $0 }
        }
        func resume(_ snapshot: CodexQuestionSnapshot?) {
            continuation?.resume(returning: snapshot); continuation = nil
        }
    }
}

final class CodexCompletionReadHintTests: XCTestCase {
    private let thread = "11111111-2222-3333-4444-555555555555"
    func testIndependentReadStateSenderCanOnlyRequestTrackedLocalRefresh() {
        var message = hint()
        XCTAssertEqual(CodexCompletionReadHintPolicy.conversationID(in: .object(message), tracked: [thread]), thread)
        XCTAssertNil(CodexCompletionReadHintPolicy.conversationID(in: .object(message), tracked: []))
        message["version"] = .integer(2)
        XCTAssertNil(CodexCompletionReadHintPolicy.conversationID(in: .object(message), tracked: [thread]))
        message = hint()
        var params = message["params"]!.objectValue!
        params["hostId"] = .string("remote")
        message["params"] = .object(params)
        XCTAssertNil(CodexCompletionReadHintPolicy.conversationID(in: .object(message), tracked: [thread]))
        params["hostId"] = .string("local")
        params["context"] = .object(["executionHostKey": .string(String(repeating: "x", count: 4_097))])
        message["params"] = .object(params)
        XCTAssertNil(CodexCompletionReadHintPolicy.conversationID(in: .object(message), tracked: [thread]))
    }
    private func hint() -> [String: CodexIPCValue] {
        ["type": .string("broadcast"), "sourceClientId": .string("independent-read-state-owner"),
         "method": .string("thread-read-state-changed"), "version": .integer(3), "params": .object([
            "hostId": .string("local"), "conversationId": .string(thread), "hasUnreadTurn": .bool(false),
            "context": .object(["executionHostKey": .string("synthetic-local-key"), "identity": .object([
                "kind": .string("chatgpt"), "accountId": .string("synthetic-account"), "userId": .string("synthetic-user")])])])]
    }
}
