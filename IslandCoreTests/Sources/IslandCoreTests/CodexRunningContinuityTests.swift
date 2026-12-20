import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class CodexRunningContinuityTests: XCTestCase {
    func testScopedConnectedAuthoritativeTurnWorksWithoutQuestionsOrReminders() {
        let coordinator = ready()
        coordinator.setCompletionReminderTrackingEnabled(false)
        coordinator.setCapabilities(blocking: false, asynchronous: false)
        coordinator.apply(snapshot: CodexRunningFixture.snapshot())
        XCTAssertEqual(coordinator.desktopRunningProof.turns, [CodexRunningFixture.key()])
        XCTAssertTrue(coordinator.isDesktopRunningTurnCurrent(CodexRunningFixture.key()))
        XCTAssertTrue(coordinator.entries.isEmpty)
        XCTAssertTrue(coordinator.completionReminderCandidates.isEmpty)
    }

    func testSnapshotCannotGrantConnectionOrScopeAndScopeDoesNotReplayCache() {
        let coordinator = CodexQuestionCoordinator()
        coordinator.setDesktopRunningScope([CodexRunningFixture.rootID])
        coordinator.apply(snapshot: CodexRunningFixture.snapshot())
        XCTAssertTrue(coordinator.desktopRunningProof.turns.isEmpty)
        coordinator.bind(epoch: CodexRunningFixture.epoch)
        coordinator.setDesktopConnectionState(.connecting)
        coordinator.apply(snapshot: CodexRunningFixture.snapshot(revision: 2))
        XCTAssertTrue(coordinator.desktopRunningProof.turns.isEmpty)
        coordinator.setDesktopConnectionState(.connected)
        coordinator.setDesktopRunningScope([])
        coordinator.apply(snapshot: CodexRunningFixture.snapshot(revision: 3))
        coordinator.setDesktopRunningScope([CodexRunningFixture.rootID])
        XCTAssertTrue(coordinator.desktopRunningProof.turns.isEmpty, "Adding scope must not replay a cached snapshot")
        coordinator.apply(snapshot: CodexRunningFixture.snapshot(revision: 4))
        XCTAssertEqual(coordinator.desktopRunningProof.turns, [CodexRunningFixture.key()])
    }

    func testInvalidIdentityAndTurnOrRemoteSnapshotNeverGrantProof() {
        for (id, turn, host) in [
            ("not-a-uuid", "turn-1", "local"),
            (CodexRunningFixture.rootID, "", "local"),
            (CodexRunningFixture.rootID, " turn-1", "local"),
            (CodexRunningFixture.rootID, "turn\n1", "local"),
            (CodexRunningFixture.rootID, String(repeating: "x", count: 257), "local"),
            (CodexRunningFixture.rootID, "turn-1", "remote")
        ] {
            let coordinator = ready(ids: [id])
            coordinator.apply(snapshot: CodexRunningFixture.snapshot(id: id, turn: turn, host: host))
            XCTAssertTrue(coordinator.desktopRunningProof.turns.isEmpty, "\(id), \(turn.debugDescription), \(host)")
        }
        XCTAssertFalse(CodexRunningFixture.key(source: "claude-code").isValid)
    }

    func testDuplicateRunningSnapshotDoesNotAdvanceSemanticRevisionOrNotifyAgain() {
        let coordinator = ready()
        var callbacks = 0
        coordinator.onDesktopRunningProofChange = { callbacks += 1 }
        coordinator.apply(snapshot: CodexRunningFixture.snapshot())
        let proof = coordinator.desktopRunningProof
        XCTAssertGreaterThan(proof.revision, 0)
        XCTAssertEqual(callbacks, 1)
        coordinator.apply(snapshot: CodexRunningFixture.snapshot())
        coordinator.apply(snapshot: CodexRunningFixture.snapshot(revision: 2))
        XCTAssertEqual(coordinator.desktopRunningProof, proof)
        XCTAssertEqual(callbacks, 1, "IPC revision changes do not manufacture new running authority")
    }

    func testDirtyRevokesSynchronouslyAndNeedsFreshSnapshot() {
        let coordinator = ready()
        coordinator.apply(snapshot: CodexRunningFixture.snapshot())
        let old = coordinator.desktopRunningProof
        var sawWithdrawnState = false
        coordinator.onDesktopRunningProofChange = {
            sawWithdrawnState = coordinator.desktopRunningProof.turns.isEmpty
        }
        coordinator.invalidate(conversationID: CodexRunningFixture.rootID, completionContinuity: true)
        XCTAssertTrue(sawWithdrawnState)
        XCTAssertFalse(coordinator.isDesktopRunningTurnCurrent(CodexRunningFixture.key()))
        XCTAssertGreaterThan(coordinator.desktopRunningProof.revision, old.revision)
        let withdrawn = coordinator.desktopRunningProof
        coordinator.invalidate(conversationID: CodexRunningFixture.rootID)
        XCTAssertEqual(coordinator.desktopRunningProof, withdrawn)
        coordinator.apply(snapshot: CodexRunningFixture.snapshot(revision: 2))
        XCTAssertTrue(coordinator.isDesktopRunningTurnCurrent(CodexRunningFixture.key()))
    }

    func testNonrunningUnknownAndIncompleteLatestBoundaryWithdrawOldTurn() {
        for status in ["completed", "failed", "interrupted", "unknown"] {
            let coordinator = ready()
            coordinator.apply(snapshot: CodexRunningFixture.snapshot())
            coordinator.apply(snapshot: CodexRunningFixture.snapshot(status: status, revision: 2))
            XCTAssertTrue(coordinator.desktopRunningProof.turns.isEmpty, status)
            XCTAssertTrue(coordinator.completionReminderCandidates.isEmpty)
        }
        let coordinator = ready()
        coordinator.apply(snapshot: CodexRunningFixture.snapshot())
        var state = CodexRunningFixture.state()
        if case .object(var object) = state {
            object["turnHistory"] = .object(["kind": .string("canonical"), "history": .object([
                "entitiesByKey": .object(["old": .object(["turnId": .string("turn-1"), "status": .string("inProgress"), "items": .array([])])]),
                "islands": .array([.object(["entries": .array([.object(["value": .string("old")])]),
                                           "newerBoundary": .object(["status": .string("hasMore")])])])])])
            state = .object(object)
        }
        let incomplete = CodexNativeQuestionParser.parse(conversationState: state, hostID: "local",
            conversationID: CodexRunningFixture.rootID, revision: 2, binding: CodexRunningFixture.binding())
        XCTAssertNil(incomplete.currentTurnID)
        coordinator.apply(snapshot: incomplete)
        XCTAssertTrue(coordinator.desktopRunningProof.turns.isEmpty, "Incomplete canonical history must not fall back to legacy running turns")
    }

    func testNewTurnAndNonauthoritativeSnapshotCannotKeepPreviousProof() {
        let coordinator = ready()
        coordinator.apply(snapshot: CodexRunningFixture.snapshot())
        coordinator.apply(snapshot: CodexRunningFixture.snapshot(turn: "turn-2", revision: 2))
        XCTAssertEqual(coordinator.desktopRunningProof.turns, [CodexRunningFixture.key(turn: "turn-2")])
        XCTAssertFalse(coordinator.isDesktopRunningTurnCurrent(CodexRunningFixture.key()))
        coordinator.apply(snapshot: .init(hostID: "local", conversationID: CodexRunningFixture.rootID,
            revision: 3, binding: CodexRunningFixture.binding(), groups: [], answeredQuestionIDs: [],
            currentTurnID: "turn-2", currentTurnIsRunning: true, authoritative: false))
        XCTAssertTrue(coordinator.desktopRunningProof.turns.isEmpty)
    }

    func testSameTurnNewOwnerChangesAuthorityAndRejectsRetiredOwner() {
        let coordinator = ready()
        coordinator.apply(snapshot: CodexRunningFixture.snapshot())
        let old = coordinator.desktopRunningProof
        coordinator.apply(snapshot: CodexRunningFixture.snapshot(revision: 2, owner: "new-owner"))
        XCTAssertEqual(coordinator.desktopRunningProof.turns, old.turns)
        XCTAssertGreaterThan(coordinator.desktopRunningProof.revision, old.revision)
        let current = coordinator.desktopRunningProof
        coordinator.apply(snapshot: CodexRunningFixture.snapshot(revision: 3))
        XCTAssertEqual(coordinator.desktopRunningProof, current)
    }

    func testDisconnectAndNewEpochRejectOldSnapshotUntilCurrentSnapshotArrives() {
        let coordinator = ready()
        coordinator.apply(snapshot: CodexRunningFixture.snapshot())
        coordinator.disconnect(epoch: CodexRunningFixture.epoch)
        XCTAssertTrue(coordinator.desktopRunningProof.turns.isEmpty)
        coordinator.apply(snapshot: CodexRunningFixture.snapshot(revision: 2))
        XCTAssertTrue(coordinator.desktopRunningProof.turns.isEmpty)
        let epoch = UUID()
        coordinator.bind(epoch: epoch)
        coordinator.setDesktopConnectionState(.connected)
        coordinator.setDesktopRunningScope([CodexRunningFixture.rootID])
        coordinator.apply(snapshot: CodexRunningFixture.snapshot(revision: 3))
        XCTAssertTrue(coordinator.desktopRunningProof.turns.isEmpty)
        coordinator.apply(snapshot: CodexRunningFixture.snapshot(epoch: epoch))
        XCTAssertTrue(coordinator.isDesktopRunningTurnCurrent(CodexRunningFixture.key()))
        coordinator.setDesktopConnectionState(.reconnecting)
        XCTAssertTrue(coordinator.desktopRunningProof.turns.isEmpty)
    }

    func testScopeRemovalRevokesAndReadditionRequiresNewEvidence() {
        let coordinator = ready()
        coordinator.apply(snapshot: CodexRunningFixture.snapshot())
        coordinator.setDesktopRunningScope([])
        let removed = coordinator.desktopRunningProof
        XCTAssertTrue(removed.turns.isEmpty)
        coordinator.setDesktopRunningScope([CodexRunningFixture.rootID])
        XCTAssertEqual(coordinator.desktopRunningProof, removed)
        coordinator.apply(snapshot: CodexRunningFixture.snapshot(revision: 2))
        XCTAssertTrue(coordinator.isDesktopRunningTurnCurrent(CodexRunningFixture.key()))
    }

    func testExplicitRetirementCannotBeReversedByFreshSameTurnSnapshot() {
        let coordinator = ready()
        coordinator.apply(snapshot: CodexRunningFixture.snapshot())
        coordinator.retireDesktopRunningTurn(CodexRunningFixture.key())
        XCTAssertTrue(coordinator.desktopRunningProof.turns.isEmpty)
        coordinator.apply(snapshot: CodexRunningFixture.snapshot(revision: 2))
        XCTAssertTrue(coordinator.desktopRunningProof.turns.isEmpty)
        coordinator.apply(snapshot: CodexRunningFixture.snapshot(turn: "turn-2", revision: 3))
        XCTAssertEqual(coordinator.desktopRunningProof.turns, [CodexRunningFixture.key(turn: "turn-2")])
    }

    private func ready(ids: Set<String> = [CodexRunningFixture.rootID]) -> CodexQuestionCoordinator {
        let coordinator = CodexQuestionCoordinator()
        coordinator.bind(epoch: CodexRunningFixture.epoch)
        coordinator.setDesktopConnectionState(.connected)
        coordinator.setDesktopRunningScope(ids)
        return coordinator
    }
}

/// Shared inert protocol values; no user transcript or running Desktop is consulted.
enum CodexRunningFixture {
    static let rootID = "11111111-2222-3333-4444-555555555555"
    static let secondID = "66666666-7777-8888-9999-AAAAAAAAAAAA"
    static let epoch = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
    static let now = Date(timeIntervalSince1970: 1_791_158_400)

    static func key(id: String = rootID, turn: String = "turn-1", source: String = "codex") -> CodexDesktopRunningTurn {
        .init(taskIdentity: .init(source: source, id: id), turnID: turn)
    }

    static func binding(epoch: UUID = CodexRunningFixture.epoch, owner: String = "owner") -> CodexQuestionBinding {
        .init(epoch: epoch, ownerClientID: owner)
    }

    static func state(id: String = rootID, turn: String = "turn-1", status: String = "inProgress", host: String = "local") -> CodexIPCValue {
        .object(["id": .string(id), "hostId": .string(host), "requests": .array([]),
                 "turns": .array([.object(["turnId": .string(turn), "status": .string(status), "items": .array([])])])])
    }

    static func snapshot(id: String = rootID, turn: String = "turn-1", status: String = "inProgress",
                         revision: Int = 1, host: String = "local", epoch: UUID = CodexRunningFixture.epoch,
                         owner: String = "owner") -> CodexQuestionSnapshot {
        CodexNativeQuestionParser.parse(conversationState: state(id: id, turn: turn, status: status, host: host),
            hostID: host, conversationID: id, revision: revision, binding: binding(epoch: epoch, owner: owner))
    }
}
