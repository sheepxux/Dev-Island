import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class CodexQuestionCoordinatorTests: XCTestCase {
    private let binding = CodexQuestionBinding(epoch: UUID(), ownerClientID: "owner")

    func testDesktopConnectionStatusIsIndependentOfSnapshotsAndWriteCapability() {
        let fixture = setup(verified: false)
        choose(fixture.coordinator)
        XCTAssertEqual(fixture.coordinator.desktopConnectionState, .stopped)
        fixture.coordinator.setDesktopConnectionState(.connected)
        XCTAssertEqual(fixture.coordinator.desktopConnectionState, .connected)
        XCTAssertFalse(fixture.coordinator.canSubmit(groupID: "group"),
                       "a transport status is not a per-question write capability")
        fixture.coordinator.apply(snapshot: fixture.transport.snapshot)
        XCTAssertEqual(fixture.coordinator.desktopConnectionState, .connected)
        fixture.coordinator.setDesktopConnectionState(.unsupportedVersion)
        fixture.coordinator.apply(snapshot: fixture.transport.snapshot)
        XCTAssertEqual(fixture.coordinator.desktopConnectionState, .unsupportedVersion,
                       "snapshots must not overwrite the service's connection diagnosis")
    }

    func testCapabilityDefaultsOffAndDuplicateSnapshotPreservesDrafts() async {
        let fixture = setup(verified: false)
        choose(fixture.coordinator)
        fixture.coordinator.apply(snapshot: fixture.transport.snapshot)
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentDraft?.selectedOptionIDs, ["a"])
        XCTAssertFalse(fixture.coordinator.canSubmit(groupID: "group"))
        await fixture.coordinator.submit(groupID: "group")
        XCTAssertEqual(fixture.transport.sent.count, 0)
        XCTAssertEqual(fixture.transport.refreshCount, 0)
    }

    func testSameTextDifferentNativeIDsKeepsIndependentDrafts() {
        let fixture = setup(questions: [question("q1"), question("q2")])
        choose(fixture.coordinator, questionID: "q1")
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.drafts["q1"]?.selectedOptionIDs, ["a"])
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.drafts["q2"]?.selectedOptionIDs, [])
    }

    func testBlockingRequiresWholeGroupButAsyncCanAnswerOneQuestion() async {
        let blocking = setup(kind: .blocking, questions: [question("q1"), question("q2")])
        choose(blocking.coordinator, questionID: "q1")
        XCTAssertFalse(blocking.coordinator.canSubmit(groupID: "group"))
        choose(blocking.coordinator, questionID: "q2")
        await blocking.coordinator.submit(groupID: "group")
        XCTAssertEqual(blocking.transport.sent.first?.answers.map(\.questionID), ["q1", "q2"])

        let async = setup(questions: [question("q1"), question("q2")])
        choose(async.coordinator, questionID: "q1")
        XCTAssertTrue(async.coordinator.canSubmit(groupID: "group"))
        await async.coordinator.submit(groupID: "group")
        XCTAssertEqual(async.transport.sent.first?.answers.map(\.questionID), ["q1"])
        XCTAssertEqual(async.coordinator.entry(id: "group")?.states["q2"], .editing)
    }

    func testBlockingOptimisticSuccessOrResolvedFlagNeverMeansAnswered() async {
        let fixture = setup(kind: .blocking)
        choose(fixture.coordinator)
        await fixture.coordinator.submit(groupID: "group")
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentState, .outcomeUnknown)
        fixture.coordinator.apply(snapshot: .init(hostID: "local", conversationID: "thread", revision: 2,
            binding: binding, groups: [group(kind: .blocking)], resolvedGroupIDs: ["group"]))
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentState, .outcomeUnknown)
        fixture.coordinator.apply(snapshot: snapshot(groups: [], revision: 3))
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentState, .withdrawn)
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentDraft?.selectedOptionIDs, ["a"])
        await fixture.coordinator.submit(groupID: "group")
        XCTAssertEqual(fixture.transport.sent.count, 1)
    }

    func testIndependentEmptyConversationRetirementDoesNotExhaustSnapshotLimit() {
        let coordinator = CodexQuestionCoordinator()
        for index in 0..<40 {
            let thread = "thread-\(index)"
            coordinator.apply(snapshot: .init(hostID: "openclaw-local", conversationID: thread,
                revision: 1, binding: binding, groups: []))
            coordinator.retireQuestionConversations(hostID: "openclaw-local", keeping: [])
        }
        let latest = CodexNativeQuestionGroup(id: "latest", hostID: "openclaw-local", conversationID: "latest-thread",
            turnID: "turn", sourceItemID: "item", kind: .blocking, questions: [question()], requestID: .string("request"))
        coordinator.apply(snapshot: .init(hostID: "openclaw-local", conversationID: "latest-thread",
            revision: 1, binding: binding, groups: [latest]))
        XCTAssertNotNil(coordinator.entry(id: "latest"))
        coordinator.retireQuestionConversations(hostID: "openclaw-local", keeping: [])
        coordinator.apply(snapshot: .init(hostID: "openclaw-local", conversationID: "latest-thread",
            revision: 0, binding: binding, groups: []))
        XCTAssertEqual(coordinator.entry(id: "latest")?.currentState, .editing,
                       "A pending conversation must retain its revision boundary")
    }

    func testModeSwitchPreservesBothDraftsButSendsOnlyExactText() async {
        let fixture = setup()
        choose(fixture.coordinator)
        let exact = "  中文 🧑🏽‍💻\nsecond line  "
        fixture.coordinator.setText(groupID: "group", questionID: "q", text: exact)
        fixture.coordinator.setAnswerMode(groupID: "group", questionID: "q", mode: .selection)
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentDraft?.text, exact)
        fixture.coordinator.setAnswerMode(groupID: "group", questionID: "q", mode: .text)
        await fixture.coordinator.submit(groupID: "group")
        XCTAssertEqual(fixture.transport.sent.first?.answers.first?.values, [exact])
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentDraft?.selectedOptionIDs, ["a"])
    }

    func testTextValidationUsesUTF8WithoutTruncationAndMultiSelectionUsesNativeOrder() async {
        let fixture = setup(questions: [question("q", multiple: true)])
        fixture.coordinator.setText(groupID: "group", questionID: "q", text: " \n ")
        XCTAssertFalse(fixture.coordinator.canSubmit(groupID: "group"))
        let large = String(repeating: "界", count: 6_000)
        fixture.coordinator.setText(groupID: "group", questionID: "q", text: large)
        XCTAssertFalse(fixture.coordinator.canSubmit(groupID: "group"))
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentDraft?.text, large)
        choose(fixture.coordinator, optionID: "b")
        choose(fixture.coordinator)
        await fixture.coordinator.submit(groupID: "group")
        XCTAssertEqual(fixture.transport.sent.first?.answers.first?.values, ["A, exact", "B\nexact"])
    }

    func testOriginalTurnEndingKeepsDraftAndNeverStartsAnotherTurn() async {
        let fixture = setup()
        choose(fixture.coordinator)
        fixture.transport.snapshot = snapshot(groups: [group()], revision: 2, currentTurn: "new-turn")
        fixture.coordinator.apply(snapshot: fixture.transport.snapshot)
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.availability, .turnEnded)
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentDraft?.selectedOptionIDs, ["a"])
        await fixture.coordinator.submit(groupID: "group")
        XCTAssertTrue(fixture.transport.sent.isEmpty)
    }

    func testPreflightDetectsTurnEndingBeforeAnySend() async {
        let fixture = setup()
        choose(fixture.coordinator)
        fixture.transport.snapshot = snapshot(groups: [group()], revision: 2, running: false)
        await fixture.coordinator.submit(groupID: "group")
        XCTAssertTrue(fixture.transport.sent.isEmpty)
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.availability, .turnEnded)
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentState, .editing)
    }

    func testDuplicateClickAndProvisionalSuccessCannotSendAgain() async {
        let fixture = setup()
        fixture.transport.suspend = true
        choose(fixture.coordinator)
        let first = Task { await fixture.coordinator.submit(groupID: "group") }
        await fixture.transport.waitForSend()
        await fixture.coordinator.submit(groupID: "group")
        fixture.transport.finish(.accepted)
        await first.value
        await fixture.coordinator.submit(groupID: "group")
        XCTAssertEqual(fixture.transport.sent.count, 1)
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentState, .awaitingConfirmation)
    }

    func testNativeResolutionWinsOverLateTransportFailureAndDuplicateSnapshots() async {
        let fixture = setup()
        fixture.transport.suspend = true
        choose(fixture.coordinator)
        let pending = Task { await fixture.coordinator.submit(groupID: "group") }
        await fixture.transport.waitForSend()
        fixture.coordinator.apply(snapshot: snapshot(groups: [group()], revision: 2, answered: ["q"]))
        fixture.transport.finish(.outcomeUnknown)
        await pending.value
        fixture.coordinator.apply(snapshot: snapshot(groups: [group()], revision: 1))
        fixture.coordinator.apply(snapshot: snapshot(groups: [group()], revision: 3))
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentState, .answered)
        XCTAssertFalse(fixture.coordinator.canSubmit(groupID: "group"))
    }

    func testDisconnectDuringSendIsUnknownAndReconnectNeverResends() async {
        let fixture = setup()
        fixture.transport.suspend = true
        choose(fixture.coordinator)
        let pending = Task { await fixture.coordinator.submit(groupID: "group") }
        await fixture.transport.waitForSend()
        fixture.coordinator.disconnect()
        let nextBinding = CodexQuestionBinding(epoch: UUID(), ownerClientID: "new-owner")
        fixture.coordinator.bind(epoch: nextBinding.epoch)
        fixture.coordinator.apply(snapshot: snapshot(groups: [group()], revision: 1, binding: nextBinding))
        fixture.transport.finish(.accepted)
        await pending.value
        fixture.coordinator.apply(snapshot: snapshot(groups: [group()], revision: 99))
        await fixture.coordinator.submit(groupID: "group")
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentState, .outcomeUnknown)
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.binding, nextBinding)
        XCTAssertEqual(fixture.transport.sent.count, 1)
    }

    func testOwnerReplacementInvalidatesLateCallbackWithoutLosingDraft() async {
        let fixture = setup()
        fixture.transport.suspend = true
        choose(fixture.coordinator)
        let pending = Task { await fixture.coordinator.submit(groupID: "group") }
        await fixture.transport.waitForSend()
        let owner = CodexQuestionBinding(epoch: binding.epoch, ownerClientID: "new-owner")
        fixture.coordinator.apply(snapshot: snapshot(groups: [group()], revision: 1, binding: owner))
        fixture.transport.finish(.notApplied)
        await pending.value
        fixture.coordinator.apply(snapshot: snapshot(groups: [group()], revision: 10))
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.binding, owner)
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentState, .outcomeUnknown)
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentDraft?.selectedOptionIDs, ["a"])
    }

    func testChangedRevisionDuringSendCannotApplyOldSuccess() async {
        let fixture = setup()
        fixture.transport.suspend = true
        choose(fixture.coordinator)
        let pending = Task { await fixture.coordinator.submit(groupID: "group") }
        await fixture.transport.waitForSend()
        fixture.coordinator.apply(snapshot: snapshot(groups: [group()], revision: 2))
        fixture.transport.finish(.accepted)
        await pending.value
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentState, .outcomeUnknown)
    }

    func testNotAppliedRequiresExplicitSuccessfulRefreshBeforeRetry() async {
        let fixture = setup()
        fixture.transport.result = .notApplied
        choose(fixture.coordinator)
        await fixture.coordinator.submit(groupID: "group")
        fixture.coordinator.apply(snapshot: snapshot(groups: [group()], revision: 2))
        XCTAssertFalse(fixture.coordinator.canSubmit(groupID: "group"))
        fixture.transport.snapshot = snapshot(groups: [group()], revision: 2)
        await fixture.coordinator.refresh(groupID: "group")
        XCTAssertTrue(fixture.coordinator.canSubmit(groupID: "group"))
        fixture.transport.result = .accepted
        await fixture.coordinator.submit(groupID: "group")
        XCTAssertEqual(fixture.transport.sent.count, 2)
    }

    func testUnknownOutcomeCannotBeClearedByRefreshOrSelection() async {
        let fixture = setup()
        fixture.transport.result = .outcomeUnknown
        choose(fixture.coordinator)
        await fixture.coordinator.submit(groupID: "group")
        await fixture.coordinator.refresh(groupID: "group")
        choose(fixture.coordinator, optionID: "b")
        XCTAssertFalse(fixture.coordinator.canSubmit(groupID: "group"))
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentDraft?.selectedOptionIDs, ["a"])
    }

    func testPartialAsyncNativeAnswerPreservesSiblingDraftAndPaging() {
        let questions = [question("q1"), question("q2")]
        let fixture = setup(questions: questions)
        choose(fixture.coordinator, questionID: "q2", optionID: "b")
        fixture.coordinator.apply(snapshot: snapshot(groups: [group(questions: questions)], revision: 2, answered: ["q1"]))
        fixture.coordinator.setPage(groupID: "group", index: 1)
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.states["q1"], .answered)
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentDraft?.selectedOptionIDs, ["b"])
        XCTAssertTrue(fixture.coordinator.canSubmit(groupID: "group"))
    }

    func testInvalidationStaysDisabledAcrossCapabilityUpdatesUntilFreshSnapshot() {
        let fixture = setup()
        choose(fixture.coordinator)
        fixture.coordinator.invalidate(conversationID: "thread")
        fixture.coordinator.setCapabilities(blocking: true, asynchronous: true)
        XCTAssertFalse(fixture.coordinator.canSubmit(groupID: "group"))
        fixture.coordinator.apply(snapshot: snapshot(groups: [group()], revision: 2))
        XCTAssertTrue(fixture.coordinator.canSubmit(groupID: "group"))
    }

    func testRemovedBlockingRequestIsWithdrawnNotSuccessfulReceipt() {
        let fixture = setup(kind: .blocking)
        choose(fixture.coordinator)
        fixture.coordinator.apply(snapshot: snapshot(groups: [], revision: 2))
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentState, .withdrawn)
        XCTAssertFalse(fixture.coordinator.canSubmit(groupID: "group"))
    }

    func testUnknownSnapshotAndDuplicateGroupIDsCannotUnlockExistingDraft() {
        let fixture = setup()
        choose(fixture.coordinator)
        fixture.coordinator.apply(snapshot: CodexQuestionSnapshot(hostID: "local", conversationID: "thread", revision: 2,
            binding: binding, groups: [], currentTurnID: "turn", currentTurnIsRunning: true, authoritative: false))
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentState, .editing)
        XCTAssertFalse(fixture.coordinator.canSubmit(groupID: "group"))
        fixture.coordinator.apply(snapshot: snapshot(groups: [group(), group()], revision: 3))
        fixture.coordinator.setCapabilities(blocking: true, asynchronous: true)
        XCTAssertFalse(fixture.coordinator.canSubmit(groupID: "group"))
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentDraft?.selectedOptionIDs, ["a"])
    }

    func testChangingOneThreadsOwnerDoesNotRetireAnotherThreadsOwner() {
        let fixture = setup()
        let other = CodexNativeQuestionGroup(id: "other-group", hostID: "local", conversationID: "other-thread", turnID: "turn",
            sourceItemID: "other-item", kind: .asynchronous, questions: [question()])
        fixture.coordinator.apply(snapshot: CodexQuestionSnapshot(hostID: "local", conversationID: "other-thread", revision: 1,
            binding: binding, groups: [other], currentTurnID: "turn", currentTurnIsRunning: true))
        fixture.coordinator.selectOption(groupID: "other-group", questionID: "q", optionID: "a")
        let replacement = CodexQuestionBinding(epoch: binding.epoch, ownerClientID: "new-owner")
        fixture.coordinator.apply(snapshot: snapshot(groups: [group()], revision: 1, binding: replacement))
        fixture.coordinator.setCapabilities(blocking: true, asynchronous: true)
        XCTAssertTrue(fixture.coordinator.canSubmit(groupID: "other-group"))
    }

    func testDisconnectBeforeSendRetainsEditableDraftUntilExplicitNewEpochBind() {
        let fixture = setup()
        choose(fixture.coordinator)
        fixture.coordinator.disconnect()
        fixture.coordinator.apply(snapshot: snapshot(groups: [group()], revision: 99))
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.availability, .disconnected)
        let next = CodexQuestionBinding(epoch: UUID(), ownerClientID: "owner")
        fixture.coordinator.bind(epoch: next.epoch)
        fixture.coordinator.apply(snapshot: snapshot(groups: [group()], revision: 1, binding: next))
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentDraft?.selectedOptionIDs, ["a"])
        XCTAssertTrue(fixture.coordinator.canSubmit(groupID: "group"))
    }

    func testMissingAsyncQuestionInFreshSnapshotRetainsDraftButCannotSend() async {
        let fixture = setup()
        choose(fixture.coordinator)
        fixture.transport.snapshot = snapshot(groups: [], revision: 2)
        await fixture.coordinator.submit(groupID: "group")
        XCTAssertTrue(fixture.transport.sent.isEmpty)
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentDraft?.selectedOptionIDs, ["a"])
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.availability, .waitingForSnapshot)
        XCTAssertFalse(fixture.coordinator.canSubmit(groupID: "group"))
    }

    func testDisconnectAfterProvisionalSuccessMarksOutcomeUnknown() async {
        let fixture = setup()
        choose(fixture.coordinator)
        await fixture.coordinator.submit(groupID: "group")
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentState, .awaitingConfirmation)
        fixture.coordinator.disconnect()
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentState, .outcomeUnknown)
    }

    func testEndedTurnStaysEndedWhileRefreshingUntilAnAuthoritativeSnapshot() async {
        let fixture = setup()
        choose(fixture.coordinator)
        fixture.coordinator.apply(snapshot: snapshot(groups: [group()], revision: 2, running: false))

        fixture.coordinator.requireFreshSnapshot(hostID: "local", conversationID: "thread")
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.availability, .turnEnded)
        fixture.coordinator.setCapabilities(blocking: true, asynchronous: true)
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.availability, .turnEnded)
        fixture.coordinator.apply(snapshot: CodexQuestionSnapshot(hostID: "local", conversationID: "thread", revision: 3,
            binding: binding, groups: [group()], currentTurnID: "turn", currentTurnIsRunning: true, authoritative: false))
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.availability, .turnEnded)
        await fixture.coordinator.submit(groupID: "group")
        XCTAssertTrue(fixture.transport.sent.isEmpty)
        XCTAssertEqual(fixture.transport.refreshCount, 0)

        fixture.coordinator.apply(snapshot: snapshot(groups: [group()], revision: 4))
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.availability, .ready)
        XCTAssertTrue(fixture.coordinator.canSubmit(groupID: "group"))
    }

    func testEndedTurnDoesNotBecomePendingDuringDisconnectOrRebind() {
        let fixture = setup()
        choose(fixture.coordinator)
        fixture.coordinator.apply(snapshot: snapshot(groups: [group()], revision: 2, running: false))
        fixture.coordinator.disconnect()
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.availability, .turnEnded)
        let next = CodexQuestionBinding(epoch: UUID(), ownerClientID: "new-owner")
        fixture.coordinator.bind(epoch: next.epoch)
        fixture.coordinator.setCapabilities(blocking: true, asynchronous: true)
        fixture.coordinator.invalidate(conversationID: "thread")
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.availability, .turnEnded)
        XCTAssertFalse(fixture.coordinator.canSubmit(groupID: "group"))
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.currentDraft?.selectedOptionIDs, ["a"])

        fixture.coordinator.apply(snapshot: snapshot(groups: [group()], binding: next, running: false))
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.availability, .turnEnded)
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.binding, next)
    }

    func testUnsupportedQuestionStaysUnsupportedAcrossRefreshAndReconnect() async {
        let fixture = setup()
        let unsupported = CodexNativeQuestionGroup(id: "group", hostID: "local", conversationID: "thread",
            turnID: "turn", sourceItemID: "item", kind: .asynchronous, questions: [], unsupportedReason: "unsupported-question")
        fixture.coordinator.apply(snapshot: snapshot(groups: [unsupported], revision: 2))
        fixture.coordinator.invalidate(conversationID: "thread")
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.availability, .unsupported)
        fixture.coordinator.disconnect()
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.availability, .unsupported)
        let next = CodexQuestionBinding(epoch: UUID(), ownerClientID: "new-owner")
        fixture.coordinator.bind(epoch: next.epoch)
        fixture.coordinator.setCapabilities(blocking: true, asynchronous: true)
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.availability, .unsupported)
        await fixture.coordinator.submit(groupID: "group")
        XCTAssertTrue(fixture.transport.sent.isEmpty)

        fixture.coordinator.apply(snapshot: snapshot(groups: [unsupported], binding: next))
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.availability, .unsupported)
        fixture.coordinator.apply(snapshot: snapshot(groups: [group()], revision: 2, binding: next))
        choose(fixture.coordinator)
        XCTAssertEqual(fixture.coordinator.entry(id: "group")?.availability, .ready)
        XCTAssertTrue(fixture.coordinator.canSubmit(groupID: "group"))
    }

    private func setup(kind: CodexQuestionKind = .asynchronous, questions: [CodexNativeQuestion]? = nil,
                       verified: Bool = true) -> (coordinator: CodexQuestionCoordinator, transport: Transport) {
        let initial = snapshot(groups: [group(kind: kind, questions: questions)])
        let transport = Transport(snapshot: initial)
        let coordinator = CodexQuestionCoordinator(sender: { await transport.send($0) }, refresh: { _, _ in
            transport.refreshCount += 1
            return transport.snapshot
        })
        coordinator.setCapabilities(blocking: verified, asynchronous: verified)
        coordinator.apply(snapshot: initial)
        return (coordinator, transport)
    }
    private func choose(_ coordinator: CodexQuestionCoordinator, questionID: String = "q", optionID: String = "a") {
        coordinator.selectOption(groupID: "group", questionID: questionID, optionID: optionID)
    }
    private func question(_ id: String = "q", multiple: Bool = false) -> CodexNativeQuestion {
        CodexNativeQuestion(id: id, header: "", prompt: "same text", options: [
            .init(id: "a", value: "A, exact", label: "A"), .init(id: "b", value: "B\nexact", label: "B")
        ], allowsFreeText: true, allowsMultipleSelection: multiple)
    }
    private func group(kind: CodexQuestionKind = .asynchronous, questions: [CodexNativeQuestion]? = nil) -> CodexNativeQuestionGroup {
        CodexNativeQuestionGroup(id: "group", hostID: "local", conversationID: "thread", turnID: "turn",
            sourceItemID: "item", kind: kind, questions: questions ?? [question()], requestID: kind == .blocking ? .integer(7) : nil)
    }
    private func snapshot(groups: [CodexNativeQuestionGroup], revision: Int = 1, binding: CodexQuestionBinding? = nil,
                          answered: Set<String> = [], currentTurn: String = "turn", running: Bool = true) -> CodexQuestionSnapshot {
        CodexQuestionSnapshot(hostID: "local", conversationID: "thread", revision: revision, binding: binding ?? self.binding,
            groups: groups, answeredQuestionIDs: answered, currentTurnID: currentTurn, currentTurnIsRunning: running)
    }

    @MainActor private final class Transport {
        var snapshot: CodexQuestionSnapshot
        var sent: [CodexQuestionSubmission] = []
        var refreshCount = 0
        var result = CodexQuestionSendResult.accepted
        var suspend = false
        var continuation: CheckedContinuation<CodexQuestionSendResult, Never>?
        init(snapshot: CodexQuestionSnapshot) { self.snapshot = snapshot }
        func send(_ submission: CodexQuestionSubmission) async -> CodexQuestionSendResult {
            sent.append(submission)
            if suspend { return await withCheckedContinuation { continuation = $0 } }
            return result
        }
        func finish(_ result: CodexQuestionSendResult) { continuation?.resume(returning: result); continuation = nil }
        func waitForSend() async {
            for _ in 0..<1_000 {
                if continuation != nil { return }
                await Task.yield()
            }
            XCTFail("Mock transport was never invoked")
        }
    }
}
