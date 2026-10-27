import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class TaskStoreActionDeadlineTests: XCTestCase {
    func testExpiredPermissionAllowFailsBeforeTimeoutCleanupRuns() async throws {
        try await assertExpiredSubmission(kind: .permission, decision: .allow)
    }

    func testExpiredPermissionDenyFailsBeforeTimeoutCleanupRuns() async throws {
        try await assertExpiredSubmission(kind: .permission, decision: .deny)
    }

    func testExpiredPlanAllowFailsBeforeTimeoutCleanupRuns() async throws {
        try await assertExpiredSubmission(kind: .planReview, decision: .allow)
    }

    func testExpiredPlanDenyFailsBeforeTimeoutCleanupRuns() async throws {
        try await assertExpiredSubmission(kind: .planReview, decision: .deny)
    }

    func testExpiredQuestionAnswerFailsBeforeTimeoutCleanupRuns() async throws {
        try await assertExpiredSubmission(kind: .question)
    }

    func testExpiredNativeFallbackStillReportsSuccessfulCleanupExactlyOnce() async throws {
        let request = try makeRequest(kind: .question)
        let store = TaskStore.mock(tasks: [makeTask(for: request)])
        let result = Task { @MainActor in await store.awaitActionResponse(for: request) }
        defer { result.cancel() }
        try await waitUntilQueued([request], in: store)
        let waiting = store.tasks

        holdMainActorPastDeadline(of: request)
        XCTAssertEqual(store.pendingActionRequests.map(\.id), [request.id])
        XCTAssertTrue(store.deferActionRequestToAgent(request.id),
                      "A nil response still reports whether it cleaned up an existing request")
        XCTAssertFalse(store.deferActionRequestToAgent(request.id))
        XCTAssertFalse(submit(request, in: store))
        let response = await result.value
        XCTAssertNil(response)
        XCTAssertEqual(store.tasks, waiting)
        XCTAssertTrue(store.pendingActionRequests.isEmpty)
    }

    func testExpiredDecisionPreservesLiveSameSessionAndOtherSessionRequests() async throws {
        let expired = try makeRequest(kind: .permission)
        let sameSession = try makeRequest(kind: .permission, timeout: 30)
        let otherSession = try makeRequest(kind: .permission, sessionID: "other-session", timeout: 30)
        let otherSource = try makeRequest(kind: .permission, source: "codex", timeout: 30)
        let requests = [expired, sameSession, otherSession, otherSource]
        let store = TaskStore.mock(tasks: [expired, otherSession, otherSource].map(makeTask))
        let results = requests.map { request in
            Task { @MainActor in await store.awaitActionResponse(for: request) }
        }
        defer { results.forEach { $0.cancel() } }
        try await waitUntilQueued(requests, in: store)
        let waiting = store.tasks
        let counterBefore = counterSnapshot()
        defer { restoreCounterIfChanged(counterBefore) }

        holdMainActorPastDeadline(of: expired)
        XCTAssertEqual(Set(store.pendingActionRequests.map(\.id)), Set(requests.map(\.id)))
        XCTAssertFalse(store.respond(to: expired.id, decision: .allow))
        XCTAssertEqual(Set(store.pendingActionRequests.map(\.id)),
                       Set([sameSession.id, otherSession.id, otherSource.id]))
        XCTAssertEqual(store.tasks, waiting)
        XCTAssertEqual(counterSnapshot(), counterBefore)

        // Each live identity remains independently actionable, including the
        // same native session ID under another source.
        for request in [sameSession, otherSession, otherSource] {
            XCTAssertTrue(store.respond(to: request.id, decision: .deny))
            XCTAssertEqual(store.task(with: request.taskIdentity)?.status, .running)
            XCTAssertFalse(store.respond(to: request.id, decision: .deny))
        }
        let expiredResponse = await results[0].value
        XCTAssertNil(expiredResponse)
        for result in results.dropFirst() {
            let response = await result.value
            XCTAssertEqual(response, .permission(.deny))
        }
        XCTAssertTrue(store.pendingActionRequests.isEmpty)
        XCTAssertEqual(counterSnapshot(), counterBefore)
    }

    private func assertExpiredSubmission(
        kind: AgentActionRequest.Kind,
        decision: AgentActionDecision = .allow
    ) async throws {
        let request = try makeRequest(kind: kind)
        let store = TaskStore.mock(tasks: [makeTask(for: request)])
        var completions = 0
        let result = Task { @MainActor in
            let response = await store.awaitActionResponse(for: request)
            completions += 1
            return response
        }
        defer { result.cancel() }
        try await waitUntilQueued([request], in: store)
        let waiting = store.tasks
        let counterBefore = counterSnapshot()
        defer { restoreCounterIfChanged(counterBefore) }

        // Do not yield between crossing the deadline and submitting. The
        // timeout task uses this actor, so it cannot clean the queue first.
        holdMainActorPastDeadline(of: request)
        XCTAssertEqual(store.pendingActionRequests.map(\.id), [request.id],
                       "This must exercise expiry before asynchronous timeout cleanup")
        XCTAssertFalse(submit(request, decision: decision, in: store))
        XCTAssertTrue(store.pendingActionRequests.isEmpty)
        XCTAssertEqual(store.tasks, waiting, "An expired decision must not resume the session")
        XCTAssertEqual(counterSnapshot(), counterBefore, "An expired Allow is not an approval")
        XCTAssertFalse(submit(request, decision: decision, in: store))
        XCTAssertFalse(store.deferActionRequestToAgent(request.id))

        let response = await result.value
        XCTAssertNil(response, "The hook must receive its neutral native fallback")
        await Task.yield()
        XCTAssertEqual(completions, 1)
        XCTAssertEqual(store.tasks, waiting)
        XCTAssertEqual(counterSnapshot(), counterBefore)
    }

    private func submit(
        _ request: AgentActionRequest,
        decision: AgentActionDecision = .allow,
        in store: TaskStore
    ) -> Bool {
        if request.kind == .question {
            return store.respond(to: request.id, answers: [
                AgentQuestionAnswer(question: request.questions[0].question, selectedLabels: ["SwiftUI"]),
            ])
        }
        return store.respond(to: request.id, decision: decision)
    }

    private func makeRequest(
        kind: AgentActionRequest.Kind,
        source: String = "claude-code",
        sessionID: String = "deadline-session",
        timeout: TimeInterval = 1
    ) throws -> AgentActionRequest {
        let review = kind == .planReview ? try XCTUnwrap(AgentPlanReview(
            markdown: "# Ship it",
            originalInputJSON: Data("{\"plan\":\"# Ship it\"}".utf8)
        )) : nil
        return AgentActionRequest(
            source: source,
            sessionId: sessionID,
            kind: kind,
            title: "Deadline regression",
            message: "Waiting for a decision",
            questions: kind == .question ? [AgentQuestion(
                question: "Which framework?",
                header: "Framework",
                options: [AgentQuestionOption(label: "SwiftUI"), AgentQuestionOption(label: "AppKit")]
            )] : [],
            planReview: review,
            timeout: timeout
        )
    }

    private func makeTask(for request: AgentActionRequest) -> AgentTask {
        AgentTask(
            id: request.sessionId,
            source: request.source,
            title: "Deadline fixture",
            status: .running,
            createdAt: .now,
            updatedAt: .now,
            taskURL: ""
        )
    }

    private func waitUntilQueued(_ requests: [AgentActionRequest], in store: TaskStore) async throws {
        let ids = Set(requests.map(\.id))
        let deadline = Date.now.addingTimeInterval(2)
        while Set(store.pendingActionRequests.map(\.id)) != ids {
            guard Date.now < deadline else {
                XCTFail("Requests were not queued before the deadline test")
                throw NSError(domain: "TaskStoreActionDeadlineTests", code: 1)
            }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    /// Synchronous on purpose: holding MainActor establishes the race without
    /// relying on which runnable task Swift schedules first after a sleep.
    private func holdMainActorPastDeadline(of request: AgentActionRequest) {
        while Date.now <= request.expiresAt {
            Thread.sleep(until: request.expiresAt.addingTimeInterval(0.01))
        }
    }

    private func counterSnapshot() -> [String: NSObject] {
        var result: [String: NSObject] = [:]
        for key in [DailyDecisionCounter.dayStartKey, DailyDecisionCounter.approvalCountKey] {
            result[key] = UserDefaults.standard.object(forKey: key) as? NSObject
        }
        return result
    }

    private func restoreCounterIfChanged(_ snapshot: [String: NSObject]) {
        guard counterSnapshot() != snapshot else { return }
        for key in [DailyDecisionCounter.dayStartKey, DailyDecisionCounter.approvalCountKey] {
            if let value = snapshot[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }
}
