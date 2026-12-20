import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class HermesNativeApprovalCoordinatorTests: XCTestCase {
    func testDefaultOffNeverDiscoversOrSends() async throws {
        let request = try HermesApprovalFixture.request()
        let client = HermesApprovalClientFixture(requests: [request])
        let coordinator = HermesNativeApprovalCoordinator(client: client)
        await coordinator.refresh()
        await coordinator.respond(entryID: request.id, revision: request.revision, choice: .once)
        XCTAssertTrue(coordinator.entries.isEmpty)
        XCTAssertFalse(coordinator.isEnabled)
        let reads = await client.reads, writes = await client.writes
        XCTAssertEqual(reads, 0); XCTAssertEqual(writes, 0)
    }

    func testVerifiedIdleRuntimeDoesNotReportBrokenConnectionOrClaimOldRequestResolved() async throws {
        let request = try HermesApprovalFixture.request()
        let client = HermesApprovalClientFixture(requests: [request])
        let coordinator = HermesNativeApprovalCoordinator(client: client)
        coordinator.setEnabled(true); await coordinator.refresh()
        await client.failRead(.noActiveSessions); await coordinator.refresh()
        XCTAssertEqual(coordinator.connectionState, .idle)
        XCTAssertEqual(coordinator.entries.first?.state, .unavailable)
        await coordinator.respond(entryID: request.id, revision: request.revision, choice: .once)
        let writes = await client.writes
        XCTAssertEqual(writes, 0)
        await client.failRead(.unsupported); await coordinator.refresh()
        XCTAssertEqual(coordinator.connectionState, .unsupportedVersion)
    }

    func testOnlyCurrentDisplayedRevisionAndOfferedChoiceCanSend() async throws {
        for choice in HermesNativeApprovalChoice.allCases {
            let request = try HermesApprovalFixture.request()
            let client = HermesApprovalClientFixture(requests: [request])
            let coordinator = HermesNativeApprovalCoordinator(client: client)
            coordinator.setEnabled(true); await coordinator.refresh()
            await coordinator.respond(entryID: request.id, revision: "stale", choice: choice)
            let before = await client.writes
            XCTAssertEqual(before, 0)
            await coordinator.respond(entryID: request.id, revision: request.revision, choice: choice)
            XCTAssertEqual(coordinator.entries.first?.state, .confirmed(choice))
            await coordinator.refresh()
            await client.configure(requests: [], result: .confirmed)
            await coordinator.refresh()
            await coordinator.respond(entryID: request.id, revision: request.revision,
                                      choice: choice == .once ? .deny : .once)
            XCTAssertEqual(coordinator.entries.first?.state, .confirmed(choice),
                           "Refresh and a repeated click must preserve the confirmed choice")
            let after = await client.writes
            XCTAssertEqual(after, 1)
        }
    }

    func testNewLegalObserverFingerprintRequiresANewDisplayedRevisionAndClick() async throws {
        let old = try HermesApprovalFixture.request()
        let identity = old.identity
        let replacement = HermesApprovalIdentity(pid: identity.pid, startedAt: identity.startedAt,
            port: identity.port, leaseID: identity.leaseID, runtimeID: identity.runtimeID, sessionID: identity.sessionID,
            observerFingerprint: try HermesApprovalFixture.freshObserverFingerprint())
        let fresh = try HermesNativeApprovalRequest.decode(HermesApprovalFixture.payload(), identity: replacement)
        XCTAssertEqual(old.id, fresh.id)
        XCTAssertNotEqual(old.revision, fresh.revision)
        let client = HermesApprovalClientFixture(requests: [old])
        let coordinator = HermesNativeApprovalCoordinator(client: client)
        coordinator.setEnabled(true)
        await coordinator.refresh()
        await client.configure(requests: [fresh], result: .confirmed)
        await coordinator.refresh()
        XCTAssertEqual(coordinator.entries.first?.revision, fresh.revision)
        await coordinator.respond(entryID: old.id, revision: old.revision, choice: .once)
        let staleWrites = await client.writes
        XCTAssertEqual(staleWrites, 0)
        await coordinator.respond(entryID: fresh.id, revision: fresh.revision, choice: .deny)
        let freshWrites = await client.writes
        XCTAssertEqual(freshWrites, 1)
        XCTAssertEqual(coordinator.entries.first?.state, .confirmed(.deny))
    }

    func testNewObserverFingerprintCannotEraseAnAlreadyAttemptedNativeRequestTombstone() async throws {
        let old = try HermesApprovalFixture.request()
        let identity = old.identity
        let replacement = HermesApprovalIdentity(pid: identity.pid, startedAt: identity.startedAt,
            port: identity.port, leaseID: identity.leaseID, runtimeID: identity.runtimeID, sessionID: identity.sessionID,
            observerFingerprint: try HermesApprovalFixture.freshObserverFingerprint())
        let fresh = try HermesNativeApprovalRequest.decode(HermesApprovalFixture.payload(), identity: replacement)
        let client = HermesApprovalClientFixture(requests: [old], result: .unconfirmed)
        let coordinator = HermesNativeApprovalCoordinator(client: client)
        coordinator.setEnabled(true)
        await coordinator.refresh()
        await coordinator.respond(entryID: old.id, revision: old.revision, choice: .once)
        await client.configure(requests: [fresh], result: .confirmed)
        await coordinator.refresh()
        await coordinator.respond(entryID: fresh.id, revision: fresh.revision, choice: .deny)
        let writes = await client.writes
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(coordinator.entries.first?.state, .unconfirmed)
    }

    func testLostReceiptNeverReenablesTheSameRequestAcrossRefreshAndOptIn() async throws {
        let request = try HermesApprovalFixture.request()
        let client = HermesApprovalClientFixture(requests: [request], result: .unconfirmed)
        let coordinator = HermesNativeApprovalCoordinator(client: client)
        coordinator.setEnabled(true); await coordinator.refresh()
        await coordinator.respond(entryID: request.id, revision: request.revision, choice: .once)
        await coordinator.refresh()
        XCTAssertEqual(coordinator.entries.first?.state, .unconfirmed)
        coordinator.setEnabled(false); coordinator.setEnabled(true); await coordinator.refresh()
        XCTAssertEqual(coordinator.entries.first?.state, .unconfirmed)
        await coordinator.respond(entryID: request.id, revision: request.revision, choice: .once)
        let writes = await client.writes
        XCTAssertEqual(writes, 1)
    }

    func testChangedPreflightRequiresFreshDisplayAndNewUserClickButAllowsRecovery() async throws {
        let request = try HermesApprovalFixture.request(), changed = try HermesApprovalFixture.request(command: "printf changed")
        let client = HermesApprovalClientFixture(requests: [request], result: .changed)
        let coordinator = HermesNativeApprovalCoordinator(client: client)
        coordinator.setEnabled(true); await coordinator.refresh()
        await coordinator.respond(entryID: request.id, revision: request.revision, choice: .once)
        XCTAssertEqual(coordinator.entries.first?.state, .unavailable)
        await client.configure(requests: [changed], result: .confirmed)
        await coordinator.refresh()
        XCTAssertEqual(coordinator.entries.first?.state, .pending)
        XCTAssertEqual(coordinator.entries.first?.command, "printf changed")
        await coordinator.respond(entryID: changed.id, revision: request.revision, choice: .once)
        let stale = await client.writes; XCTAssertEqual(stale, 1)
        await coordinator.respond(entryID: changed.id, revision: changed.revision, choice: .once)
        XCTAssertEqual(coordinator.entries.first?.state, .confirmed(.once))
        let writes = await client.writes; XCTAssertEqual(writes, 2)
    }

    func testMissingUnknownRequestRetiresNeutrallyWithoutReenablingReplay() async throws {
        let request = try HermesApprovalFixture.request()
        let client = HermesApprovalClientFixture(requests: [request], result: .unconfirmed)
        let coordinator = HermesNativeApprovalCoordinator(client: client)
        coordinator.setEnabled(true); await coordinator.refresh()
        await coordinator.respond(entryID: request.id, revision: request.revision, choice: .once)
        await client.configure(requests: [], result: .confirmed)
        await coordinator.refresh(waitingSessionIDs: ["unrelated-session"])
        XCTAssertEqual(coordinator.entries.first?.state, .unconfirmed,
                       "A subset refresh cannot retire another session's request")
        await coordinator.refresh()
        XCTAssertEqual(coordinator.entries.first?.state, .handledElsewhere)
        coordinator.dismiss(entryID: request.id)
        await client.configure(requests: [request], result: .confirmed)
        await coordinator.refresh()
        XCTAssertEqual(coordinator.entries.first?.state, .unconfirmed)
        await coordinator.respond(entryID: request.id, revision: request.revision, choice: .once)
        let writes = await client.writes
        XCTAssertEqual(writes, 1)
    }

    func testFullRetiredReceiptQueueCannotStarveNewRequestOrForgetDecisionFence() async throws {
        let requests = try (1...129).map { value in
            try HermesNativeApprovalRequest.decode(HermesApprovalFixture.payload(
                requestID: String(format: "%032x", value)), identity: HermesApprovalFixture.identity)
        }
        let client = HermesApprovalClientFixture(requests: Array(requests[0..<64]))
        let coordinator = HermesNativeApprovalCoordinator(client: client)
        coordinator.setEnabled(true); await coordinator.refresh()
        let first = requests[0]
        await coordinator.respond(entryID: first.id, revision: first.revision, choice: .once)
        await client.configure(requests: [], result: .confirmed); await coordinator.refresh()
        await client.configure(requests: Array(requests[64..<128]), result: .confirmed); await coordinator.refresh()
        await client.configure(requests: [], result: .confirmed); await coordinator.refresh()
        XCTAssertEqual(coordinator.entries.count, 128)
        XCTAssertTrue(coordinator.entries.allSatisfy { $0.state == .confirmed(.once) || $0.state == .handledElsewhere })

        let newest = requests[128]
        await client.configure(requests: [newest], result: .confirmed); await coordinator.refresh()
        XCTAssertEqual(coordinator.entries.count, 128)
        XCTAssertEqual(coordinator.entries.first(where: { $0.id == newest.id })?.state, .pending)
        XCTAssertNil(coordinator.entries.first(where: { $0.id == first.id }), "Oldest terminal receipt is reclaimed")

        await client.configure(requests: [first, newest], result: .confirmed); await coordinator.refresh()
        XCTAssertEqual(coordinator.entries.first(where: { $0.id == newest.id })?.state, .pending)
        XCTAssertEqual(coordinator.entries.first(where: { $0.id == first.id })?.state, .unconfirmed)
        await coordinator.respond(entryID: first.id, revision: first.revision, choice: .once)
        let writes = await client.writes
        XCTAssertEqual(writes, 1, "Reclaiming the old receipt must retain its no-replay fence")
    }

    func testRemovalIsNeutralAndUnavailableReadDoesNotInventResolution() async throws {
        let request = try HermesApprovalFixture.request()
        let client = HermesApprovalClientFixture(requests: [request])
        let coordinator = HermesNativeApprovalCoordinator(client: client)
        coordinator.setEnabled(true); await coordinator.refresh()
        await client.failRead(); await coordinator.refresh()
        XCTAssertEqual(coordinator.entries.first?.state, .unavailable)
        await client.configure(requests: [], result: .confirmed); await coordinator.refresh()
        XCTAssertEqual(coordinator.entries.first?.state, .handledElsewhere)
        coordinator.dismiss(entryID: request.id)
        XCTAssertTrue(coordinator.entries.isEmpty)
    }

    func testSuspendRevokesInFlightSendAndLateReceiptCannotRepopulateUI() async throws {
        let request = try HermesApprovalFixture.request()
        let client = HermesApprovalClientFixture(requests: [request], blocksSend: true)
        let coordinator = HermesNativeApprovalCoordinator(client: client)
        coordinator.setEnabled(true); await coordinator.refresh()
        let send = Task { await coordinator.respond(entryID: request.id, revision: request.revision, choice: .once) }
        await client.waitForSend()
        XCTAssertEqual(coordinator.entries.first?.state, .sending)
        let stopped = coordinator.beginStopAndWait()
        XCTAssertTrue(coordinator.entries.isEmpty)
        let revoked = await client.permitWasRevoked()
        XCTAssertTrue(revoked)
        await client.finishSend(.unconfirmed)
        await stopped.value; await send.value
        XCTAssertTrue(coordinator.entries.isEmpty)
        XCTAssertTrue(coordinator.isEnabled, "Sleep retains only the explicit preference")
    }

    func testConcurrentRefreshCannotClearSendingOrCauseADuplicateWrite() async throws {
        let request = try HermesApprovalFixture.request()
        let client = HermesApprovalClientFixture(requests: [request], blocksSend: true)
        let coordinator = HermesNativeApprovalCoordinator(client: client)
        coordinator.setEnabled(true); await coordinator.refresh()
        let send = Task { await coordinator.respond(entryID: request.id, revision: request.revision, choice: .once) }
        await client.waitForSend()
        await client.configure(requests: [], result: .confirmed)
        await coordinator.refresh()
        XCTAssertEqual(coordinator.entries.first?.state, .sending)
        await coordinator.respond(entryID: request.id, revision: request.revision, choice: .deny)
        let writes = await client.writes; XCTAssertEqual(writes, 1)
        await client.finishSend(.confirmed); await send.value
        XCTAssertEqual(coordinator.entries.first?.state, .confirmed(.once))
    }
}

private actor HermesApprovalClientFixture: HermesNativeApprovalClient {
    var requests: [HermesNativeApprovalRequest]
    var result: HermesNativeApprovalSendResult
    var readFailure: HermesNativeApprovalFailure?
    let blocksSend: Bool
    private(set) var reads = 0
    private(set) var writes = 0
    private var sendContinuation: CheckedContinuation<HermesNativeApprovalSendResult, Never>?
    private var sendWaiters: [CheckedContinuation<Void, Never>] = []
    private var lastPermit: HermesApprovalPermit?

    init(requests: [HermesNativeApprovalRequest], result: HermesNativeApprovalSendResult = .confirmed,
         blocksSend: Bool = false) {
        self.requests = requests; self.result = result; self.blocksSend = blocksSend
    }
    func configure(requests: [HermesNativeApprovalRequest], result: HermesNativeApprovalSendResult) {
        self.requests = requests; self.result = result; readFailure = nil
    }
    func failRead(_ failure: HermesNativeApprovalFailure = .unavailable) { readFailure = failure }
    func pending(waitingSessionIDs: Set<String>?, permit: HermesApprovalPermit) async throws -> [HermesNativeApprovalRequest] {
        try permit.check(); reads += 1
        if let readFailure { throw readFailure }
        return requests
    }
    func respond(to request: HermesNativeApprovalRequest, choice: HermesNativeApprovalChoice,
                 permit: HermesApprovalPermit) async -> HermesNativeApprovalSendResult {
        writes += 1; lastPermit = permit
        let waiters = sendWaiters; sendWaiters = []
        for waiter in waiters { waiter.resume() }
        if blocksSend { return await withCheckedContinuation { sendContinuation = $0 } }
        return result
    }
    func waitForSend() async {
        if writes > 0 { return }
        await withCheckedContinuation { sendWaiters.append($0) }
    }
    func finishSend(_ result: HermesNativeApprovalSendResult) {
        sendContinuation?.resume(returning: result); sendContinuation = nil
    }
    func permitWasRevoked() -> Bool {
        do { try lastPermit?.check(); return false } catch { return true }
    }
}
