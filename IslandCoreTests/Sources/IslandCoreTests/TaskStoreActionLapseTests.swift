import Foundation
import XCTest
@testable import IslandCore

/// A hook request that leaves without the user's answer leaves a receipt
/// naming why, until the session moves on (contract v7.2.86).
@MainActor
final class TaskStoreActionLapseTests: XCTestCase {
    private let session = "lapse-session"

    func testATimedOutRequestLeavesAReceiptUntilTheSessionMovesOn() async throws {
        let store = TaskStore.localHookFixture(sources: ["claude-code"])
        await store.ingestLocalAgentEvent(source: "claude-code", event: LocalAgentEvent(sessionId: session, action: .running))
        let request = makeRequest(timeout: 0.3)
        let response = await store.awaitActionResponse(for: request)
        XCTAssertNil(response, "the hook falls back to the Agent's own prompt")

        XCTAssertEqual(store.lapsedActionRequests.map(\.id), [request.id])
        XCTAssertEqual(store.lapsedActionRequests.first?.reason, .timedOut)
        XCTAssertEqual(store.tasks.first { $0.identity == request.taskIdentity }?.status, .waiting,
                       "the Agent still asks, in its own window")

        await store.ingestLocalAgentEvent(source: "claude-code", event: LocalAgentEvent(sessionId: session, action: .running))
        XCTAssertTrue(store.lapsedActionRequests.isEmpty, "answered in the Agent, the session went on")
    }

    func testARequestCutOffByItsSessionNamesWhy() async throws {
        let endings: [(LocalAgentEvent.Action, AgentActionRequestLapse.Reason)] = [
            (.completed(phase: nil), .turnStopped),
            (.failed(phase: "Error"), .turnFailed),
            (.sessionEnd, .sessionEnded),
        ]
        for (action, reason) in endings {
            let store = TaskStore.localHookFixture(sources: ["claude-code"])
            await store.ingestLocalAgentEvent(source: "claude-code", event: LocalAgentEvent(sessionId: session, action: .running))
            let request = makeRequest(timeout: 30)
            let result = Task { @MainActor in await store.awaitActionResponse(for: request) }
            try await waitUntil { store.pendingActionRequests.count == 1 }

            await store.ingestLocalAgentEvent(source: "claude-code", event: LocalAgentEvent(sessionId: session, action: action))
            let response = await result.value
            XCTAssertNil(response)
            XCTAssertEqual(store.lapsedActionRequests.map(\.reason), [reason], "\(action)")
            if reason == .sessionEnded {
                XCTAssertFalse(store.tasks.contains { $0.identity == request.taskIdentity })
                XCTAssertEqual(store.lapsedActionRequests.count, 1, "the receipt outlives the session it reports")
            }
        }
    }

    func testAnswersAndHandBacksLeaveNoReceipt() async throws {
        let store = TaskStore.mock(tasks: [task()])
        let answered = makeRequest(timeout: 30)
        let answer = Task { @MainActor in await store.awaitActionResponse(for: answered) }
        try await waitUntil { store.pendingActionRequests.count == 1 }
        XCTAssertTrue(store.respond(to: answered.id, decision: .deny))
        _ = await answer.value

        let handedBack = makeRequest(timeout: 30)
        let handBack = Task { @MainActor in await store.awaitActionResponse(for: handedBack) }
        try await waitUntil { store.pendingActionRequests.count == 1 }
        XCTAssertTrue(store.deferActionRequestToAgent(handedBack.id))
        _ = await handBack.value

        let slept = makeRequest(timeout: 30)
        let sleep = Task { @MainActor in await store.awaitActionResponse(for: slept) }
        try await waitUntil { store.pendingActionRequests.count == 1 }
        store.handleSystemWillSleep()
        _ = await sleep.value

        XCTAssertTrue(store.lapsedActionRequests.isEmpty)
    }

    func testAClickAfterTheDeadlineFindsTheRequestTimedOut() async throws {
        let store = TaskStore.mock(tasks: [task()])
        let request = makeRequest(timeout: 0.2)
        let result = Task { @MainActor in await store.awaitActionResponse(for: request) }
        try await waitUntil { store.pendingActionRequests.count == 1 }
        // Held on this actor, so the timeout cannot run first.
        while Date.now <= request.expiresAt { Thread.sleep(until: request.expiresAt.addingTimeInterval(0.01)) }
        XCTAssertFalse(store.respond(to: request.id, decision: .allow))
        _ = await result.value
        XCTAssertEqual(store.lapsedActionRequests.map(\.reason), [.timedOut])
    }

    func testANewRequestOrTheCloseButtonClearsTheReceipt() async throws {
        let store = TaskStore.mock(tasks: [task()])
        let first = makeRequest(timeout: 0.2)
        _ = await store.awaitActionResponse(for: first)
        XCTAssertEqual(store.lapsedActionRequests.map(\.id), [first.id])

        let second = makeRequest(timeout: 0.2)
        let result = Task { @MainActor in await store.awaitActionResponse(for: second) }
        try await waitUntil { store.pendingActionRequests.count == 1 }
        XCTAssertTrue(store.lapsedActionRequests.isEmpty, "the session asks again")
        _ = await result.value
        XCTAssertEqual(store.lapsedActionRequests.map(\.id), [second.id])

        store.dismissLapsedActionRequest(second.id)
        XCTAssertTrue(store.lapsedActionRequests.isEmpty)
    }

    func testATimedOutReceiptGoesWithItsSessionAndTheOthersAfterAMinute() {
        XCTAssertEqual(AgentActionRequestLapse.lifetime(for: .sessionEnded), 60)
        XCTAssertEqual(AgentActionRequestLapse.lifetime(for: .turnStopped), 60)
        XCTAssertEqual(AgentActionRequestLapse.lifetime(for: .turnFailed), 60)
        XCTAssertEqual(AgentActionRequestLapse.lifetime(for: .timedOut), 1_800)
    }

    private func task() -> AgentTask {
        AgentTask(id: session, source: "claude-code", title: "app", status: .running,
                  createdAt: .now, updatedAt: .now, taskURL: "")
    }

    private func makeRequest(timeout: TimeInterval) -> AgentActionRequest {
        AgentActionRequest(source: "claude-code", sessionId: session, kind: .permission,
                           title: "Approve Bash", message: "Run a command", detail: "npm test",
                           timeout: timeout)
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        let deadline = Date.now.addingTimeInterval(2)
        while !condition() {
            guard Date.now < deadline else {
                XCTFail("condition not met in time")
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }
}
