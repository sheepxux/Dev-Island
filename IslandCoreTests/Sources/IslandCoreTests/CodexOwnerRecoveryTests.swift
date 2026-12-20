import Foundation
import XCTest
@testable import IslandCore

/// Real transport, synthetic peers and manually released recovery waits only.
/// No Desktop process, live conversation or user action is involved.
@MainActor
final class CodexOwnerRecoveryTests: XCTestCase {
    func testOwnerBecomingReadyAfterInitialErrorRecoversWithoutTaskActivity() async throws {
        let fixture = try await OwnerRecoveryFixture.make()
        defer { fixture.close() }
        let discovery = try await fixture.discovery()
        try await fixture.reject(discovery)
        await fulfillment(of: [fixture.waits.expectation(count: 1)], timeout: 2)
        XCTAssertEqual(fixture.waits.delays, [2])

        fixture.waits.release(0)
        let retry = try await fixture.discovery()
        try await fixture.accept(retry)
        try await fixture.follow(true)
        let observed = expectation(description: "Fresh owner snapshot restores running proof")
        fixture.coordinator.onDesktopRunningProofChange = {
            fixture.coordinator.onDesktopRunningProofChange = nil
            observed.fulfill()
        }
        try await fixture.sendSnapshot()
        await fulfillment(of: [observed], timeout: 2)
        fixture.coordinator.onDesktopRunningProofChange = nil
        XCTAssertEqual(fixture.coordinator.desktopRunningProof.turns, [CodexRunningFixture.key()])
        let extra = try await fixture.peers[0].isReadable(milliseconds: 100)
        XCTAssertFalse(extra, "Recovery may discover/follow but never replay a user action")
        XCTAssertEqual(fixture.waits.delays, [2])
    }

    func testSnapshotsAreReadOnlyAtTheVersionTheReviewedBuildSends() async throws {
        // Codex 26.1111 sends state version 13; its connection reads only that.
        let fixture = try await OwnerRecoveryFixture.make(stateStreamVersion: 13)
        defer { fixture.close() }
        let discovery = try await fixture.discovery()
        try await fixture.accept(discovery)
        try await fixture.follow(true)
        try await fixture.sendSnapshot(version: 11)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(fixture.coordinator.desktopRunningProof.turns.isEmpty, "an older version is not read")
        let observed = expectation(description: "The reviewed version is read")
        fixture.coordinator.onDesktopRunningProofChange = {
            fixture.coordinator.onDesktopRunningProofChange = nil
            observed.fulfill()
        }
        try await fixture.sendSnapshot(version: 13)
        await fulfillment(of: [observed], timeout: 2)
        XCTAssertEqual(fixture.coordinator.desktopRunningProof.turns, [CodexRunningFixture.key()])
    }

    func testRepeatedOwnerErrorsExhaustFiniteRecoveryBudgetWithoutIdlePolling() async throws {
        let fixture = try await OwnerRecoveryFixture.make()
        defer { fixture.close() }
        for attempt in 0..<4 {
            let request = try await fixture.discovery()
            try await fixture.reject(request)
            if attempt < 3 {
                await fulfillment(of: [fixture.waits.expectation(count: attempt + 1)], timeout: 2)
                // Repeated UI/source publications cannot create parallel waits.
                for _ in 0..<20 { fixture.service.updateTasks([fixture.task]) }
                XCTAssertEqual(fixture.waits.delays.count, attempt + 1)
                fixture.waits.release(attempt)
            }
        }
        let extra = try await fixture.peers[0].isReadable(milliseconds: 100)
        XCTAssertFalse(extra)
        XCTAssertEqual(fixture.waits.delays, [2, 4, 8])
        XCTAssertEqual(fixture.coordinator.desktopConnectionState, .connected)
        XCTAssertTrue(fixture.coordinator.desktopRunningProof.turns.isEmpty)
    }

    func testScopeWithdrawalCancelsLateRetryAndReentryGetsFreshBudget() async throws {
        let fixture = try await OwnerRecoveryFixture.make()
        defer { fixture.close() }
        let request = try await fixture.discovery()
        try await fixture.reject(request)
        await fulfillment(of: [fixture.waits.expectation(count: 1)], timeout: 2)
        fixture.service.updateTasks([])
        fixture.waits.release(0) // Deliberately ignores cancellation until released.
        let afterRemoval = try await fixture.peers[0].isReadable(milliseconds: 100)
        XCTAssertFalse(afterRemoval)

        fixture.service.updateTasks([fixture.task])
        let rejoined = try await fixture.discovery()
        try await fixture.reject(rejoined)
        await fulfillment(of: [fixture.waits.expectation(count: 2)], timeout: 2)
        XCTAssertEqual(fixture.waits.delays, [2, 2])
    }

    func testStopCancelsLateOwnerRetryWithoutReconnectingOrSending() async throws {
        let fixture = try await OwnerRecoveryFixture.make()
        defer { fixture.close() }
        let request = try await fixture.discovery()
        try await fixture.reject(request)
        await fulfillment(of: [fixture.waits.expectation(count: 1)], timeout: 2)
        let stopped = fixture.service.stop()
        fixture.waits.release(0)
        await stopped?.value
        let eof = try await fixture.peers[0].reachedEOF()
        XCTAssertTrue(eof, "Stop closes without any subsequent discovery or action frame")
        XCTAssertEqual(fixture.connectionsMade, 1)
        XCTAssertEqual(fixture.coordinator.desktopConnectionState, .stopped)
        XCTAssertEqual(fixture.waits.delays, [2])
    }

    func testOldEpochRetryCannotInterfereWithRestartedConnection() async throws {
        let fixture = try await OwnerRecoveryFixture.make(connectionCount: 2)
        defer { fixture.close() }
        let old = try await fixture.discovery()
        try await fixture.reject(old)
        await fulfillment(of: [fixture.waits.expectation(count: 1)], timeout: 2)
        let stopped = fixture.service.stop()
        await stopped?.value
        fixture.service.start()
        let current = try await fixture.discovery(peer: 1)
        fixture.waits.release(0)
        let extra = try await fixture.peers[1].isReadable(milliseconds: 100)
        XCTAssertFalse(extra, "The old wait must not start a duplicate new-epoch discovery")
        try await fixture.reject(current, peer: 1)
        await fulfillment(of: [fixture.waits.expectation(count: 2)], timeout: 2)
        XCTAssertEqual(fixture.waits.delays, [2, 2])
        fixture.waits.release(1)
        let retried = try await fixture.discovery(peer: 1)
        try await fixture.accept(retried, peer: 1)
        try await fixture.follow(true, peer: 1)
        XCTAssertEqual(fixture.connectionsMade, 2)
    }

    func testSnapshotTimeoutUsesTheSameBoundedOwnerRetry() async throws {
        let fixture = try await OwnerRecoveryFixture.make(controlSnapshotWait: true)
        defer { fixture.close() }
        let request = try await fixture.discovery()
        try await fixture.accept(request)
        try await fixture.follow(true)
        await fulfillment(of: [fixture.snapshotWaits.expectation(nanoseconds: 3_000_000_000, count: 1)], timeout: 2)
        fixture.snapshotWaits.release(nanoseconds: 3_000_000_000)
        try await fixture.follow(false)
        await fulfillment(of: [fixture.waits.expectation(count: 1)], timeout: 2)
        let premature = try await fixture.peers[0].isReadable(milliseconds: 100)
        XCTAssertFalse(premature, "Timeout must not bypass the shared recovery delay")
        fixture.waits.release(0)
        _ = try await fixture.discovery()
        XCTAssertEqual(fixture.waits.delays, [2])
    }

    func testIndependentSnapshotTimeoutAfterFiveSecondsCannotBypassDelayOrBudget() async throws {
        let fixture = try await OwnerRecoveryFixture.make(controlSnapshotWait: true)
        defer { fixture.close() }
        let initial = try await fixture.discovery()
        try await fixture.accept(initial)
        try await fixture.follow(true)
        let observed = expectation(description: "Initial reconciliation has a complete snapshot")
        fixture.coordinator.onDesktopRunningProofChange = {
            fixture.coordinator.onDesktopRunningProofChange = nil
            observed.fulfill()
        }
        try await fixture.sendSnapshot()
        await fulfillment(of: [observed], timeout: 2)
        await fulfillment(of: [fixture.snapshotWaits.expectation(nanoseconds: 3_000_000_000, count: 1)], timeout: 2)
        fixture.snapshotWaits.release(nanoseconds: 3_000_000_000)
        let settled = try await fixture.peers[0].isReadable(milliseconds: 50)
        XCTAssertFalse(settled)

        fixture.discoveryDate = fixture.discoveryDate.addingTimeInterval(6)
        try await fixture.sendStructuralPatch()
        await fulfillment(of: [fixture.snapshotWaits.expectation(nanoseconds: 350_000_000, count: 1)], timeout: 2)
        fixture.snapshotWaits.release(nanoseconds: 350_000_000)
        try await fixture.follow(true)
        await fulfillment(of: [fixture.snapshotWaits.expectation(nanoseconds: 3_000_000_000, count: 2)], timeout: 2)
        fixture.snapshotWaits.release(nanoseconds: 3_000_000_000)
        try await fixture.follow(false)

        for attempt in 0..<3 {
            await fulfillment(of: [fixture.waits.expectation(count: attempt + 1)], timeout: 2)
            fixture.discoveryDate = fixture.discoveryDate.addingTimeInterval(6)
            await fixture.republishUnchangedTasks()
            let premature = try await fixture.peers[0].isReadable(milliseconds: 50)
            XCTAssertFalse(premature,
                "Neither timeout nor unchanged sync/async publications are fresh source activity after five seconds")
            fixture.waits.release(attempt)
            let request = try await fixture.discovery()
            try await fixture.accept(request)
            try await fixture.follow(true)
            fixture.discoveryDate = fixture.discoveryDate.addingTimeInterval(6)
            await fulfillment(of: [fixture.snapshotWaits.expectation(nanoseconds: 3_000_000_000, count: attempt + 3)], timeout: 2)
            fixture.snapshotWaits.release(nanoseconds: 3_000_000_000)
            try await fixture.follow(false)
        }
        fixture.discoveryDate = fixture.discoveryDate.addingTimeInterval(6)
        await fixture.republishUnchangedTasks()
        let exhausted = try await fixture.peers[0].isReadable(milliseconds: 100)
        XCTAssertFalse(exhausted, "Unchanged monitor publications must not replenish an exhausted retry budget")
        XCTAssertEqual(fixture.waits.delays, [2, 4, 8])

        var freshTask = fixture.task
        freshTask.updatedAt = freshTask.updatedAt.addingTimeInterval(1)
        fixture.service.updateTasks([freshTask])
        let afterNewActivity = try await fixture.discovery()
        try await fixture.accept(afterNewActivity)
        try await fixture.follow(true)
        let restored = expectation(description: "New source activity can recover after automatic retries stop")
        fixture.coordinator.onDesktopRunningProofChange = {
            fixture.coordinator.onDesktopRunningProofChange = nil
            restored.fulfill()
        }
        try await fixture.sendSnapshot()
        await fulfillment(of: [restored], timeout: 2)
        XCTAssertEqual(fixture.coordinator.desktopRunningProof.turns, [CodexRunningFixture.key()])
        XCTAssertEqual(fixture.waits.delays, [2, 4, 8])
        let unexpected = try await fixture.peers[0].isReadable(milliseconds: 50)
        XCTAssertFalse(unexpected, "Recovery must not emit an extra discovery or replay a user action")
    }
}

@MainActor
private final class OwnerRecoveryWaits {
    private(set) var delays: [UInt64] = []
    private var pending: [CheckedContinuation<Void, Error>?] = []
    private var observers: [(Int, XCTestExpectation)] = []

    func wait(_ seconds: UInt64) async throws {
        try await withCheckedThrowingContinuation { continuation in
            delays.append(seconds)
            pending.append(continuation)
            let ready = observers.filter { delays.count >= $0.0 }
            observers.removeAll { delays.count >= $0.0 }
            ready.forEach { $0.1.fulfill() }
        }
    }

    func expectation(count: Int) -> XCTestExpectation {
        let expectation = XCTestExpectation(description: "Owner retry wait \(count)")
        if delays.count >= count { expectation.fulfill() }
        else { observers.append((count, expectation)) }
        return expectation
    }

    func release(_ index: Int) {
        guard pending.indices.contains(index) else { return }
        let continuation = pending[index]
        pending[index] = nil
        continuation?.resume()
    }

    func cancelAll() {
        for index in pending.indices {
            let continuation = pending[index]
            pending[index] = nil
            continuation?.resume(throwing: CancellationError())
        }
        observers.removeAll()
    }
}

@MainActor
private final class OwnerRecoveryFixture {
    let coordinator = CodexQuestionCoordinator()
    let waits = OwnerRecoveryWaits()
    let snapshotWaits = CodexRunningSnapshotWaits()
    let peers: [DesktopFixturePeer]
    let channels: [CodexDesktopConnection]
    private(set) var connectionsMade = 0
    var discoveryDate = Date.now
    private(set) var service: CodexDesktopQuestionService!
    let task = AgentTask(id: CodexRunningFixture.rootID, source: "codex", title: "Synthetic recovery root",
                         status: .running, createdAt: .now, updatedAt: .now, taskURL: "")

    private init(channels: [CodexDesktopConnection], peers: [DesktopFixturePeer], controlSnapshotWait: Bool) {
        self.channels = channels
        self.peers = peers
        service = CodexDesktopQuestionService(coordinator: coordinator, connect: { [weak self] in
            guard let self, self.connectionsMade < self.channels.count else {
                throw CodexDesktopConnectionError.endpointUnavailable
            }
            let connection = self.channels[self.connectionsMade]
            self.connectionsMade += 1
            return connection
        }, desktopIsRunning: { true }, waitBeforeOwnerRetry: { [waits] in
            try await waits.wait($0)
        }, discoveryNow: { [weak self] in self?.discoveryDate ?? .now },
        waitForSnapshot: { [snapshotWaits] nanoseconds in
            if controlSnapshotWait { try await snapshotWaits.wait(nanoseconds) }
            else { try await Task.sleep(nanoseconds: nanoseconds) }
        })
        service.updateTasks([task])
        service.start()
    }

    static func make(connectionCount: Int = 1, controlSnapshotWait: Bool = false,
                     stateStreamVersion: Int? = 11) async throws -> OwnerRecoveryFixture {
        var channels: [CodexDesktopConnection] = []
        var peers: [DesktopFixturePeer] = []
        do {
            for _ in 0..<connectionCount {
                let (descriptor, peer) = try DesktopFixturePeer.pair()
                peers.append(peer)
                let connecting = Task { try await CodexDesktopConnection.fixtureConnection(descriptor: descriptor,
                    stateStreamVersion: stateStreamVersion) }
                do {
                    let initial = try await peer.receive()
                    try await peer.send(response(initial, result: .object(["clientId": .string("fixture-client")]), owner: "fixture-client"))
                    channels.append(try await connecting.value)
                } catch { connecting.cancel(); throw error }
            }
            return OwnerRecoveryFixture(channels: channels, peers: peers, controlSnapshotWait: controlSnapshotWait)
        } catch {
            peers.forEach { $0.close() }
            for channel in channels { await channel.close() }
            throw error
        }
    }

    func close() {
        coordinator.onDesktopRunningProofChange = nil
        service.stop()
        waits.cancelAll()
        snapshotWaits.cancelAll()
        peers.forEach { $0.close() }
    }

    func republishUnchangedTasks() async {
        // Match both an immediate proof callback and a later monitor result.
        service.updateTasks([task])
        await Task { @MainActor in
            await Task.yield()
            self.service.updateTasks([self.task])
        }.value
    }

    func discovery(peer: Int = 0) async throws -> CodexIPCValue {
        let request = try await peers[peer].receive()
        XCTAssertEqual(request["method"], .string("thread-owner-discovery"))
        XCTAssertEqual(request["params"]?["conversationId"], .string(task.id))
        return request
    }

    func reject(_ request: CodexIPCValue, peer: Int = 0) async throws {
        try await peers[peer].send(.object(["type": .string("response"),
            "requestId": request["requestId"] ?? .null, "resultType": .string("error")]))
    }

    func accept(_ request: CodexIPCValue, peer: Int = 0) async throws {
        try await peers[peer].send(Self.response(request))
    }

    func follow(_ following: Bool, peer: Int = 0) async throws {
        let request = try await peers[peer].receive()
        XCTAssertEqual(request["method"], .string("thread-stream-following-changed"))
        XCTAssertEqual(request["params"]?["following"], .bool(following))
        XCTAssertEqual(request["params"]?["conversationId"], .string(task.id))
    }

    func sendSnapshot(version: Int64 = 11) async throws {
        try await peers[0].send(.object(["type": .string("broadcast"),
            "method": .string("thread-stream-state-changed"), "version": .integer(version),
            "sourceClientId": .string("owner"), "params": .object([
                "hostId": .string("local"), "conversationId": .string(task.id),
                "change": .object(["type": .string("snapshot"), "revision": .integer(1),
                    "conversationState": CodexRunningFixture.state()])])]))
    }

    func sendStructuralPatch() async throws {
        try await peers[0].send(.object(["type": .string("broadcast"),
            "method": .string("thread-stream-state-changed"), "version": .integer(11),
            "sourceClientId": .string("owner"), "params": .object([
                "hostId": .string("local"), "conversationId": .string(task.id),
                "change": .object(["type": .string("patches"), "baseRevision": .integer(1),
                    "revision": .integer(2), "patches": .array([.object([
                        "op": .string("replace"),
                        "path": .array([.string("turns"), .integer(0), .string("status")]),
                        "value": .string("inProgress")])])])])]))
    }

    private static func response(_ request: CodexIPCValue, result: CodexIPCValue = .object([:]), owner: String = "owner") -> CodexIPCValue {
        .object(["type": .string("response"), "requestId": request["requestId"] ?? .null,
            "method": request["method"] ?? .null, "handledByClientId": .string(owner),
            "resultType": .string("success"), "result": result])
    }
}
