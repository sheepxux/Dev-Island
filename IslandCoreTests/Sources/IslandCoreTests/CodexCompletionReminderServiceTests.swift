import Foundation
import XCTest
@testable import IslandCore

/// The real transport talks only to a socketpair peer. These tests never
/// discover Desktop, read a real conversation, or send a native mutation.
@MainActor
final class CodexCompletionReminderServiceTests: XCTestCase {
    private let thread = "11111111-2222-3333-4444-555555555555"

    func testContinuousCompletionAndIndependentReadHintUseOnlyOwnerSnapshots() async throws {
        let fixture = try await connectedService()
        defer { fixture.service.stop(); fixture.peer.close() }
        try await sendAndObserve(snapshot(status: "inProgress", revision: 1), fixture)
        try await sendAndObserve(patch(base: 1, revision: 2), fixture)
        try await expectFollow(fixture.peer)
        try await sendAndObserve(snapshot(status: "completed", revision: 2), fixture)
        let candidate = try XCTUnwrap(fixture.coordinator.completionReminderCandidates.first)

        // The independent sender's false is merely a hint. A contradictory
        // true from the bound owner preserves the same candidate/deadline.
        try await sendAndObserve(readHint(unread: false), fixture)
        XCTAssertEqual(fixture.coordinator.completionReminderCandidates, [candidate])
        try await expectFollow(fixture.peer)
        try await sendAndObserve(snapshot(status: "completed", revision: 2), fixture)
        XCTAssertEqual(fixture.coordinator.completionReminderCandidates, [candidate])

        let confirmation = Task { await fixture.coordinator.confirmUnreadCompletion(candidate) }
        try await expectFollow(fixture.peer)
        try await sendAndObserve(snapshot(status: "completed", revision: 2), fixture)
        let confirmed = await confirmation.value
        XCTAssertEqual(confirmed, candidate)
        let claim = try XCTUnwrap(fixture.coordinator.claimUnreadCompletion(candidate))
        XCTAssertTrue(fixture.coordinator.isCompletionEmissionCurrent(claim))

        // A real owner false is allowed at the SAME revision and cannot be
        // reversed by a late true echo or manual native mark-unread.
        try await sendAndObserve(snapshot(status: "completed", revision: 2, unread: false), fixture)
        XCTAssertFalse(fixture.coordinator.isCompletionEmissionCurrent(claim))
        try await sendAndObserve(snapshot(status: "completed", revision: 2), fixture)
        XCTAssertTrue(fixture.coordinator.completionReminderCandidates.isEmpty)
        XCTAssertFalse(fixture.coordinator.isCompletionEmissionCurrent(claim))
    }

    func testStreamGapCannotBridgeAnEarlierRunningObservation() async throws {
        let fixture = try await connectedService()
        defer { fixture.service.stop(); fixture.peer.close() }
        try await sendAndObserve(snapshot(status: "inProgress", revision: 1), fixture)
        try await sendAndObserve(patch(base: 4, revision: 5), fixture)
        try await expectFollow(fixture.peer)
        try await sendAndObserve(snapshot(status: "completed", revision: 5), fixture)
        XCTAssertTrue(fixture.coordinator.completionReminderCandidates.isEmpty)
        try await sendAndObserve(snapshot(status: "completed", revision: 5), fixture)
        XCTAssertTrue(fixture.coordinator.completionReminderCandidates.isEmpty)
    }

    func testDisabledFeatureAddsNoHintFollowAndNoCatchUpCandidate() async throws {
        let fixture = try await connectedService(enabled: false)
        defer { fixture.service.stop(); fixture.peer.close() }
        try await sendAndObserve(snapshot(status: "inProgress", revision: 1), fixture)
        try await fixture.peer.send(readHint(unread: false))
        let extraRead = try await fixture.peer.isReadable(milliseconds: 500)
        XCTAssertFalse(extraRead)
        fixture.coordinator.setCompletionReminderTrackingEnabled(true)
        try await sendAndObserve(snapshot(status: "completed", revision: 1), fixture)
        XCTAssertTrue(fixture.coordinator.completionReminderCandidates.isEmpty)
    }

    func testOwnerLossOnLiveRouterWithdrawsClaimsAndHeldConfirmation() async throws {
        for alreadyClaimed in [false, true] {
            let fixture = try await connectedService()
            defer { fixture.service.stop(); fixture.peer.close() }
            try await sendAndObserve(snapshot(status: "inProgress", revision: 1), fixture)
            try await sendAndObserve(snapshot(status: "completed", revision: 2), fixture)
            let candidate = try XCTUnwrap(fixture.coordinator.completionReminderCandidates.first)
            let confirmation = Task { await fixture.coordinator.confirmUnreadCompletion(candidate) }
            try await expectFollow(fixture.peer)
            var claim: CodexCompletionEmissionClaim?
            if alreadyClaimed {
                try await sendAndObserve(snapshot(status: "completed", revision: 2), fixture)
                _ = await confirmation.value
                claim = try XCTUnwrap(fixture.coordinator.claimUnreadCompletion(candidate))
            }
            let disconnected: CodexIPCValue = .object([
                "type": .string("broadcast"), "method": .string("client-status-changed"),
                "version": .integer(0), "sourceClientId": .string("owner"), "params": .object([
                    "clientId": .string("owner"), "clientType": .string("desktop"), "status": .string("disconnected")])])
            try await sendAndObserve(disconnected, fixture)
            if let claim { XCTAssertFalse(fixture.coordinator.isCompletionEmissionCurrent(claim)) }
            if !alreadyClaimed {
                let result = await confirmation.value
                XCTAssertNil(result, "Owner loss completes the held waiter even while the router remains connected")
            }
            let discovery = try await fixture.peer.receive()
            XCTAssertEqual(discovery["method"], .string("thread-owner-discovery"))
            try await fixture.peer.send(snapshot(status: "completed", revision: 2))
            XCTAssertTrue(fixture.coordinator.completionReminderCandidates.isEmpty)
            XCTAssertNil(fixture.coordinator.claimUnreadCompletion(candidate))
        }
    }

    private struct Fixture {
        let coordinator: CodexQuestionCoordinator
        let service: CodexDesktopQuestionService
        let peer: DesktopFixturePeer
    }

    private func connectedService(enabled: Bool = true) async throws -> Fixture {
        let (descriptor, peer) = try DesktopFixturePeer.pair()
        let connecting = Task { try await CodexDesktopConnection.fixtureConnection(descriptor: descriptor) }
        do {
            let initial = try await peer.receive()
            try await peer.send(response(to: initial, owner: "fixture-client",
                                         result: .object(["clientId": .string("fixture-client")])))
            let connection = try await connecting.value
            let coordinator = CodexQuestionCoordinator(completionNow: { 100 })
            coordinator.setCompletionReminderTrackingEnabled(enabled)
            let service = CodexDesktopQuestionService(coordinator: coordinator,
                connect: { connection }, desktopIsRunning: { true })
            service.updateTasks([.init(id: thread, source: "codex", title: "Synthetic root", status: .running,
                                      createdAt: .distantPast, updatedAt: .distantPast, taskURL: "")])
            service.start()
            let discovery = try await peer.receive()
            XCTAssertEqual(discovery["method"], .string("thread-owner-discovery"))
            try await peer.send(response(to: discovery, owner: "owner", result: .object([:])))
            try await expectFollow(peer)
            return Fixture(coordinator: coordinator, service: service, peer: peer)
        } catch { connecting.cancel(); peer.close(); throw error }
    }

    private func expectFollow(_ peer: DesktopFixturePeer) async throws {
        let message = try await peer.receive()
        XCTAssertEqual(message["method"], .string("thread-stream-following-changed"))
        XCTAssertEqual(message["targetClientIds"], .array([.string("owner")]))
        XCTAssertEqual(message["params"]?["following"], .bool(true))
        XCTAssertEqual(message["params"]?["conversationId"], .string(thread))
    }

    private func sendAndObserve(_ message: CodexIPCValue, _ fixture: Fixture) async throws {
        let observed = expectation(description: "Source evidence applied")
        fixture.coordinator.onCompletionReminderChange = {
            fixture.coordinator.onCompletionReminderChange = nil
            observed.fulfill()
        }
        try await fixture.peer.send(message)
        await fulfillment(of: [observed], timeout: 2)
        fixture.coordinator.onCompletionReminderChange = nil
    }

    private func response(to request: CodexIPCValue, owner: String, result: CodexIPCValue) -> CodexIPCValue {
        .object(["type": .string("response"), "requestId": request["requestId"] ?? .null,
                 "method": request["method"] ?? .null, "handledByClientId": .string(owner),
                 "resultType": .string("success"), "result": result])
    }

    private func snapshot(status: String, revision: Int, unread: Bool = true) -> CodexIPCValue {
        message(method: "thread-stream-state-changed", version: 11, source: "owner", params: [
            "change": .object(["type": .string("snapshot"), "revision": .integer(Int64(revision)),
                "conversationState": .object(["id": .string(thread), "hostId": .string("local"),
                    "requests": .array([]), "hasUnreadTurn": .bool(unread), "turns": .array([
                        .object(["turnId": .string("turn"), "status": .string(status), "items": .array([])])])])])])
    }

    private func patch(base: Int, revision: Int) -> CodexIPCValue {
        message(method: "thread-stream-state-changed", version: 11, source: "owner", params: [
            "change": .object(["type": .string("patches"), "revision": .integer(Int64(revision)),
                "baseRevision": .integer(Int64(base)), "patches": .array([
                    .object(["op": .string("replace"), "path": .array([.string("turns"), .integer(0), .string("status")]),
                             "value": .string("completed")])])])])
    }

    private func readHint(unread: Bool) -> CodexIPCValue {
        message(method: "thread-read-state-changed", version: 3, source: "different-native-read-owner", params: [
            "hasUnreadTurn": .bool(unread), "context": .object([
                "executionHostKey": .string("synthetic-host"), "identity": .object([
                    "kind": .string("execution-storage"), "authMode": .string("synthetic-mode")])])])
    }

    private func message(method: String, version: Int64, source: String,
                         params: [String: CodexIPCValue]) -> CodexIPCValue {
        .object(["type": .string("broadcast"), "method": .string(method), "version": .integer(version),
                 "sourceClientId": .string(source), "params": .object(params.merging([
                    "hostId": .string("local"), "conversationId": .string(thread)
                 ]) { existing, _ in existing })])
    }
}
