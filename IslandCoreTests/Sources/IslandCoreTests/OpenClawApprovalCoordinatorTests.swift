import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class OpenClawApprovalCoordinatorTests: XCTestCase {
    func testDefaultOffDoesNotConnectOrSend() async {
        let client = ApprovalFixtureClient()
        let coordinator = OpenClawApprovalCoordinator(client: client)
        await coordinator.refresh()
        XCTAssertEqual(coordinator.connectionState, .disabled)
        XCTAssertTrue(coordinator.entries.isEmpty)
        let counts = await client.counts()
        XCTAssertEqual(counts.runs, 0); XCTAssertEqual(counts.sends, 0)
    }

    func testHandshakeAndSnapshotNeedNativeReadinessBeforeAnyDecision() async throws {
        let (coordinator, client) = await started()
        let request = try request()
        await client.emit(.ready(instance: request.bridgeInstance))
        await client.emit(.snapshot(instance: request.bridgeInstance, sequence: 1, requests: [request]))
        XCTAssertEqual(coordinator.connectionState, .connecting)
        await coordinator.respond(entryID: request.entryID, revision: request.revision, choice: .once)
        await assertSends(client, 0)
        await client.emit(.state(.ready))
        XCTAssertEqual(coordinator.connectionState, .ready)
        await coordinator.respond(entryID: request.entryID, revision: request.revision, choice: .once)
        XCTAssertEqual(coordinator.entries.first?.state, .confirmed(.once))
        await coordinator.beginStopAndWait().value
    }

    func testStaleRevisionAndUnofferedChoiceNeverSend() async throws {
        let (coordinator, client) = await started()
        let request = try request(choices: ["deny"])
        await publish(request, to: client)
        await coordinator.respond(entryID: request.entryID, revision: "old", choice: .deny)
        await coordinator.respond(entryID: request.entryID, revision: request.revision, choice: .once)
        await assertSends(client, 0)
        await coordinator.respond(entryID: request.entryID, revision: request.revision, choice: .deny)
        XCTAssertEqual(coordinator.entries.first?.state, .confirmed(.deny))
        await coordinator.beginStopAndWait().value
    }

    func testUnknownOutcomeNeverBecomesClickableAfterSnapshotOrReenable() async throws {
        let (coordinator, client) = await started()
        let request = try request()
        await client.setResult(.unconfirmed); await publish(request, to: client)
        await coordinator.respond(entryID: request.entryID, revision: request.revision, choice: .once)
        await client.emit(.snapshot(instance: request.bridgeInstance, sequence: 2, requests: [request]))
        XCTAssertEqual(coordinator.entries.first?.state, .unconfirmed)
        await coordinator.beginStopAndWait().value
        coordinator.setEnabled(false); coordinator.setEnabled(true); await coordinator.refresh()
        await waitForRun(client, count: 2)
        let rebound = request.binding(to: UUID().uuidString)
        await publish(rebound, to: client)
        XCTAssertEqual(coordinator.entries.first?.state, .unconfirmed)
        await coordinator.respond(entryID: rebound.entryID, revision: rebound.revision, choice: .once)
        await assertSends(client, 1)
        await coordinator.beginStopAndWait().value
    }

    func testChangedPreflightRequiresFreshSnapshotAndNewExplicitClick() async throws {
        let (coordinator, client) = await started(); let request = try request()
        await client.setResult(.changed); await publish(request, to: client)
        await coordinator.respond(entryID: request.entryID, revision: request.revision, choice: .deny)
        XCTAssertEqual(coordinator.entries.first?.state, .unavailable)
        await client.setResult(.confirmed)
        await coordinator.respond(entryID: request.entryID, revision: request.revision, choice: .deny)
        await assertSends(client, 1)
        await client.emit(.snapshot(instance: request.bridgeInstance, sequence: 2, requests: [request]))
        await coordinator.respond(entryID: request.entryID, revision: request.revision, choice: .deny)
        await assertSends(client, 2)
        XCTAssertEqual(coordinator.entries.first?.state, .confirmed(.deny))
        await coordinator.beginStopAndWait().value
    }

    func testRemovalIsNeutralAndOldSocketCannotRepopulateAfterStop() async throws {
        let (coordinator, client) = await started(); let request = try request()
        await publish(request, to: client)
        await client.emit(.snapshot(instance: request.bridgeInstance, sequence: 2, requests: []))
        XCTAssertEqual(coordinator.entries.first?.state, .handledElsewhere)
        await coordinator.beginStopAndWait().value
        await client.emit(.snapshot(instance: request.bridgeInstance, sequence: 3, requests: [request]))
        XCTAssertTrue(coordinator.entries.isEmpty)
    }

    func testExpiredAndMalformedRequestsCannotSend() async throws {
        let (coordinator, client) = await started()
        let request = try request(expires: Date().addingTimeInterval(-1))
        await publish(request, to: client)
        XCTAssertEqual(coordinator.entries.first?.state, .expired)
        await coordinator.respond(entryID: request.entryID, revision: request.revision, choice: .deny)
        await assertSends(client, 0)
        let malformed = try self.request(revision: "not-a-digest")
        await client.emit(.snapshot(instance: malformed.bridgeInstance, sequence: 2, requests: [malformed]))
        XCTAssertNotEqual(coordinator.connectionState, .ready)
        await coordinator.beginStopAndWait().value
    }

    func testInertTaskStoreNeverCreatesAnApprovalConnection() async {
        let store = TaskStore.presentationFixture()
        store.setOpenClawNativeApprovalsEnabled(true)
        store.refreshOpenClawNativeApprovals()
        await Task.yield()
        XCTAssertEqual(store.openClawApprovals.connectionState, .connecting)
        XCTAssertTrue(store.openClawApprovals.entries.isEmpty)
        XCTAssertFalse(store.ownsRuntimeResourcesForTesting)
        let didOpen = await store.openOpenClawApproval(sessionKey: nil)
        XCTAssertFalse(didOpen)
        store.handleSystemWillSleep(); store.setOpenClawNativeApprovalsEnabled(false)
        await store.handleSystemDidWake()
        XCTAssertEqual(store.openClawApprovals.connectionState, .disabled)
        let shutdown = await store.shutdown()
        XCTAssertEqual(shutdown, .completed)
    }

    private func started() async -> (OpenClawApprovalCoordinator, ApprovalFixtureClient) {
        let client = ApprovalFixtureClient()
        let owner = OpenClawApprovalCoordinator(client: client)
        owner.setEnabled(true); await owner.refresh(); await waitForRun(client)
        return (owner, client)
    }
    private func waitForRun(_ client: ApprovalFixtureClient, count: Int = 1) async {
        for _ in 0..<1_000 {
            if await client.counts().runs >= count { return }
            await Task.yield()
        }
        XCTFail("fixture connection did not start")
    }
    private func publish(_ request: OpenClawApprovalWireRequest, to client: ApprovalFixtureClient) async {
        await client.emit(.ready(instance: request.bridgeInstance))
        await client.emit(.snapshot(instance: request.bridgeInstance, sequence: 1, requests: [request]))
        await client.emit(.state(.ready))
    }
    private func assertSends(_ client: ApprovalFixtureClient, _ expected: Int,
                             file: StaticString = #filePath, line: UInt = #line) async {
        let count = await client.counts().sends
        XCTAssertEqual(count, expected, file: file, line: line)
    }
    private func request(choices: [String] = ["allow-once", "deny"],
                         revision: String = String(repeating: "a", count: 64),
                         expires: Date = Date().addingTimeInterval(60)) throws -> OpenClawApprovalWireRequest {
        let bytes = try JSONSerialization.data(withJSONObject: [
            "kind": "execution", "id": "fixture-execution", "revision": revision,
            "createdAtMs": (Date().addingTimeInterval(-60).timeIntervalSince1970 * 1_000).rounded(.down),
            "expiresAtMs": (expires.timeIntervalSince1970 * 1_000).rounded(.down), "choices": choices,
            "command": "printf fixture", "host": "gateway"
        ])
        return try JSONDecoder().decode(OpenClawApprovalWireRequest.self, from: bytes)
            .binding(to: "D1111111-1111-4111-8111-111111111111")
    }
}

private actor ApprovalFixtureClient: OpenClawNativeApprovalClient {
    private var receive: (@Sendable (OpenClawApprovalEvent) async -> Void)?
    private var runs = 0, sends = 0
    private var result = OpenClawApprovalSendResult.confirmed
    func counts() -> (runs: Int, sends: Int) { (runs, sends) }
    func setResult(_ value: OpenClawApprovalSendResult) { result = value }
    func emit(_ event: OpenClawApprovalEvent) async { await receive?(event) }
    func run(permit: OpenClawApprovalPermit,
             receive: @escaping @Sendable (OpenClawApprovalEvent) async -> Void) async throws {
        try permit.check(); self.receive = receive; runs += 1
        while !Task.isCancelled { try await Task.sleep(nanoseconds: 1_000_000_000) }
    }
    func refresh(permit: OpenClawApprovalPermit) async throws { try permit.check() }
    func respond(_ request: OpenClawApprovalWireRequest, submissionID: String,
                 choice: OpenClawApprovalChoice, permit: OpenClawApprovalPermit) async -> OpenClawApprovalSendResult {
        guard (try? permit.check()) != nil else { return .unavailable }
        sends += 1; return result
    }
    func stopAndWait() async {}
}
