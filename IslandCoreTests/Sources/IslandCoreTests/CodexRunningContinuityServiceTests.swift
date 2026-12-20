import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class CodexRunningContinuityServiceTests: XCTestCase {
    func testSafePatchPreservesProofWithoutFollowOrSemanticCallback() async throws {
        let fixture = try await CodexRunningServiceFixture.connected()
        defer { fixture.close() }
        try await sendAndObserve(fixture.snapshot(), fixture)
        let proof = fixture.coordinator.desktopRunningProof
        var callbacks = 0
        fixture.coordinator.onDesktopRunningProofChange = { callbacks += 1 }
        try await fixture.peer.send(fixture.patch(base: 1, revision: 2, structural: false))
        let traffic = try await fixture.peer.isReadable(milliseconds: 100)
        XCTAssertFalse(traffic)
        XCTAssertEqual(fixture.coordinator.desktopRunningProof, proof)
        XCTAssertEqual(callbacks, 0)
        fixture.coordinator.onDesktopRunningProofChange = nil
    }

    func testDirtyRefreshSurvivesReentrantVisibleRowRemovalAndRestoresOnlyFreshProof() async throws {
        let fixture = try await CodexRunningServiceFixture.connected()
        defer { fixture.close() }
        try await sendAndObserve(fixture.snapshot(), fixture)
        fixture.service.updateTasks([fixture.task], continuityCandidates: [fixture.candidate])
        let withdrawn = expectation(description: "Dirty proof withdrawn before callback")
        fixture.coordinator.onDesktopRunningProofChange = {
            fixture.coordinator.onDesktopRunningProofChange = nil
            XCTAssertTrue(fixture.coordinator.desktopRunningProof.turns.isEmpty)
            fixture.service.updateTasks([], continuityCandidates: [fixture.candidate])
            withdrawn.fulfill()
        }
        try await fixture.peer.send(fixture.patch(base: 1, revision: 2))
        await fulfillment(of: [withdrawn, fixture.waits.expectation(nanoseconds: 350_000_000, count: 1)], timeout: 2)
        let prematureUnfollow = try await fixture.peer.isReadable(milliseconds: 50)
        XCTAssertFalse(prematureUnfollow, "Hiding the over-age row must not cancel its already-started refresh")
        fixture.waits.release(nanoseconds: 350_000_000)
        try await fixture.expectFollow(true)
        try await sendAndObserve(fixture.snapshot(revision: 2), fixture)
        XCTAssertEqual(fixture.coordinator.desktopRunningProof.turns, [CodexRunningFixture.key()])
        fixture.service.updateTasks([], continuityCandidates: [fixture.candidate])
        let unfollow = try await fixture.peer.isReadable(milliseconds: 50)
        XCTAssertFalse(unfollow)
    }

    func testDirtyRefreshTimeoutReleasesOverAgeCandidateWithoutRediscoveryLoop() async throws {
        let fixture = try await CodexRunningServiceFixture.connected()
        defer { fixture.close() }
        try await sendAndObserve(fixture.snapshot(), fixture)
        await fulfillment(of: [fixture.waits.expectation(nanoseconds: 3_000_000_000, count: 1)], timeout: 2)
        fixture.service.updateTasks([fixture.task], continuityCandidates: [fixture.candidate])
        try await sendAndObserve(fixture.patch(base: 1, revision: 2), fixture)
        fixture.service.updateTasks([], continuityCandidates: [fixture.candidate])
        await fulfillment(of: [fixture.waits.expectation(nanoseconds: 350_000_000, count: 1)], timeout: 2)
        fixture.waits.release(nanoseconds: 350_000_000)
        try await fixture.expectFollow(true)
        await fulfillment(of: [fixture.waits.expectation(nanoseconds: 3_000_000_000, count: 2)], timeout: 2)
        fixture.waits.release(nanoseconds: 3_000_000_000)
        try await fixture.expectFollow(false)
        fixture.service.updateTasks([], continuityCandidates: [fixture.candidate])
        let traffic = try await fixture.peer.isReadable(milliseconds: 100)
        XCTAssertFalse(traffic, "An expired source candidate must not rediscover its old owner forever")
        XCTAssertTrue(fixture.coordinator.desktopRunningProof.turns.isEmpty)
    }

    func testMissingSourceCandidateCannotKeepInvisibleRootSubscribed() async throws {
        let fixture = try await CodexRunningServiceFixture.connected()
        defer { fixture.close() }
        try await sendAndObserve(fixture.snapshot(), fixture)
        fixture.service.updateTasks([fixture.task], continuityCandidates: [fixture.candidate])
        fixture.service.updateTasks([], continuityCandidates: [])
        XCTAssertTrue(fixture.coordinator.desktopRunningProof.turns.isEmpty)
        try await fixture.expectFollow(false)
    }

    func testImmediateScopeReentryRequestsFreshSnapshotBeforeRestoringProof() async throws {
        let fixture = try await CodexRunningServiceFixture.connected()
        defer { fixture.close() }
        try await sendAndObserve(fixture.snapshot(), fixture)
        let previousToken = try XCTUnwrap(fixture.coordinator.questionObservationToken(fixture.task.id))
        XCTAssertEqual(fixture.coordinator.desktopRunningProof.turns, [CodexRunningFixture.key()])

        // Keep both updates in this actor turn, before reconciliation can remove the old owner.
        fixture.service.updateTasks([])
        fixture.service.updateTasks([fixture.task])

        let currentToken = try XCTUnwrap(fixture.coordinator.questionObservationToken(fixture.task.id))
        XCTAssertNotEqual(currentToken, previousToken)
        XCTAssertTrue(fixture.coordinator.desktopRunningProof.turns.isEmpty,
                      "Rejoining must not replay the previous subscription's cached proof")
        await fulfillment(of: [fixture.waits.expectation(nanoseconds: 350_000_000, count: 1)], timeout: 2)
        fixture.waits.release(nanoseconds: 350_000_000)
        try await fixture.expectFollow(true)
        XCTAssertTrue(fixture.coordinator.desktopRunningProof.turns.isEmpty,
                      "A renewed subscription still needs a fresh authoritative snapshot")
        try await sendAndObserve(fixture.snapshot(revision: 2), fixture)
        XCTAssertEqual(fixture.coordinator.desktopRunningProof.turns, [CodexRunningFixture.key()])
    }

    func testCandidateAloneCannotDiscoverUntrackedRoot() async throws {
        let fixture = try await CodexRunningServiceFixture.connected()
        defer { fixture.close() }
        try await sendAndObserve(fixture.snapshot(), fixture)
        let stranger = CodexDesktopRunningCandidate(turn: CodexRunningFixture.key(id: CodexRunningFixture.secondID), updatedAt: .now)
        fixture.service.updateTasks([], continuityCandidates: [stranger])
        try await fixture.expectFollow(false)
        let discoveredStranger = try await fixture.peer.isReadable(milliseconds: 100)
        XCTAssertFalse(discoveredStranger)
        XCTAssertTrue(fixture.coordinator.desktopRunningProof.turns.isEmpty)
    }

    func testFreshRootsEvictOldContinuityAndChildrenCannotExpandScope() async throws {
        let fixture = try await CodexRunningServiceFixture.connected()
        defer { fixture.close() }
        try await sendAndObserve(fixture.snapshot(), fixture)
        fixture.service.updateTasks([fixture.task], continuityCandidates: [fixture.candidate])
        var fresh: [AgentTask] = (1...16).map { index in
            .init(id: String(format: "00000000-0000-0000-0000-%012d", index), source: "codex",
                  title: "Synthetic root", status: .running, createdAt: fixture.task.createdAt,
                  updatedAt: fixture.task.updatedAt.addingTimeInterval(Double(index)), taskURL: "")
        }
        let child = AgentTask(id: CodexRunningFixture.secondID, source: "codex", title: "Synthetic child",
            status: .running, createdAt: fixture.task.createdAt, updatedAt: .distantFuture, taskURL: "",
            parentIdentity: .init(source: "codex", id: fresh[0].id))
        fresh.append(child)
        fixture.service.updateTasks(fresh, continuityCandidates: [fixture.candidate])
        XCTAssertFalse(fixture.coordinator.isDesktopRunningTurnCurrent(CodexRunningFixture.key()))
        XCTAssertEqual(CodexDesktopQuestionService.trackedSessionIDs(in: fresh).count, 16)
        XCTAssertFalse(CodexDesktopQuestionService.trackedSessionIDs(in: fresh).contains(child.id))
        try await fixture.expectFollow(false)
        let discovery = try await fixture.peer.receive()
        XCTAssertEqual(discovery["method"], .string("thread-owner-discovery"))
        XCTAssertNotEqual(discovery["params"]?["conversationId"], .string(child.id))
        XCTAssertNotEqual(discovery["params"]?["conversationId"], .string(fixture.task.id))
    }

    func testWrongOwnerAndOldRevisionCannotReplaceAcceptedRunningTurn() async throws {
        let fixture = try await CodexRunningServiceFixture.connected()
        defer { fixture.close() }
        try await sendAndObserve(fixture.snapshot(revision: 4), fixture)
        let proof = fixture.coordinator.desktopRunningProof
        try await fixture.peer.send(fixture.snapshot(turn: "wrong-owner-turn", revision: 5, owner: "stranger"))
        try await fixture.peer.send(fixture.snapshot(turn: "old-turn", revision: 3))
        let traffic = try await fixture.peer.isReadable(milliseconds: 100)
        XCTAssertFalse(traffic)
        XCTAssertEqual(fixture.coordinator.desktopRunningProof, proof)
        try await sendAndObserve(fixture.snapshot(turn: "turn-2", revision: 5), fixture)
        XCTAssertEqual(fixture.coordinator.desktopRunningProof.turns, [CodexRunningFixture.key(turn: "turn-2")])
    }

    func testOwnerLossWithdrawsOverAgeCandidateAndRejectsLateSnapshot() async throws {
        let fixture = try await CodexRunningServiceFixture.connected()
        defer { fixture.close() }
        try await sendAndObserve(fixture.snapshot(), fixture)
        fixture.service.updateTasks([], continuityCandidates: [fixture.candidate])
        try await sendAndObserve(fixture.ownerDisconnected(), fixture)
        XCTAssertTrue(fixture.coordinator.desktopRunningProof.turns.isEmpty)
        try await fixture.peer.send(fixture.snapshot(revision: 2))
        let traffic = try await fixture.peer.isReadable(milliseconds: 100)
        XCTAssertFalse(traffic, "Only a stale candidate remains; owner loss must not start discovery")
        XCTAssertTrue(fixture.coordinator.desktopRunningProof.turns.isEmpty)
    }

    func testRevisionGapWithdrawsProofUntilNewFullSnapshot() async throws {
        let fixture = try await CodexRunningServiceFixture.connected()
        defer { fixture.close() }
        try await sendAndObserve(fixture.snapshot(), fixture)
        try await sendAndObserve(fixture.patch(base: 4, revision: 5, structural: false), fixture)
        XCTAssertTrue(fixture.coordinator.desktopRunningProof.turns.isEmpty,
                      "Even a text patch requires a fresh snapshot when revisions are discontinuous")
        await fulfillment(of: [fixture.waits.expectation(nanoseconds: 350_000_000, count: 1)], timeout: 2)
        fixture.waits.release(nanoseconds: 350_000_000)
        try await fixture.expectFollow(true)
        try await sendAndObserve(fixture.snapshot(revision: 5), fixture)
        XCTAssertEqual(fixture.coordinator.desktopRunningProof.turns, [CodexRunningFixture.key()])
    }

    private func sendAndObserve(_ message: CodexIPCValue, _ fixture: CodexRunningServiceFixture) async throws {
        let changed = expectation(description: "Running authority changed")
        fixture.coordinator.onDesktopRunningProofChange = {
            fixture.coordinator.onDesktopRunningProofChange = nil
            changed.fulfill()
        }
        try await fixture.peer.send(message)
        await fulfillment(of: [changed], timeout: 2)
        fixture.coordinator.onDesktopRunningProofChange = nil
    }
}

/// Controls only the service's existing debounce/deadline sleeps; no new timer exists.
@MainActor
final class CodexRunningSnapshotWaits {
    private struct Pending {
        let nanoseconds: UInt64
        let continuation: CheckedContinuation<Void, Error>
    }
    private var pending: [Pending] = []
    private var counts: [UInt64: Int] = [:]
    private var observers: [(UInt64, Int, XCTestExpectation)] = []
    private var closed = false

    func wait(_ nanoseconds: UInt64) async throws {
        guard !closed else { throw CancellationError() }
        try await withCheckedThrowingContinuation { continuation in
            pending.append(.init(nanoseconds: nanoseconds, continuation: continuation))
            counts[nanoseconds, default: 0] += 1
            notify()
        }
        try Task.checkCancellation()
    }

    func expectation(nanoseconds: UInt64, count: Int) -> XCTestExpectation {
        let result = XCTestExpectation(description: "Existing \(nanoseconds)ns wait reached \(count) times")
        observers.append((nanoseconds, count, result))
        notify()
        return result
    }

    func release(nanoseconds: UInt64) {
        let ready = pending.filter { $0.nanoseconds == nanoseconds }
        pending.removeAll { $0.nanoseconds == nanoseconds }
        ready.forEach { $0.continuation.resume() }
    }

    func cancelAll() {
        closed = true
        let current = pending
        pending.removeAll()
        observers.removeAll()
        current.forEach { $0.continuation.resume(throwing: CancellationError()) }
    }

    private func notify() {
        let ready = observers.filter { counts[$0.0, default: 0] >= $0.1 }
        observers.removeAll { counts[$0.0, default: 0] >= $0.1 }
        ready.forEach { $0.2.fulfill() }
    }
}

@MainActor
struct CodexRunningServiceFixture {
    let coordinator: CodexQuestionCoordinator
    let service: CodexDesktopQuestionService
    let peer: DesktopFixturePeer
    let waits: CodexRunningSnapshotWaits
    let task: AgentTask
    var candidate: CodexDesktopRunningCandidate { .init(turn: CodexRunningFixture.key(), updatedAt: task.updatedAt) }

    static func connected(coordinator supplied: CodexQuestionCoordinator? = nil) async throws -> Self {
        let (descriptor, peer) = try DesktopFixturePeer.pair()
        let connecting = Task { try await CodexDesktopConnection.fixtureConnection(descriptor: descriptor) }
        do {
            let initialization = try await peer.receive()
            try await peer.send(response(to: initialization, owner: "fixture-client", result: .object(["clientId": .string("fixture-client")])))
            let connection = try await connecting.value
            let coordinator = supplied ?? CodexQuestionCoordinator()
            let waits = CodexRunningSnapshotWaits()
            let service = CodexDesktopQuestionService(coordinator: coordinator, connect: { connection },
                desktopIsRunning: { true }, waitForSnapshot: { try await waits.wait($0) })
            let task = AgentTask(id: CodexRunningFixture.rootID, source: "codex", title: "Synthetic root", status: .running,
                                 createdAt: CodexRunningFixture.now, updatedAt: CodexRunningFixture.now, taskURL: "")
            service.updateTasks([task])
            service.start()
            let discovery = try await peer.receive()
            XCTAssertEqual(discovery["method"], .string("thread-owner-discovery"))
            try await peer.send(response(to: discovery, owner: "owner", result: .object([:])))
            let result = Self(coordinator: coordinator, service: service, peer: peer, waits: waits, task: task)
            try await result.expectFollow(true)
            return result
        } catch { connecting.cancel(); peer.close(); throw error }
    }

    func close() {
        coordinator.onDesktopRunningProofChange = nil
        service.stop()
        waits.cancelAll()
        peer.close()
    }

    func expectFollow(_ following: Bool) async throws {
        let message = try await peer.receive()
        XCTAssertEqual(message["method"], .string("thread-stream-following-changed"))
        XCTAssertEqual(message["targetClientIds"], .array([.string("owner")]))
        XCTAssertEqual(message["params"]?["conversationId"], .string(task.id))
        XCTAssertEqual(message["params"]?["following"], .bool(following))
    }

    func snapshot(turn: String = "turn-1", status: String = "inProgress", revision: Int = 1, owner: String = "owner") -> CodexIPCValue {
        message(method: "thread-stream-state-changed", owner: owner, params: ["change": .object([
            "type": .string("snapshot"), "revision": .integer(Int64(revision)),
            "conversationState": CodexRunningFixture.state(turn: turn, status: status)])])
    }

    func patch(base: Int, revision: Int, structural: Bool = true) -> CodexIPCValue {
        let path: [CodexIPCValue] = structural
            ? [.string("turns"), .integer(0), .string("status")]
            : [.string("turns"), .integer(0), .string("items"), .integer(0), .string("text")]
        let patch: CodexIPCValue = .object([
            "op": .string("replace"), "path": .array(path), "value": .string("synthetic")])
        let change: CodexIPCValue = .object([
            "type": .string("patches"), "revision": .integer(Int64(revision)),
            "baseRevision": .integer(Int64(base)), "patches": .array([patch])])
        return message(method: "thread-stream-state-changed", params: ["change": change])
    }

    func ownerDisconnected() -> CodexIPCValue {
        .object(["type": .string("broadcast"), "method": .string("client-status-changed"), "version": .integer(0),
            "sourceClientId": .string("owner"), "params": .object([
                "clientId": .string("owner"), "clientType": .string("desktop"), "status": .string("disconnected")])])
    }

    private func message(method: String, owner: String = "owner", params: [String: CodexIPCValue]) -> CodexIPCValue {
        .object(["type": .string("broadcast"), "method": .string(method), "version": .integer(11),
            "sourceClientId": .string(owner), "params": .object(params.merging([
                "hostId": .string("local"), "conversationId": .string(task.id)]) { existing, _ in existing })])
    }

    private static func response(to request: CodexIPCValue, owner: String, result: CodexIPCValue) -> CodexIPCValue {
        .object(["type": .string("response"), "requestId": request["requestId"] ?? .null,
            "method": request["method"] ?? .null, "handledByClientId": .string(owner),
            "resultType": .string("success"), "result": result])
    }
}
