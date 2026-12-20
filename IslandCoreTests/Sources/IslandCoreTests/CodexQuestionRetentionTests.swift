import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class CodexQuestionRetentionTests: XCTestCase {
    private let binding = CodexQuestionBinding(epoch: UUID(), ownerClientID: "owner")

    func testLongLivedConversationReclaimsOldTurnsWithoutReadmittingHistory() {
        let coordinator = CodexQuestionCoordinator()
        var history: [CodexNativeQuestionGroup] = []
        for turn in 0..<150 {
            let current = group("group-\(turn)", turn: "turn-\(turn)")
            history.append(current)
            coordinator.apply(snapshot: snapshot(history, revision: turn + 1, turn: current.turnID))
            XCTAssertEqual(coordinator.entries.map(\.id), [current.id])
        }
        coordinator.apply(snapshot: snapshot(history, revision: 151, turn: "turn-149"))
        XCTAssertEqual(coordinator.entries.map(\.id), ["group-149"])
    }

    func testFullOldCapacityIsReconciledBeforeOneNewTurnIsAdmitted() {
        let coordinator = CodexQuestionCoordinator()
        let old = (0..<128).map { group("old-\($0)") }
        coordinator.apply(snapshot: snapshot(old))
        XCTAssertEqual(coordinator.entries.count, 128)
        let next = group("next", turn: "next-turn")
        coordinator.apply(snapshot: snapshot(old + [next], revision: 2, turn: "next-turn"))
        XCTAssertEqual(coordinator.entries.map(\.id), ["next"])
        // The per-turn safety bound remains unchanged.
        let oversized = (0..<129).map { group("too-many-\($0)", turn: "oversized") }
        coordinator.apply(snapshot: snapshot(oversized, revision: 3, turn: "oversized"))
        XCTAssertEqual(coordinator.entries.map(\.id), ["next"])
    }

    func testFirstObservationDoesNotEnrollOldTurnOrAlreadyAnsweredHistory() {
        let coordinator = CodexQuestionCoordinator()
        let old = group("old", turn: "old-turn")
        let answered = group("answered")
        let pending = group("pending")
        coordinator.apply(snapshot: snapshot([old, answered, pending], answered: ["answered-q"]))
        XCTAssertEqual(coordinator.entries.map(\.id), ["pending"])
    }

    func testReceiptRetentionRequiresEveryDisplayOwnerToRelease() {
        let coordinator = CodexQuestionCoordinator()
        let old = group("old")
        let next = group("next", turn: "next-turn")
        coordinator.apply(snapshot: snapshot([old]))
        let firstDisplay = UUID(), secondDisplay = UUID()
        coordinator.setPresentationRetention(groupIDs: ["old"], owner: firstDisplay)
        coordinator.setPresentationRetention(groupIDs: ["old"], owner: secondDisplay)
        coordinator.apply(snapshot: snapshot([old, next], revision: 2, turn: "next-turn", answered: ["old-q"]))
        XCTAssertEqual(coordinator.entry(id: "old")?.currentState, .answered)
        coordinator.setPresentationRetention(groupIDs: [], owner: firstDisplay)
        XCTAssertNotNil(coordinator.entry(id: "old"))
        coordinator.setPresentationRetention(groupIDs: [], owner: secondDisplay)
        XCTAssertNil(coordinator.entry(id: "old"))
        coordinator.setPresentationRetention(groupIDs: ["missing"], owner: firstDisplay)
        coordinator.apply(snapshot: snapshot([old, next], revision: 3, turn: "next-turn", answered: ["old-q"]))
        XCTAssertEqual(coordinator.entries.map(\.id), ["next"])
    }

    func testInactiveTextAndChoiceDraftsSurviveTurnChangeUntilNativeAnswer() {
        let coordinator = CodexQuestionCoordinator()
        let text = group("text"), choice = group("choice"), blank = group("blank")
        coordinator.apply(snapshot: snapshot([text, choice, blank]))
        coordinator.setText(groupID: "text", questionID: "text-q", text: "  中文 draft  ")
        coordinator.setAnswerMode(groupID: "text", questionID: "text-q", mode: .selection)
        coordinator.selectOption(groupID: "choice", questionID: "choice-q", optionID: "a")
        coordinator.setAnswerMode(groupID: "choice", questionID: "choice-q", mode: .text)
        coordinator.apply(snapshot: snapshot([text, choice, blank], revision: 2, turn: "next-turn"))
        XCTAssertEqual(Set(coordinator.entries.map(\.id)), ["text", "choice"])
        XCTAssertEqual(coordinator.entry(id: "text")?.currentDraft?.text, "  中文 draft  ")
        XCTAssertEqual(coordinator.entry(id: "choice")?.currentDraft?.selectedOptionIDs, ["a"])
        coordinator.apply(snapshot: snapshot([text, choice], revision: 3, turn: "next-turn",
                                             answered: ["text-q", "choice-q"]))
        XCTAssertTrue(coordinator.entries.isEmpty)
    }

    func testSameEndedTurnAndNonAuthoritativeBoundariesDoNotRetire() {
        let coordinator = CodexQuestionCoordinator()
        let item = group("question")
        coordinator.apply(snapshot: snapshot([item]))
        coordinator.apply(snapshot: snapshot([item], revision: 2, running: false))
        XCTAssertEqual(coordinator.entry(id: item.id)?.availability, .turnEnded)
        coordinator.apply(snapshot: snapshot([], revision: 3, turn: nil))
        XCTAssertNotNil(coordinator.entry(id: item.id))
        coordinator.apply(snapshot: snapshot([], revision: 4, turn: "different", authoritative: false))
        coordinator.setPresentationRetention(groupIDs: [], owner: UUID())
        XCTAssertNotNil(coordinator.entry(id: item.id))
        coordinator.apply(snapshot: snapshot([], revision: 5, turn: "different"))
        XCTAssertNil(coordinator.entry(id: item.id))
    }

    func testBlockingWithdrawalCannotReviveWithinSameTurn() {
        let coordinator = CodexQuestionCoordinator()
        let item = group("blocking", kind: .blocking)
        coordinator.apply(snapshot: snapshot([item]))
        coordinator.apply(snapshot: snapshot([], revision: 2))
        coordinator.setPresentationRetention(groupIDs: [], owner: UUID())
        XCTAssertEqual(coordinator.entry(id: item.id)?.currentState, .withdrawn)
        coordinator.apply(snapshot: snapshot([item], revision: 3))
        XCTAssertEqual(coordinator.entry(id: item.id)?.currentState, .withdrawn)
        coordinator.apply(snapshot: snapshot([item], revision: 4, turn: "next-turn"))
        XCTAssertNotNil(coordinator.entry(id: item.id), "still pending native requests cannot retire")
        coordinator.apply(snapshot: snapshot([], revision: 5, turn: "next-turn"))
        XCTAssertNil(coordinator.entry(id: item.id))
    }

    func testUnsupportedEmptyBlockingRequestCanRetireAfterTurnBoundary() {
        let coordinator = CodexQuestionCoordinator()
        let item = CodexNativeQuestionGroup(id: "unsupported", hostID: "local", conversationID: "thread",
            turnID: "turn", sourceItemID: "unsupported-item", kind: .blocking, questions: [],
            unsupportedReason: "unsupported-question")
        coordinator.apply(snapshot: snapshot([item]))
        coordinator.apply(snapshot: snapshot([], revision: 2))
        XCTAssertNotNil(coordinator.entry(id: item.id))
        coordinator.apply(snapshot: snapshot([], revision: 3, turn: "next-turn"))
        XCTAssertNil(coordinator.entry(id: item.id))
    }

    func testDirtyAnsweredSessionRotationReleasesSnapshotCapacityAndRejectsOldScope() {
        let coordinator = CodexQuestionCoordinator()
        var oldThread = ""
        for index in 0..<40 {
            let thread = UUID().uuidString
            let item = group("session-\(index)", thread: thread)
            coordinator.setQuestionScope([thread])
            coordinator.apply(snapshot: snapshot([item], thread: thread))
            XCTAssertNotNil(coordinator.entry(id: item.id))
            coordinator.apply(snapshot: snapshot([item], revision: 2, thread: thread,
                                                 answered: ["\(item.id)-q"]))
            coordinator.requireFreshSnapshot(hostID: "local", conversationID: thread)
            if index == 0 { oldThread = thread }
        }
        coordinator.apply(snapshot: snapshot([group("stale", thread: oldThread)], revision: 100, thread: oldThread))
        XCTAssertNil(coordinator.entry(id: "stale"))
        XCTAssertEqual(coordinator.entries.count, 1)
    }

    func testFortyProtectedConversationsKeepCurrentQuestionsApprovalsAndRunningProofFresh() {
        let coordinator = CodexQuestionCoordinator()
        coordinator.bind(epoch: binding.epoch)
        coordinator.setDesktopConnectionState(.connected)
        coordinator.setCapabilities(blocking: true, asynchronous: true)
        for index in 0..<40 {
            let thread = String(format: "00000000-0000-0000-0000-%012d", index + 1)
            let item = group("draft-\(index)", thread: thread)
            let approval = CodexNativeApproval(id: "approval-\(index)", requestFingerprint: "fixture-\(index)",
                conversationID: thread, kind: .command, binding: binding, isCurrent: true)
            let approvals = CodexNativeApprovalProjection(entries: [approval], authoritative: true)
            let turn = CodexDesktopRunningTurn(taskIdentity: .init(source: "codex", id: thread), turnID: "turn")
            coordinator.setQuestionScope([thread])
            coordinator.setDesktopRunningScope([thread])
            coordinator.apply(snapshot: snapshot([item], thread: thread, approvals: approvals))
            XCTAssertNotNil(coordinator.entry(id: item.id), "Current question \(index) must not disappear behind retained drafts")
            XCTAssertEqual(coordinator.nativeApprovals, [approval])
            XCTAssertTrue(coordinator.isDesktopRunningTurnCurrent(turn), "Current running proof \(index) must still update")
            guard coordinator.entry(id: item.id) != nil else { return }
            coordinator.setText(groupID: item.id, questionID: "\(item.id)-q", text: "keep \(index)")

            coordinator.invalidate(conversationID: thread)
            // An ordinary capability update must not revive the dirty baseline.
            coordinator.setCapabilities(blocking: true, asynchronous: true)
            XCTAssertEqual(coordinator.entry(id: item.id)?.availability, .waitingForSnapshot)
            XCTAssertFalse(coordinator.isDesktopRunningTurnCurrent(turn))
            XCTAssertEqual(coordinator.nativeApprovals.first?.isCurrent, false)
            coordinator.apply(snapshot: snapshot([item], revision: 2, thread: thread, approvals: approvals))
            XCTAssertEqual(coordinator.entry(id: item.id)?.availability, .ready)
            XCTAssertTrue(coordinator.isDesktopRunningTurnCurrent(turn))
            XCTAssertEqual(coordinator.nativeApprovals, [approval])

            coordinator.setQuestionScope([])
            coordinator.setDesktopRunningScope([])
            // The service invalidates again when its queued unfollow removes the owner.
            coordinator.invalidate(conversationID: thread)
            coordinator.removeNativeApprovals(conversationID: thread)
        }
        XCTAssertEqual(coordinator.entries.count, 40)
        for index in 0..<40 {
            XCTAssertEqual(coordinator.entry(id: "draft-\(index)")?.currentDraft?.text, "keep \(index)")
        }
    }

    func testUnobservedScopeRotationCannotExhaustDirtyCapacityAndUnlockStaleBaseline() {
        let item = group("question")
        let transport = Transport(snapshot: snapshot([item]))
        let coordinator = makeCoordinator(transport)
        for index in 0..<32 {
            let thread = "unobserved-\(index)"
            coordinator.setQuestionScope([thread])
            coordinator.requireFreshSnapshot(hostID: "local", conversationID: thread)
            coordinator.setQuestionScope([])
        }
        coordinator.setQuestionScope(["thread"])
        coordinator.apply(snapshot: transport.snapshot)
        coordinator.selectOption(groupID: item.id, questionID: "question-q", optionID: "a")
        XCTAssertTrue(coordinator.canSubmit(groupID: item.id))

        coordinator.invalidate(conversationID: "thread")
        XCTAssertFalse(coordinator.canSubmit(groupID: item.id))
        coordinator.setCapabilities(blocking: true, asynchronous: true)
        XCTAssertEqual(coordinator.entry(id: item.id)?.availability, .waitingForSnapshot)
        XCTAssertFalse(coordinator.canSubmit(groupID: item.id),
                       "A capability update cannot replace the missing authoritative refresh")
        coordinator.apply(snapshot: snapshot([item], revision: 2))
        XCTAssertTrue(coordinator.canSubmit(groupID: item.id))
    }

    func testProtectedReentryRejectsOlderRevisionAndOldScopeBeforeAcceptingFreshSnapshot() {
        let coordinator = CodexQuestionCoordinator()
        let item = group("question")
        coordinator.setQuestionScope(["thread"])
        coordinator.apply(snapshot: snapshot([item], revision: 10))
        coordinator.setText(groupID: item.id, questionID: "question-q", text: "keep newer draft")
        let oldToken = coordinator.questionObservationToken("thread")
        let completionToken = coordinator.completionObservationToken("thread")
        coordinator.setQuestionScope([])
        coordinator.invalidate(conversationID: "thread")
        coordinator.setQuestionScope(["thread"])

        coordinator.apply(snapshot: snapshot([item], revision: 9, answered: ["question-q"]))
        coordinator.apply(snapshot: snapshot([item], revision: 100, answered: ["question-q"]),
                          completionToken: completionToken, questionToken: oldToken)
        XCTAssertEqual(coordinator.entry(id: item.id)?.currentState, .editing)
        XCTAssertEqual(coordinator.entry(id: item.id)?.revision, 10)
        XCTAssertEqual(coordinator.entry(id: item.id)?.availability, .waitingForSnapshot)
        XCTAssertEqual(coordinator.entry(id: item.id)?.currentDraft?.text, "keep newer draft")

        coordinator.apply(snapshot: snapshot([item], revision: 11))
        XCTAssertEqual(coordinator.entry(id: item.id)?.revision, 11)
        XCTAssertEqual(coordinator.entry(id: item.id)?.availability, .writeNotVerified)
    }

    func testReleasedAmbiguousSnapshotKeepsLatestOwnerAndRevisionBoundary() {
        let replacement = CodexQuestionBinding(epoch: binding.epoch, ownerClientID: "replacement")
        for (owner, revision) in [(binding, 20), (replacement, 1)] {
            let coordinator = CodexQuestionCoordinator()
            let item = group("question")
            coordinator.setQuestionScope(["thread"])
            coordinator.apply(snapshot: snapshot([item], revision: 10))
            coordinator.setText(groupID: item.id, questionID: "question-q", text: "keep ambiguous draft")
            coordinator.apply(snapshot: snapshot([item, item], revision: revision, owner: owner))
            XCTAssertEqual(coordinator.entry(id: item.id)?.availability, .unsupported)
            XCTAssertEqual(coordinator.entry(id: item.id)?.binding, binding,
                           "The ambiguous projection has not reconciled the old entry")
            coordinator.setQuestionScope([])
            coordinator.invalidate(conversationID: "thread")
            coordinator.setQuestionScope(["thread"])
            let retained = coordinator.entry(id: item.id)

            if owner != binding {
                coordinator.apply(snapshot: snapshot([item], revision: 99, answered: ["question-q"]))
                XCTAssertEqual(coordinator.entry(id: item.id), retained,
                               "The previous owner cannot return after an ambiguous replacement baseline")
            }
            coordinator.apply(snapshot: snapshot([item], revision: revision - 1,
                                                 answered: ["question-q"], owner: owner))
            XCTAssertEqual(coordinator.entry(id: item.id), retained)
            XCTAssertEqual(coordinator.entry(id: item.id)?.currentState, .editing)
            XCTAssertEqual(coordinator.entry(id: item.id)?.availability, .unsupported)
            XCTAssertEqual(coordinator.entry(id: item.id)?.currentDraft?.text, "keep ambiguous draft")
            coordinator.apply(snapshot: snapshot([item], revision: revision + 1, owner: owner))
            XCTAssertEqual(coordinator.entry(id: item.id)?.revision, revision + 1)
            XCTAssertEqual(coordinator.entry(id: item.id)?.binding, owner)
            XCTAssertEqual(coordinator.entry(id: item.id)?.availability, .writeNotVerified)
            XCTAssertEqual(coordinator.entry(id: item.id)?.currentDraft?.text, "keep ambiguous draft")
        }
    }

    func testScopeWithdrawalInsideSnapshotCallbackKeepsItsAcceptedRevisionFloor() {
        let coordinator = CodexQuestionCoordinator()
        let item = group("question")
        coordinator.setQuestionScope(["thread"])
        coordinator.apply(snapshot: snapshot([item], revision: 10))
        coordinator.setText(groupID: item.id, questionID: "question-q", text: "keep callback draft")
        coordinator.onCompletionReminderChange = { coordinator.setQuestionScope([]) }
        coordinator.apply(snapshot: snapshot([item], revision: 20))
        coordinator.onCompletionReminderChange = nil
        coordinator.invalidate(conversationID: "thread")
        coordinator.setQuestionScope(["thread"])

        coordinator.apply(snapshot: snapshot([item], revision: 19, answered: ["question-q"]))
        XCTAssertEqual(coordinator.entry(id: item.id)?.currentState, .editing)
        XCTAssertEqual(coordinator.entry(id: item.id)?.currentDraft?.text, "keep callback draft")
        coordinator.apply(snapshot: snapshot([item], revision: 21))
        XCTAssertEqual(coordinator.entry(id: item.id)?.revision, 21)
    }

    func testConfirmedAnswerSurvivesCallbackScopeWithdrawalUntilDisplayReleasesIt() {
        let coordinator = CodexQuestionCoordinator()
        let item = group("question")
        let displayOwner = UUID()
        coordinator.setQuestionScope(["thread"])
        coordinator.apply(snapshot: snapshot([item]))
        coordinator.setText(groupID: item.id, questionID: "question-q", text: "displayed draft")
        coordinator.setPresentationRetention(groupIDs: [item.id], owner: displayOwner)
        coordinator.onCompletionReminderChange = { coordinator.setQuestionScope([]) }
        coordinator.apply(snapshot: snapshot([item], revision: 2, answered: ["question-q"]))
        coordinator.onCompletionReminderChange = nil

        XCTAssertEqual(coordinator.entry(id: item.id)?.currentState, .answered,
                       "A display must retain the received confirmation even if its callback unfollows the session")
        XCTAssertEqual(coordinator.entry(id: item.id)?.currentDraft?.text, "displayed draft")
        coordinator.setQuestionScope(["thread"])
        coordinator.apply(snapshot: snapshot([item]))
        XCTAssertEqual(coordinator.entry(id: item.id)?.currentState, .answered)
        XCTAssertEqual(coordinator.entry(id: item.id)?.revision, 2)
        coordinator.setQuestionScope([])
        coordinator.setPresentationRetention(groupIDs: [], owner: displayOwner)
        XCTAssertNil(coordinator.entry(id: item.id), "The answered entry may retire only after its display releases it")
    }

    func testReplacementSnapshotInsideCompletionCallbackCannotBeOverwrittenByOuterSnapshot() {
        let replacement = CodexQuestionBinding(epoch: binding.epoch, ownerClientID: "replacement")
        for (owner, revision) in [(binding, 2), (replacement, 2), (binding, 1)] {
            let coordinator = CodexQuestionCoordinator()
            let outer = group("outer")
            let newer = group("newer", turn: "next-turn")
            coordinator.setQuestionScope(["thread"])
            coordinator.onCompletionReminderChange = {
                coordinator.onCompletionReminderChange = nil
                coordinator.apply(snapshot: self.snapshot([newer], revision: revision, turn: "next-turn", owner: owner))
            }
            coordinator.apply(snapshot: snapshot([outer]))

            XCTAssertEqual(coordinator.entries.map(\.id), [newer.id],
                           "Returning from the callback must not admit the superseded outer question")
            XCTAssertEqual(coordinator.entry(id: newer.id)?.revision, revision)
            XCTAssertEqual(coordinator.entry(id: newer.id)?.binding, owner)
            XCTAssertEqual(coordinator.entry(id: newer.id)?.availability, .writeNotVerified)
        }
    }

    func testOwnerReplacementAfterBaselineReleaseCannotReturnToTheRetiredOwner() {
        let coordinator = CodexQuestionCoordinator()
        let item = group("question")
        let replacement = CodexQuestionBinding(epoch: binding.epoch, ownerClientID: "replacement")
        coordinator.setQuestionScope(["thread"])
        coordinator.apply(snapshot: snapshot([item], revision: 10))
        coordinator.setText(groupID: item.id, questionID: "question-q", text: "keep owner draft")
        coordinator.setQuestionScope([])
        coordinator.invalidate(conversationID: "thread")
        coordinator.setQuestionScope(["thread"])
        coordinator.apply(snapshot: snapshot([item], owner: replacement))
        XCTAssertEqual(coordinator.entry(id: item.id)?.binding, replacement)

        coordinator.setQuestionScope([])
        coordinator.invalidate(conversationID: "thread")
        coordinator.setQuestionScope(["thread"])
        coordinator.apply(snapshot: snapshot([item], revision: 100, answered: ["question-q"]))
        XCTAssertEqual(coordinator.entry(id: item.id)?.binding, replacement)
        XCTAssertEqual(coordinator.entry(id: item.id)?.currentState, .editing)
        XCTAssertEqual(coordinator.entry(id: item.id)?.currentDraft?.text, "keep owner draft")
        coordinator.apply(snapshot: snapshot([item], revision: 2, owner: replacement))
        XCTAssertEqual(coordinator.entry(id: item.id)?.revision, 2)

        let reconnected = CodexQuestionBinding(epoch: UUID(), ownerClientID: replacement.ownerClientID)
        coordinator.bind(epoch: reconnected.epoch)
        coordinator.apply(snapshot: snapshot([item], owner: reconnected))
        XCTAssertEqual(coordinator.entry(id: item.id)?.binding, reconnected)
        XCTAssertEqual(coordinator.entry(id: item.id)?.revision, 1,
                       "A new connection epoch may restart revisions without losing the retained draft")
        XCTAssertEqual(coordinator.entry(id: item.id)?.currentDraft?.text, "keep owner draft")
    }

    func testAwaitingAndUnknownWritesSurviveUnfollowAndFreshReentry() async {
        for result in [CodexQuestionSendResult.accepted, .outcomeUnknown] {
            let item = group("question")
            let transport = Transport(snapshot: snapshot([item]))
            let coordinator = makeCoordinator(transport)
            coordinator.setQuestionScope(["thread"])
            coordinator.apply(snapshot: transport.snapshot)
            coordinator.setText(groupID: item.id, questionID: "question-q", text: "keep uncertain draft")
            transport.holdSend = true
            let pending = Task { await coordinator.submit(groupID: item.id) }
            await transport.waitUntil { transport.sendContinuation != nil }
            transport.finishSend(result)
            await pending.value
            let state = coordinator.entry(id: item.id)?.currentState
            XCTAssertTrue(state == .awaitingConfirmation || state == .outcomeUnknown)

            coordinator.setQuestionScope([])
            coordinator.invalidate(conversationID: "thread")
            coordinator.apply(snapshot: snapshot([item], revision: 2, answered: ["question-q"]))
            XCTAssertEqual(coordinator.entry(id: item.id)?.currentState, state)
            XCTAssertEqual(coordinator.entry(id: item.id)?.currentDraft?.text, "keep uncertain draft")
            coordinator.setQuestionScope(["thread"])
            coordinator.apply(snapshot: snapshot([item], revision: 2))
            XCTAssertEqual(coordinator.entry(id: item.id)?.currentState, state)
            XCTAssertFalse(coordinator.canSubmit(groupID: item.id))
            coordinator.apply(snapshot: snapshot([item], revision: 3, answered: ["question-q"]))
            XCTAssertEqual(coordinator.entry(id: item.id)?.currentState, .answered)
        }
    }

    func testOldObservationTokenCannotReopenRemovedAndReaddedScope() {
        let coordinator = CodexQuestionCoordinator()
        coordinator.setQuestionScope(["thread"])
        let token = coordinator.questionObservationToken("thread")
        let completionToken = coordinator.completionObservationToken("thread")
        coordinator.setQuestionScope([])
        coordinator.setQuestionScope(["thread"])
        XCTAssertNotEqual(token, coordinator.questionObservationToken("thread"))
        coordinator.apply(snapshot: snapshot([group("stale")]), completionToken: completionToken, questionToken: token)
        XCTAssertTrue(coordinator.entries.isEmpty)
        coordinator.apply(snapshot: snapshot([group("fresh")]))
        XCTAssertEqual(coordinator.entries.map(\.id), ["fresh"])
    }

    func testSynchronousScopeWithdrawalDuringCompletionCallbackCannotAdmitSnapshot() {
        let coordinator = CodexQuestionCoordinator()
        coordinator.setQuestionScope(["thread"])
        coordinator.onCompletionReminderChange = { coordinator.setQuestionScope([]) }
        coordinator.apply(snapshot: snapshot([group("stale")]))
        XCTAssertTrue(coordinator.entries.isEmpty)
    }

    func testScopeWithdrawalDuringPreflightNeverSendsOrUnlocksOnRejoin() async {
        let transport = Transport(snapshot: snapshot([group("question")]))
        transport.holdRefresh = true
        let coordinator = makeCoordinator(transport)
        coordinator.setQuestionScope(["thread"])
        coordinator.apply(snapshot: transport.snapshot)
        coordinator.selectOption(groupID: "question", questionID: "question-q", optionID: "a")
        let pending = Task { await coordinator.submit(groupID: "question") }
        await transport.waitUntil { transport.refreshContinuation != nil }
        XCTAssertEqual(coordinator.entry(id: "question")?.currentState, .submitting)
        coordinator.setQuestionScope([])
        XCTAssertFalse(coordinator.canSubmit(groupID: "question"))
        XCTAssertEqual(coordinator.entry(id: "question")?.availability, .waitingForSnapshot)
        coordinator.setQuestionScope(["thread"])
        transport.finishRefresh()
        await pending.value
        XCTAssertTrue(transport.sent.isEmpty)
        XCTAssertFalse(coordinator.canSubmit(groupID: "question"))
        XCTAssertEqual(coordinator.entry(id: "question")?.currentState, .editing)
        coordinator.apply(snapshot: snapshot([group("question")], revision: 2))
        XCTAssertTrue(coordinator.canSubmit(groupID: "question"))
    }

    func testExplicitRefreshFromOldScopeCannotClearNewScopesWait() async {
        let transport = Transport(snapshot: snapshot([group("question")]))
        transport.holdRefresh = true
        let coordinator = makeCoordinator(transport)
        coordinator.setQuestionScope(["thread"])
        coordinator.apply(snapshot: transport.snapshot)
        coordinator.setText(groupID: "question", questionID: "question-q", text: "keep")
        let pending = Task { await coordinator.refresh(groupID: "question") }
        await transport.waitUntil { transport.refreshContinuation != nil }
        coordinator.setQuestionScope([])
        coordinator.setQuestionScope(["thread"])
        transport.finishRefresh()
        await pending.value
        XCTAssertEqual(coordinator.entry(id: "question")?.availability, .waitingForSnapshot)
        XCTAssertFalse(coordinator.canSubmit(groupID: "question"))
    }

    func testInFlightAndUncertainWritesSurviveTurnChangesAndDisplayRelease() async {
        for result in [CodexQuestionSendResult.accepted, .outcomeUnknown] {
            let item = group("question")
            let transport = Transport(snapshot: snapshot([item]))
            let coordinator = makeCoordinator(transport)
            coordinator.apply(snapshot: transport.snapshot)
            coordinator.selectOption(groupID: item.id, questionID: "question-q", optionID: "a")
            transport.holdSend = true
            let pending = Task { await coordinator.submit(groupID: item.id) }
            await transport.waitUntil { transport.sendContinuation != nil }
            coordinator.apply(snapshot: snapshot([item], revision: 2, turn: "next-turn"))
            coordinator.setPresentationRetention(groupIDs: [], owner: UUID())
            XCTAssertEqual(coordinator.entry(id: item.id)?.currentState, .submitting)
            transport.finishSend(result)
            await pending.value
            XCTAssertEqual(coordinator.entry(id: item.id)?.currentState, .outcomeUnknown,
                           "a changed revision makes the old transport result uncertain")
            coordinator.apply(snapshot: snapshot([], revision: 3, turn: "another-turn"))
            XCTAssertNotNil(coordinator.entry(id: item.id))
            coordinator.apply(snapshot: snapshot([], revision: 4, turn: "another-turn", answered: ["question-q"]))
            XCTAssertNil(coordinator.entry(id: item.id))
        }
    }

    func testAwaitingConfirmationAndRemovedQuestionUnknownStateRemainProtected() async {
        let item = group("question")
        let transport = Transport(snapshot: snapshot([item]))
        let coordinator = makeCoordinator(transport)
        coordinator.apply(snapshot: transport.snapshot)
        coordinator.selectOption(groupID: item.id, questionID: "question-q", optionID: "a")
        await coordinator.submit(groupID: item.id)
        XCTAssertEqual(coordinator.entry(id: item.id)?.currentState, .awaitingConfirmation)
        coordinator.apply(snapshot: snapshot([item], revision: 2, turn: "next-turn"))
        coordinator.setPresentationRetention(groupIDs: [], owner: UUID())
        XCTAssertEqual(coordinator.entry(id: item.id)?.currentState, .awaitingConfirmation)
        let replacement = CodexNativeQuestionGroup(id: item.id, hostID: "local", conversationID: "thread",
            turnID: "turn", sourceItemID: item.sourceItemID, kind: .asynchronous,
            questions: [.init(id: "replacement-q", header: "", prompt: "Changed question", options: [], allowsFreeText: true)])
        coordinator.apply(snapshot: snapshot([replacement], revision: 3, turn: "next-turn"))
        XCTAssertEqual(coordinator.entry(id: item.id)?.states["question-q"], .outcomeUnknown)
        coordinator.apply(snapshot: snapshot([], revision: 4, turn: "next-turn"))
        XCTAssertNotNil(coordinator.entry(id: item.id), "unknown writes remain protected even if their question was removed")
    }

    private func makeCoordinator(_ transport: Transport) -> CodexQuestionCoordinator {
        let coordinator = CodexQuestionCoordinator(sender: { await transport.send($0) },
                                                  refresh: { _, _ in await transport.refresh() })
        coordinator.setCapabilities(blocking: true, asynchronous: true)
        return coordinator
    }

    private func group(_ id: String, thread: String = "thread", turn: String = "turn",
                       kind: CodexQuestionKind = .asynchronous) -> CodexNativeQuestionGroup {
        .init(id: id, hostID: "local", conversationID: thread, turnID: turn,
              sourceItemID: "\(id)-item", kind: kind,
              questions: [.init(id: "\(id)-q", header: "", prompt: "Choose an answer", options: [
                .init(id: "a", value: "A", label: "A")
              ], allowsFreeText: true)], requestID: kind == .blocking ? .integer(1) : nil)
    }

    private func snapshot(_ groups: [CodexNativeQuestionGroup], revision: Int = 1, thread: String = "thread",
                          turn: String? = "turn", running: Bool = true, answered: Set<String> = [],
                          authoritative: Bool = true, owner: CodexQuestionBinding? = nil,
                          approvals: CodexNativeApprovalProjection? = nil) -> CodexQuestionSnapshot {
        .init(hostID: "local", conversationID: thread, revision: revision, binding: owner ?? binding,
              groups: groups, answeredQuestionIDs: answered, currentTurnID: turn,
              currentTurnIsRunning: running, authoritative: authoritative, nativeApprovals: approvals)
    }

    @MainActor private final class Transport {
        var snapshot: CodexQuestionSnapshot
        var sent: [CodexQuestionSubmission] = []
        var holdRefresh = false
        var holdSend = false
        var refreshContinuation: CheckedContinuation<CodexQuestionSnapshot?, Never>?
        var sendContinuation: CheckedContinuation<CodexQuestionSendResult, Never>?
        init(snapshot: CodexQuestionSnapshot) { self.snapshot = snapshot }
        func refresh() async -> CodexQuestionSnapshot? {
            if holdRefresh { return await withCheckedContinuation { refreshContinuation = $0 } }
            return snapshot
        }
        func send(_ submission: CodexQuestionSubmission) async -> CodexQuestionSendResult {
            sent.append(submission)
            if holdSend { return await withCheckedContinuation { sendContinuation = $0 } }
            return .accepted
        }
        func finishRefresh() { refreshContinuation?.resume(returning: snapshot); refreshContinuation = nil }
        func finishSend(_ result: CodexQuestionSendResult) { sendContinuation?.resume(returning: result); sendContinuation = nil }
        func waitUntil(_ condition: () -> Bool) async {
            for _ in 0..<1_000 {
                if condition() { return }
                await Task.yield()
            }
            XCTFail("Expected mock transport suspension")
        }
    }
}
