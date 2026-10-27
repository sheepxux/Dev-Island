import XCTest
@testable import IslandCore

@MainActor
final class TaskStoreCodexCompletionReminderTests: XCTestCase {
    private let thread = UUID().uuidString
    private let binding = CodexQuestionBinding(epoch: UUID(), ownerClientID: "owner")

    func testMergedStatusTurnAndLifecycleAllGateReminderEmission() async {
        let store = TaskStore.presentationFixture()
        await store.applyCodexSessionObservations([observation("one", status: .completed)])
        let identity = TaskIdentity(source: "codex", id: thread)
        XCTAssertTrue(store.permitsCodexCompletionReminder(for: identity, turnID: "one"))
        XCTAssertFalse(store.permitsCodexCompletionReminder(for: identity, turnID: "other"))
        await store.applyCodexSessionObservations([observation("one", status: .running)])
        XCTAssertFalse(store.permitsCodexCompletionReminder(for: identity, turnID: "one"))
        await store.applyCodexSessionObservations([observation("one", status: .completed)])
        store.handleSystemWillSleep()
        XCTAssertFalse(store.permitsCodexCompletionReminder(for: identity, turnID: "one"))
        await store.handleSystemDidWake()
        XCTAssertTrue(store.permitsCodexCompletionReminder(for: identity, turnID: "one"))
        store.setCodexSessionMonitoringEnabled(false)
        XCTAssertFalse(store.permitsCodexCompletionReminder(for: identity, turnID: "one"))
        _ = await store.shutdown()
    }

    func testActualRunningHookRetiresOldNativeCandidateEvenAfterNextHookCompletes() async {
        let store = TaskStore.presentationFixture()
        await store.applyCodexSessionObservations([observation("one", status: .completed)])
        prepare(store, turn: "one")
        XCTAssertEqual(store.codexQuestions.completionReminderCandidates.count, 1)
        await store.ingestLocalAgentEvent(source: "codex", event: .init(sessionId: thread, action: .running))
        XCTAssertTrue(store.codexQuestions.completionReminderCandidates.isEmpty)
        await store.applyLocalSnapshot(source: "codex", [task(.running)])
        await store.applyLocalSnapshot(source: "codex", [task(.completed)])
        store.codexQuestions.apply(snapshot: snapshot("one", phase: .completed, revision: 2))
        XCTAssertTrue(store.codexQuestions.completionReminderCandidates.isEmpty,
                      "A late same-revision native T1 cannot revive after a real new Hook")
    }

    func testPassiveNewTurnRetiresLaggingNativeCompletionButPreservesNativeAlreadyAtNewTurn() async {
        for nativeAhead in [false, true] {
            let store = TaskStore.presentationFixture()
            await store.applyCodexSessionObservations([observation("one", status: .completed)])
            prepare(store, turn: nativeAhead ? "two" : "one")
            await store.applyCodexSessionObservations([observation("two", status: .running)])
            XCTAssertEqual(store.codexQuestions.completionReminderCandidates.count, nativeAhead ? 1 : 0)
            await store.applyCodexSessionObservations([observation("two", status: .completed)])
            if !nativeAhead {
                store.codexQuestions.apply(snapshot: snapshot("one", phase: .completed, revision: 2))
                XCTAssertTrue(store.codexQuestions.completionReminderCandidates.isEmpty)
            }
        }
    }

    func testSilentTaskAndPendingRequestChangesReachCleanupCallback() async {
        let store = TaskStore.presentationFixture()
        var callbacks = 0
        store.onCodexCompletionReminderContextChange = { callbacks += 1 }
        await store.applyCodexSessionObservations([observation("one", status: .completed)], isInitialSnapshot: true)
        XCTAssertGreaterThan(callbacks, 0, "Historical silence must not hide context changes from cleanup")
        let beforeRequest = callbacks
        let request = AgentActionRequest(source: "codex", sessionId: thread, kind: .permission,
                                         title: "Fixture", message: "Fixture")
        let response = Task { await store.awaitActionResponse(for: request) }
        for _ in 0..<100 where store.pendingActionRequests.isEmpty { await Task.yield() }
        XCTAssertFalse(store.pendingActionRequests.isEmpty)
        XCTAssertGreaterThan(callbacks, beforeRequest)
        XCTAssertFalse(store.permitsCodexCompletionReminder(for: request.taskIdentity, turnID: "one"))
        _ = store.deferActionRequestToAgent(request.id)
        _ = await response.value
        let beforeShutdown = callbacks
        _ = await store.shutdown()
        XCTAssertGreaterThan(callbacks, beforeShutdown)
    }

    func testChildAndUnknownIdentityNeverPassMergedGate() {
        var child = task(.completed)
        child.parentIdentity = .init(source: "codex", id: UUID().uuidString)
        let store = TaskStore.presentationFixture(tasks: [child])
        XCTAssertFalse(store.permitsCodexCompletionReminder(for: child.identity, turnID: "one"))
        XCTAssertFalse(store.permitsCodexCompletionReminder(for: .init(source: "codex", id: UUID().uuidString)))
    }

    private func prepare(_ store: TaskStore, turn: String) {
        store.codexQuestions.bind(epoch: binding.epoch)
        store.codexQuestions.setDesktopConnectionState(.connected)
        store.codexQuestions.setCompletionReminderScope([thread])
        store.codexQuestions.setCompletionReminderTrackingEnabled(true)
        store.codexQuestions.apply(snapshot: snapshot(turn, phase: .inProgress, revision: 1))
        store.codexQuestions.apply(snapshot: snapshot(turn, phase: .completed, revision: 2))
    }

    private func snapshot(_ turn: String, phase: CodexCompletionReadProjection.Phase, revision: Int) -> CodexQuestionSnapshot {
        .init(hostID: "local", conversationID: thread, revision: revision, binding: binding, groups: [],
              currentTurnID: turn, currentTurnIsRunning: phase == .inProgress,
              completionRead: .init(turnID: turn, phase: phase, hasUnreadTurn: true))
    }

    private func observation(_ turn: String, status: TaskStatus) -> CodexSessionObservation {
        .init(task: task(status), turnID: turn)
    }

    private func task(_ status: TaskStatus) -> AgentTask {
        .init(id: thread, source: "codex", title: "Fixture", status: status,
              createdAt: .now, updatedAt: .now, taskURL: "")
    }
}
