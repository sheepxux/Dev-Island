import Foundation
import XCTest
@testable import IslandCore

/// Isolated coordinator review. The client is an in-memory actor; no plugin,
/// socket, native process, approval queue or user decision is accessed.
@MainActor
final class OpenClawApprovalCoordinatorReviewTests: XCTestCase {
    func testDisconnectRequiresANewSnapshotAsWellAsReadiness() async throws {
        let (owner, client) = await started()
        let item = try request()
        await client.emit(.ready(instance: item.bridgeInstance))
        await client.emit(.snapshot(instance: item.bridgeInstance, sequence: 1, requests: [item]))
        await owner.respond(entryID: item.entryID, revision: item.revision, choice: .once)
        await assertSendCount(client, 0)
        XCTAssertEqual(owner.connectionState, .connecting)
        await client.emit(.state(.ready))
        XCTAssertEqual(owner.connectionState, .ready)

        await client.emit(.state(.unavailable))
        XCTAssertEqual(owner.entries.first?.state, .unavailable)
        await client.emit(.state(.ready))
        XCTAssertNotEqual(owner.connectionState, .ready, "Readiness cannot reuse a pre-disconnect snapshot")
        await owner.respond(entryID: item.entryID, revision: item.revision, choice: .once)
        await assertSendCount(client, 0)
        await client.emit(.snapshot(instance: item.bridgeInstance, sequence: 2, requests: [item]))
        await owner.respond(entryID: item.entryID, revision: item.revision, choice: .deny)
        XCTAssertEqual(owner.entries.first?.state, .confirmed(.deny))
        await owner.beginStopAndWait().value
    }

    func testDuplicateClicksCannotSendAgainWhileReplyIsHeld() async throws {
        let (owner, client) = await started()
        await client.setHoldResponses(true)
        let item = try request()
        await publish(item, to: client)
        let first = Task { await owner.respond(entryID: item.entryID, revision: item.revision, choice: .once) }
        await eventually { await client.sendCount() == 1 }
        XCTAssertEqual(owner.entries.first?.state, .sending)
        await owner.respond(entryID: item.entryID, revision: item.revision, choice: .deny)
        await client.emit(.snapshot(instance: item.bridgeInstance, sequence: 2, requests: [item]))
        await owner.respond(entryID: item.entryID, revision: item.revision, choice: .once)
        await assertSendCount(client, 1)
        await client.finishResponses(.confirmed)
        await first.value
        XCTAssertEqual(owner.entries.first?.state, .confirmed(.once))
        await owner.beginStopAndWait().value
    }

    func testStopClosesTheSynchronousGateAndJoinsAnAlreadyStartedResponse() async throws {
        let (owner, client) = await started()
        await client.setHoldResponses(true)
        let item = try request()
        await publish(item, to: client)
        let response = Task { await owner.respond(entryID: item.entryID, revision: item.revision, choice: .once) }
        await eventually { await client.sendCount() == 1 }
        let stop = owner.beginStopAndWait()
        XCTAssertTrue(owner.entries.isEmpty)
        XCTAssertNotEqual(owner.connectionState, .ready)
        let probe = CompletionProbe()
        let joined = Task { await stop.value; probe.completed = true }
        for _ in 0..<10 { await Task.yield() }
        XCTAssertFalse(probe.completed, "A cancellation request alone does not join the already started response")
        await client.emit(.ready(instance: item.bridgeInstance), run: 1)
        await client.emit(.snapshot(instance: item.bridgeInstance, sequence: 2, requests: [item]), run: 1)
        await client.emit(.state(.ready), run: 1)
        XCTAssertTrue(owner.entries.isEmpty)
        await client.finishResponses(.unconfirmed)
        await response.value
        await joined.value
        XCTAssertTrue(probe.completed)
        XCTAssertTrue(owner.entries.isEmpty)
        await assertSendCount(client, 1)
    }

    func testOldRetryCallbackCannotSatisfyNewSocketsReadinessGate() async throws {
        let (owner, client) = await started()
        let old = try request()
        await publish(old, to: client)
        await client.finishRun(1)
        await eventually(attempts: 250) { await client.runCount() == 2 }
        let next = old.binding(to: UUID().uuidString)
        await client.emit(.ready(instance: next.bridgeInstance), run: 2)
        await client.emit(.snapshot(instance: next.bridgeInstance, sequence: 1, requests: [next]), run: 2)
        XCTAssertNotEqual(owner.connectionState, .ready)
        await client.emit(.state(.ready), run: 1)
        XCTAssertNotEqual(owner.connectionState, .ready,
                          "An instance-less state callback still belongs to its original client run")
        await client.emit(.state(.ready), run: 2)
        XCTAssertEqual(owner.connectionState, .ready)
        await owner.beginStopAndWait().value
    }

    func testOldRefreshFailureCannotInvalidateANewerReadyConnection() async throws {
        let (owner, client) = await started()
        let old = try request()
        await publish(old, to: client)
        await client.setHoldRefresh(true)
        let refresh = Task { await owner.refresh() }
        await eventually { await client.hasHeldRefresh() }
        await client.finishRun(1)
        await eventually(attempts: 250) { await client.runCount() == 2 }
        let next = old.binding(to: UUID().uuidString)
        await publish(next, to: client)
        XCTAssertEqual(owner.connectionState, .ready)
        await client.failRefresh()
        await refresh.value
        XCTAssertEqual(owner.connectionState, .ready,
                       "A delayed refresh error belongs to its original socket, not the newer ready connection")
        XCTAssertEqual(owner.entries.first(where: { $0.id == next.entryID })?.state, .pending)
        await owner.beginStopAndWait().value
    }

    func testRetiredReceiptCapacityCannotHideTheNextNativeRequest() async throws {
        let (owner, client) = await started()
        let bridge = UUID().uuidString
        await client.emit(.ready(instance: bridge))
        await client.emit(.state(.ready))
        for sequence in 1...130 {
            let expired = try request(id: UUID().uuidString, bridge: bridge, expires: Date().addingTimeInterval(-1))
            await client.emit(.snapshot(instance: bridge, sequence: UInt64(sequence), requests: [expired]))
        }
        let pending = try request(id: UUID().uuidString, bridge: bridge)
        await client.emit(.snapshot(instance: bridge, sequence: 131, requests: [pending]))
        XCTAssertLessThanOrEqual(owner.entries.count, 128)
        XCTAssertEqual(owner.entries.first(where: { $0.id == pending.entryID })?.state, .pending)
        await owner.respond(entryID: pending.entryID, revision: pending.revision, choice: .deny)
        await assertSendCount(client, 1)
        XCTAssertEqual(owner.entries.first(where: { $0.id == pending.entryID })?.state, .confirmed(.deny))
        await owner.beginStopAndWait().value
    }

    func testAttemptBudgetExhaustionCannotKeepAdvertisingClickableApprovals() async throws {
        let (owner, client) = await started()
        let bridge = UUID().uuidString
        await client.emit(.ready(instance: bridge))
        await client.emit(.state(.ready))
        for sequence in 1...1_024 {
            let item = try request(id: UUID().uuidString, bridge: bridge)
            await client.emit(.snapshot(instance: bridge, sequence: UInt64(sequence), requests: [item]))
            await owner.respond(entryID: item.entryID, revision: item.revision, choice: .deny)
        }
        let pending = try request(id: UUID().uuidString, bridge: bridge)
        await client.emit(.snapshot(instance: bridge, sequence: 1_025, requests: [pending]))
        XCTAssertNotEqual(owner.connectionState, .ready,
                          "A full anti-resend budget must become unavailable instead of silently ignoring every next click")
        XCTAssertFalse(owner.entries.contains { $0.state == .pending },
                       "No pending card may remain clickable after the coordinator refuses all new submissions")
        await owner.respond(entryID: pending.entryID, revision: pending.revision, choice: .once)
        await assertSendCount(client, 1_024)
        await owner.beginStopAndWait().value
    }

    private func started() async -> (OpenClawApprovalCoordinator, ReviewApprovalClient) {
        let client = ReviewApprovalClient()
        let owner = OpenClawApprovalCoordinator(client: client)
        owner.setEnabled(true)
        await owner.refresh()
        await eventually { await client.runCount() == 1 }
        return (owner, client)
    }

    private func publish(_ item: OpenClawApprovalWireRequest, to client: ReviewApprovalClient) async {
        await client.emit(.ready(instance: item.bridgeInstance))
        await client.emit(.snapshot(instance: item.bridgeInstance, sequence: 1, requests: [item]))
        await client.emit(.state(.ready))
    }

    private func eventually(attempts: Int = 100, _ condition: () async -> Bool,
                            file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<attempts {
            if await condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Isolated client did not reach the expected state", file: file, line: line)
    }

    private func assertSendCount(_ client: ReviewApprovalClient, _ expected: Int,
                                 file: StaticString = #filePath, line: UInt = #line) async {
        let count = await client.sendCount()
        XCTAssertEqual(count, expected, file: file, line: line)
    }

    private func request(id: String = "00112233-4455-4677-8899-AABBCCDDEEFF", bridge: String = "D1111111-1111-4111-8111-111111111111",
                         expires: Date = Date().addingTimeInterval(60)) throws -> OpenClawApprovalWireRequest {
        let data = try JSONSerialization.data(withJSONObject: [
            "kind": "execution", "id": id, "revision": String(repeating: "a", count: 64),
            "createdAtMs": Int64((Date().addingTimeInterval(-60).timeIntervalSince1970 * 1_000).rounded()),
            "expiresAtMs": Int64((expires.timeIntervalSince1970 * 1_000).rounded()), "choices": ["allow-once", "deny"],
            "command": "printf isolated-review-fixture", "host": "gateway"
        ])
        return try JSONDecoder().decode(OpenClawApprovalWireRequest.self, from: data).binding(to: bridge)
    }

    @MainActor
    private final class CompletionProbe { var completed = false }
}

private actor ReviewApprovalClient: OpenClawNativeApprovalClient {
    private var receivers: [Int: @Sendable (OpenClawApprovalEvent) async -> Void] = [:]
    private var runs: [Int: CheckedContinuation<Void, Error>] = [:]
    private var responses: [CheckedContinuation<OpenClawApprovalSendResult, Never>] = []
    private var runTotal = 0
    private var sendTotal = 0
    private var holdResponses = false
    private var holdRefresh = false
    private var refreshContinuation: CheckedContinuation<Void, Error>?

    func runCount() -> Int { runTotal }
    func sendCount() -> Int { sendTotal }
    func setHoldResponses(_ value: Bool) { holdResponses = value }
    func setHoldRefresh(_ value: Bool) { holdRefresh = value }
    func hasHeldRefresh() -> Bool { refreshContinuation != nil }

    func run(permit: OpenClawApprovalPermit,
             receive: @escaping @Sendable (OpenClawApprovalEvent) async -> Void) async throws {
        try permit.check()
        runTotal += 1
        let id = runTotal
        receivers[id] = receive
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in runs[id] = continuation }
        } onCancel: {
            Task { await self.finishRun(id) }
        }
    }

    func emit(_ event: OpenClawApprovalEvent, run: Int? = nil) async {
        await receivers[run ?? runTotal]?(event)
    }

    func finishRun(_ id: Int) { runs.removeValue(forKey: id)?.resume(returning: ()) }

    func refresh(permit: OpenClawApprovalPermit) async throws {
        try permit.check()
        if holdRefresh {
            try await withCheckedThrowingContinuation { refreshContinuation = $0 }
        }
    }

    func failRefresh() {
        let continuation = refreshContinuation
        refreshContinuation = nil
        continuation?.resume(throwing: OpenClawApprovalFailure.unavailable)
    }

    func respond(_ request: OpenClawApprovalWireRequest, submissionID: String,
                 choice: OpenClawApprovalChoice, permit: OpenClawApprovalPermit) async -> OpenClawApprovalSendResult {
        guard (try? permit.check()) != nil else { return .unavailable }
        sendTotal += 1
        if !holdResponses { return .confirmed }
        // Deliberately remain in flight after cancellation to prove the owner
        // joins a started operation rather than treating cancel as completion.
        return await withCheckedContinuation { responses.append($0) }
    }

    func finishResponses(_ result: OpenClawApprovalSendResult) {
        let pending = responses
        responses.removeAll()
        for continuation in pending { continuation.resume(returning: result) }
    }

    func stopAndWait() async {
        let pending = runs.values
        runs.removeAll()
        for continuation in pending { continuation.resume(returning: ()) }
    }
}
