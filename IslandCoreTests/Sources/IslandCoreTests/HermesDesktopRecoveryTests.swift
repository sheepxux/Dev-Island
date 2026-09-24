import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class HermesDesktopRecoveryTests: XCTestCase {
    func testOnlyValidActiveRuntimeRowsRecoverAndOtherSourcesSurvive() async {
        let other = task("shared", source: "claude-code", status: .running)
        let store = TaskStore.presentationFixture(tasks: [other])
        await store.recoverHermesDesktopSessions {
            [
                .init(sessionId: "working", status: .working),
                .init(sessionId: "starting", status: .starting),
                .init(sessionId: "shared", status: .working),
                .init(sessionId: "working", status: .working),
                .init(sessionId: "waiting", status: .waiting),
                .init(sessionId: "idle", status: .idle),
                .init(sessionId: "", status: .working),
                .init(sessionId: "   ", status: .working),
                .init(sessionId: String(repeating: "x", count: 257), status: .working),
            ]
        }

        let recovered = store.tasks.filter { $0.source == "hermes" }
        XCTAssertEqual(Set(recovered.map(\.id)), ["working", "starting", "shared"])
        XCTAssertEqual(recovered.count, 3)
        XCTAssertTrue(recovered.allSatisfy { $0.status == .running })
        XCTAssertEqual(store.tasks.first { $0.source == "claude-code" }, other)
        XCTAssertTrue(store.localHookEventSources.isEmpty)
    }

    func testHistoryDoesNotProveLivenessAndRecoveredRowsContainOnlyGenericActivity() async {
        let historical = task("old", status: .waiting, title: "Private conversation title")
        let store = TaskStore.presentationFixture(storedTaskHistory: [historical])
        var transitions: [TaskTransition] = []
        store.onTaskTransition = { transitions.append($0) }

        await store.recoverHermesDesktopSessions { [] }
        XCTAssertTrue(store.tasks.isEmpty)

        await store.recoverHermesDesktopSessions {
            [.init(sessionId: "old", status: .working)]
        }
        let recovered = store.tasks.first
        XCTAssertEqual(recovered?.title, "Hermes Agent")
        XCTAssertEqual(recovered?.status, .running)
        XCTAssertEqual(recovered?.taskURL, "")
        XCTAssertNil(recovered?.currentPhase)
        XCTAssertNil(recovered?.waitingMessage)
        XCTAssertNil(recovered?.jumpContext)
        XCTAssertEqual(store.storedTaskHistory, [historical])
        XCTAssertTrue(transitions.isEmpty, "Restart recovery must not announce a new task or stale approval")
    }

    func testKnownCompletedAndWaitingHooksTakePrecedenceOverRuntimeRows() async {
        let completed = task("completed", status: .completed)
        let waiting = task("waiting", status: .waiting)
        let store = TaskStore.presentationFixture()
        await store.applyLocalSnapshot(source: "hermes", [completed, waiting])

        await store.recoverHermesDesktopSessions {
            [
                .init(sessionId: "completed", status: .working),
                .init(sessionId: "waiting", status: .starting),
                .init(sessionId: "missing", status: .working),
            ]
        }

        XCTAssertEqual(store.tasks.first { $0.id == "completed" }, completed)
        XCTAssertEqual(store.tasks.first { $0.id == "waiting" }, waiting)
        XCTAssertEqual(store.tasks.first { $0.id == "missing" }?.status, .running)
        XCTAssertEqual(store.tasks.count, 3)
    }

    func testOtherSessionHooksPreserveRecoveryAndSameSessionCompletionSupersedesIt() async {
        let store = TaskStore.presentationFixture()
        await store.recoverHermesDesktopSessions {
            [.init(sessionId: "recovered", status: .working)]
        }
        let unrelated = task("other", status: .running)
        await store.applyLocalSnapshot(source: "hermes", [unrelated])
        XCTAssertEqual(Set(store.tasks.map(\.id)), ["recovered", "other"])

        let completed = task("recovered", status: .completed)
        await store.applyLocalSnapshot(source: "hermes", [unrelated, completed])
        XCTAssertEqual(store.tasks.first { $0.id == "recovered" }, completed)
        XCTAssertEqual(store.tasks.count, 2)

        await store.recoverHermesDesktopSessions {
            [.init(sessionId: "recovered", status: .working)]
        }
        XCTAssertEqual(store.tasks.first { $0.id == "recovered" }, completed)

        await store.applyLocalSnapshot(source: "hermes", [unrelated])
        XCTAssertEqual(store.tasks, [unrelated], "Removing a completed hook row must not revive its previous recovery")
    }

    func testUnavailableRuntimeClearsOnlyRecoveredRows() async {
        let otherSource = task("other-source", source: "claude-code", status: .running)
        let hook = task("hook", status: .waiting)
        let store = TaskStore.presentationFixture(tasks: [otherSource])
        await store.applyLocalSnapshot(source: "hermes", [hook])
        await store.recoverHermesDesktopSessions {
            [.init(sessionId: "recovered", status: .working)]
        }
        XCTAssertEqual(store.tasks.count, 3)

        await store.recoverHermesDesktopSessions { nil }
        XCTAssertEqual(Set(store.tasks), [otherSource, hook])
    }

    func testCombinedSessionCapPreservesKnownHooksBeforeRecoveredRows() async {
        let limit = LocalAgentConnector.maximumSessions
        let known = (0..<7).map { task("hook-\($0)", status: .waiting) }
        let observations = (0..<(limit + 20)).map {
            HermesDesktopRuntimeSession(sessionId: "runtime-\($0)", status: .working)
        }
        let other = task("other", source: "claude-code", status: .running)
        let store = TaskStore.presentationFixture(tasks: [other])
        await store.applyLocalSnapshot(source: "hermes", known)
        await store.recoverHermesDesktopSessions { observations }

        let hermes = store.tasks.filter { $0.source == "hermes" }
        XCTAssertEqual(hermes.count, limit)
        XCTAssertTrue(Set(known).isSubset(of: Set(hermes)))
        XCTAssertEqual(hermes.filter { $0.status == .running }.count, limit - known.count)
        XCTAssertEqual(store.tasks.first { $0.source == "claude-code" }, other)

        await store.recoverHermesDesktopSessions { nil }
        XCTAssertEqual(Set(store.tasks), Set(known + [other]))
    }

    func testHookArrivingDuringProbeInvalidatesItsEntireSnapshot() async {
        let store = TaskStore.presentationFixture()
        let gate = HermesRecoveryProbeGate()
        let recovery = Task {
            await store.recoverHermesDesktopSessions { await gate.snapshot() }
        }
        await gate.waitUntilRequested()
        let completed = task("same", status: .completed)
        await store.applyLocalSnapshot(source: "hermes", [completed])
        await gate.resolve([
            .init(sessionId: "same", status: .working),
            .init(sessionId: "stale-unrelated", status: .working),
        ])
        await recovery.value

        XCTAssertEqual(store.tasks, [completed])
    }

    func testShutdownPreventsDelayedRecoveryFromPublishing() async {
        let store = TaskStore.presentationFixture()
        let gate = HermesRecoveryProbeGate()
        let recovery = Task {
            await store.recoverHermesDesktopSessions { await gate.snapshot() }
        }
        await gate.waitUntilRequested()
        _ = await store.shutdown()
        await gate.resolve([.init(sessionId: "after-shutdown", status: .working)])
        await recovery.value

        XCTAssertTrue(store.tasks.isEmpty)
    }

    func testHermesConnectionResetInvalidatesPendingRecoveryAndKeepsKnownHooks() async {
        let store = TaskStore.presentationFixture()
        let known = task("known", status: .waiting)
        await store.applyLocalSnapshot(source: "hermes", [known])
        await store.recoverHermesDesktopSessions {
            [.init(sessionId: "previous-recovery", status: .working)]
        }
        let gate = HermesRecoveryProbeGate()
        let recovery = Task {
            await store.recoverHermesDesktopSessions { await gate.snapshot() }
        }
        await gate.waitUntilRequested()
        store.resetLocalHookActivationEvidence(for: "hermes")
        XCTAssertEqual(store.tasks, [known])
        await gate.resolve([.init(sessionId: "old-connection", status: .working)])
        await recovery.value

        XCTAssertEqual(store.tasks, [known])
    }

    func testResettingAllConnectionsInvalidatesPendingRecovery() async {
        let store = TaskStore.presentationFixture()
        let gate = HermesRecoveryProbeGate()
        let recovery = Task {
            await store.recoverHermesDesktopSessions { await gate.snapshot() }
        }
        await gate.waitUntilRequested()
        store.resetLocalHookActivationEvidence()
        await gate.resolve([.init(sessionId: "old-connection", status: .working)])
        await recovery.value

        XCTAssertTrue(store.tasks.isEmpty)
    }

    func testUnrelatedConnectionResetDoesNotDiscardHermesRecovery() async {
        let store = TaskStore.presentationFixture()
        let gate = HermesRecoveryProbeGate()
        let recovery = Task {
            await store.recoverHermesDesktopSessions { await gate.snapshot() }
        }
        await gate.waitUntilRequested()
        store.resetLocalHookActivationEvidence(for: "openclaw")
        await gate.resolve([.init(sessionId: "current", status: .working)])
        await recovery.value

        XCTAssertEqual(store.tasks.map(\.id), ["current"])
    }

    func testCancelledRecoveryCannotPublishAfterProbeFinishes() async {
        let store = TaskStore.presentationFixture()
        let gate = HermesRecoveryProbeGate()
        let recovery = Task {
            await store.recoverHermesDesktopSessions { await gate.snapshot() }
        }
        await gate.waitUntilRequested()
        recovery.cancel()
        await gate.resolve([.init(sessionId: "cancelled", status: .working)])
        await recovery.value

        XCTAssertTrue(store.tasks.isEmpty)
    }

    func testIgnoredSmartApprovalPreservesRecoveryAndDoesNotInvalidatePendingProbe() async throws {
        let store = TaskStore.presentationFixture()
        await store.recoverHermesDesktopSessions {
            [.init(sessionId: "existing", status: .working)]
        }
        let existing = store.tasks
        let gate = HermesRecoveryProbeGate()
        let recovery = Task {
            await store.recoverHermesDesktopSessions { await gate.snapshot() }
        }
        await gate.waitUntilRequested()

        for eventName in ["pre_approval_request", "post_approval_response"] {
            let data = Data("""
            {"hook_event_name":"\(eventName)","session_id":"existing","extra":{"surface":"smart"}}
            """.utf8)
            let event = try XCTUnwrap(LocalAgentDescriptor.hermes.decodeEvent(data))
            XCTAssertEqual(event.action, .ignored)
            await store.ingestLocalAgentEvent(source: "hermes", event: event)
            XCTAssertEqual(store.tasks, existing)
        }

        await gate.resolve([
            .init(sessionId: "existing", status: .working),
            .init(sessionId: "newly-discovered", status: .working),
        ])
        await recovery.value
        XCTAssertEqual(Set(store.tasks.map(\.id)), ["existing", "newly-discovered"])
    }

    func testSleepInvalidatesPendingProbeEvenIfItReturnsAfterWake() async {
        let store = TaskStore.presentationFixture()
        let gate = HermesRecoveryProbeGate()
        let recovery = Task {
            await store.recoverHermesDesktopSessions { await gate.snapshot() }
        }
        await gate.waitUntilRequested()
        store.handleSystemWillSleep()
        await store.handleSystemDidWake()
        await gate.resolve([.init(sessionId: "before-sleep", status: .working)])
        await recovery.value

        XCTAssertTrue(store.tasks.isEmpty)
        _ = await store.shutdown()
    }

    func testRecoveryWhileSleepingNeverInvokesNativeProbe() async {
        let store = TaskStore.presentationFixture()
        let invocations = HermesRecoveryInvocationCounter()
        store.handleSystemWillSleep()
        await store.recoverHermesDesktopSessions {
            await invocations.record()
            return [.init(sessionId: "while-asleep", status: .working)]
        }

        let count = await invocations.count
        XCTAssertEqual(count, 0)
        XCTAssertTrue(store.tasks.isEmpty)
        _ = await store.shutdown()
    }

    private func task(
        _ id: String,
        source: String = "hermes",
        status: TaskStatus,
        title: String = "Hook activity"
    ) -> AgentTask {
        AgentTask(
            id: id, source: source, title: title, status: status,
            createdAt: Date(timeIntervalSince1970: 1_000),
            updatedAt: Date(timeIntervalSince1970: 2_000), taskURL: ""
        )
    }
}

private actor HermesRecoveryProbeGate {
    private var requested = false
    private var requestWaiters: [CheckedContinuation<Void, Never>] = []
    private var resultContinuation: CheckedContinuation<[HermesDesktopRuntimeSession]?, Never>?

    func snapshot() async -> [HermesDesktopRuntimeSession]? {
        requested = true
        let waiters = requestWaiters
        requestWaiters = []
        for waiter in waiters { waiter.resume() }
        return await withCheckedContinuation { resultContinuation = $0 }
    }

    func waitUntilRequested() async {
        guard !requested else { return }
        await withCheckedContinuation { requestWaiters.append($0) }
    }

    func resolve(_ observations: [HermesDesktopRuntimeSession]?) {
        let continuation = resultContinuation
        resultContinuation = nil
        continuation?.resume(returning: observations)
    }
}

private actor HermesRecoveryInvocationCounter {
    private(set) var count = 0

    func record() { count += 1 }
}
