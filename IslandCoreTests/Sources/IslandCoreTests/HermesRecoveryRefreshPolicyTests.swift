import Foundation
import XCTest
@testable import IslandCore

final class HermesRecoveryRefreshPolicyTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 100_000)

    private func task(_ id: String) -> AgentTask {
        AgentTask(id: id, source: "hermes", title: "Hermes Agent", status: .running,
                  createdAt: t0, updatedAt: t0, taskURL: "")
    }

    func testSuccessfulRefreshPreservesIdentityCreationAndNeverDiscoversAnotherSession() {
        var policy = HermesRecoveryRefreshPolicy()
        policy.seed([task("original")])
        XCTAssertEqual(policy.nextDelay, 15)
        policy.apply([.init(sessionId: "original", status: .working),
                      .init(sessionId: "new-unrelated", status: .working)], now: t0.addingTimeInterval(15))
        XCTAssertEqual(policy.visibleTasks.map(\.id), ["original"])
        XCTAssertEqual(policy.visibleTasks.first?.createdAt, t0)
        XCTAssertEqual(policy.visibleTasks.first?.updatedAt, t0.addingTimeInterval(15))
        XCTAssertEqual(policy.visibleTasks.first?.status, .running)
    }

    func testIdleWaitingAndAbsentRetireWithoutCompletionAndCannotReturnLater() {
        var policy = HermesRecoveryRefreshPolicy()
        policy.seed([task("idle"), task("waiting"), task("absent"), task("active")])
        policy.apply([.init(sessionId: "idle", status: .idle),
                      .init(sessionId: "waiting", status: .waiting),
                      .init(sessionId: "active", status: .starting)], now: t0)
        XCTAssertEqual(policy.visibleTasks.map(\.id), ["active"])
        policy.apply([.init(sessionId: "idle", status: .working),
                      .init(sessionId: "active", status: .working)], now: t0)
        XCTAssertEqual(policy.visibleTasks.map(\.id), ["active"])
        policy.apply([], now: t0)
        XCTAssertFalse(policy.hasCandidates)
        XCTAssertNil(policy.nextDelay)
        XCTAssertTrue(policy.visibleTasks.isEmpty)
    }

    func testUnavailableWithdrawsThenAllowsExactlyThreeScheduledRetries() {
        var policy = HermesRecoveryRefreshPolicy()
        policy.seed([task("active")])
        for delay in [5.0, 15, 30] {
            policy.apply(nil, now: t0)
            XCTAssertEqual(policy.nextDelay, delay)
            XCTAssertTrue(policy.visibleTasks.isEmpty)
            XCTAssertTrue(policy.hasCandidates)
        }
        policy.apply(nil, now: t0)
        XCTAssertFalse(policy.hasCandidates)
        XCTAssertNil(policy.nextDelay)
        policy.apply([.init(sessionId: "active", status: .working)], now: t0)
        XCTAssertTrue(policy.visibleTasks.isEmpty, "An exhausted cycle cannot silently restart itself")
    }

    func testAvailableSnapshotRestoresOriginalMetadataAndResetsUnavailableBudget() {
        var policy = HermesRecoveryRefreshPolicy()
        policy.seed([task("active")])
        policy.apply(nil, now: t0)
        policy.apply(nil, now: t0)
        policy.apply([.init(sessionId: "active", status: .working)], now: t0.addingTimeInterval(20))
        XCTAssertEqual(policy.visibleTasks.first?.createdAt, t0)
        XCTAssertEqual(policy.nextDelay, 15)
        policy.apply(nil, now: t0)
        XCTAssertEqual(policy.nextDelay, 5)
    }

    func testSupersededSampleHasIndependentBudgetAndCannotKeepRunningForever() {
        var policy = HermesRecoveryRefreshPolicy()
        policy.seed([task("active")])
        policy.superseded()
        policy.superseded()
        XCTAssertEqual(policy.visibleTasks.map(\.id), ["active"])
        policy.apply(nil, now: t0)
        XCTAssertEqual(policy.nextDelay, 5, "Source races must not consume transport retry slots")
        policy.superseded()
        XCTAssertFalse(policy.hasCandidates, "nil must not reset the source-race safety budget")
        XCTAssertNil(policy.nextDelay)
        XCTAssertTrue(policy.visibleTasks.isEmpty)
    }

    func testAcceptedSnapshotResetsSupersededBudget() {
        var policy = HermesRecoveryRefreshPolicy()
        policy.seed([task("active")])
        policy.superseded()
        policy.superseded()
        policy.apply([.init(sessionId: "active", status: .working)], now: t0)
        policy.superseded()
        policy.superseded()
        XCTAssertTrue(policy.hasCandidates)
        policy.superseded()
        XCTAssertFalse(policy.hasCandidates)
    }

    func testHookTakeoverRetiresEvenHiddenRetryCandidates() {
        var policy = HermesRecoveryRefreshPolicy()
        policy.seed([task("owner"), task("other")])
        policy.apply(nil, now: t0)
        policy.retire(["owner"])
        policy.apply([.init(sessionId: "owner", status: .working),
                      .init(sessionId: "other", status: .working)], now: t0)
        XCTAssertEqual(policy.visibleTasks.map(\.id), ["other"])
        policy.retire(["other"])
        XCTAssertNil(policy.nextDelay)
        XCTAssertFalse(policy.hasCandidates)
    }

    func testEmptySeedAndResetNeverScheduleAndScopeIsBounded() {
        var policy = HermesRecoveryRefreshPolicy()
        policy.seed([])
        policy.apply(nil, now: t0)
        policy.superseded()
        XCTAssertNil(policy.nextDelay)
        policy.seed((0..<256).map { task("session-\($0)") })
        XCTAssertEqual(policy.visibleTasks.count, LocalAgentConnector.maximumSessions)
        policy.reset()
        XCTAssertFalse(policy.hasCandidates)
        XCTAssertTrue(policy.visibleTasks.isEmpty)
        XCTAssertNil(policy.nextDelay)
    }
}
