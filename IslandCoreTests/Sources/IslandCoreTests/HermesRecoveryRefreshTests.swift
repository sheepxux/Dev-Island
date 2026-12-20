import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class HermesRecoveryRefreshTests: XCTestCase {
    private nonisolated let active = HermesDesktopRuntimeSession(sessionId: "recovered", status: .working)

    func testRuntimeIdleOnlyWithdrawsRecoveryAndNeverOverridesHookOwnedWorking() async {
        let store = TaskStore.presentationFixture()
        let hook = task("hook-owned", status: .running)
        await store.applyLocalSnapshot(source: "hermes", [hook])
        await store.recoverHermesDesktopSessions { [self.active] }
        var transitions: [TaskTransition] = []
        store.onTaskTransition = { transitions.append($0) }
        let result = await store.refreshRecoveredHermesDesktopSessions {
            [.init(sessionId: "recovered", status: .idle), .init(sessionId: "hook-owned", status: .idle)]
        }
        XCTAssertEqual(result, .applied)
        XCTAssertEqual(store.tasks, [hook])
        XCTAssertTrue(transitions.isEmpty)
        XCTAssertTrue(store.storedTaskHistory.isEmpty)
        XCTAssertFalse(store.hasHermesRecoveryRefreshForTesting)
    }

    func testUnavailableIsNotAuthoritativeEmptyAndRestoresOnlyItsPreviousScope() async throws {
        let store = TaskStore.presentationFixture()
        await store.recoverHermesDesktopSessions { [self.active] }
        let original = try XCTUnwrap(store.tasks.first)
        let unavailable = await store.refreshRecoveredHermesDesktopSessions { nil }
        XCTAssertEqual(unavailable, .unavailable)
        XCTAssertTrue(store.tasks.isEmpty)
        XCTAssertTrue(store.hasHermesRecoveryRefreshForTesting)
        await store.refreshRecoveredHermesDesktopSessions {
            [self.active, .init(sessionId: "unrelated", status: .working)]
        }
        XCTAssertEqual(store.tasks.map(\.identity), [original.identity])
        XCTAssertEqual(store.tasks.first?.createdAt, original.createdAt)
        let empty = await store.refreshRecoveredHermesDesktopSessions { [] }
        XCTAssertEqual(empty, .applied)
        XCTAssertFalse(store.hasHermesRecoveryRefreshForTesting)
        let probe = HermesRecoveryRefreshHarness(results: [[active]])
        let stopped = await store.refreshRecoveredHermesDesktopSessions { await probe.probe() }
        XCTAssertEqual(stopped, .stopped)
        let calls = await probe.probeCount
        XCTAssertEqual(calls, 0)
    }

    func testHookOwnershipDuringUnavailableRetryCannotBeRestoredByRuntime() async {
        for status: TaskStatus in [.running, .waiting, .completed, .failed] {
            let store = TaskStore.presentationFixture()
            await store.recoverHermesDesktopSessions { [self.active] }
            await store.refreshRecoveredHermesDesktopSessions { nil }
            let hook = task("recovered", status: status)
            await store.applyLocalSnapshot(source: "hermes", [hook])
            XCTAssertFalse(store.hasHermesRecoveryRefreshForTesting)
            await store.refreshRecoveredHermesDesktopSessions { [self.active] }
            XCTAssertEqual(store.tasks, [hook])
        }
    }

    func testExplicitSessionEndRetiresRecoveryWithoutNeedingAConnectorSnapshot() async {
        let store = TaskStore.presentationFixture()
        await store.recoverHermesDesktopSessions { [self.active] }
        await store.refreshRecoveredHermesDesktopSessions { nil }
        await store.ingestLocalAgentEvent(source: "hermes",
            event: LocalAgentEvent(sessionId: "recovered", action: .sessionEnd))
        await store.refreshRecoveredHermesDesktopSessions { [self.active] }
        XCTAssertFalse(store.hasHermesRecoveryRefreshForTesting)
        XCTAssertTrue(store.tasks.isEmpty)
    }

    func testRepeatedUnrelatedHookRacesCannotRetainUnconfirmedRunningIndefinitely() async {
        let store = TaskStore.presentationFixture()
        await store.recoverHermesDesktopSessions { [self.active] }
        for index in 0..<3 {
            let gate = HermesRecoveryRefreshProbeGate()
            let refresh = Task { await store.refreshRecoveredHermesDesktopSessions { await gate.snapshot() } }
            await gate.waitUntilRequested()
            let hook = task("other", status: .running)
            await store.applyLocalSnapshot(source: "hermes", [hook])
            // Both forms remain rejected due to the race, not accepted as idle.
            await gate.resolve(index == 1 ? nil : [])
            let result = await refresh.value
            XCTAssertEqual(result, .superseded)
            XCTAssertEqual(store.tasks.first { $0.id == "other" }, hook)
            XCTAssertEqual(store.tasks.contains { $0.id == "recovered" }, index < 2)
        }
        XCTAssertFalse(store.hasHermesRecoveryRefreshForTesting)
    }

    func testSleepWithdrawsRecoveredRowsImmediatelyAndDelayedRefreshCannotRestore() async {
        let store = TaskStore.presentationFixture()
        let hook = task("hook-owned", status: .running)
        await store.applyLocalSnapshot(source: "hermes", [hook])
        await store.recoverHermesDesktopSessions { [self.active] }
        let gate = HermesRecoveryRefreshProbeGate()
        let refresh = Task { await store.refreshRecoveredHermesDesktopSessions { await gate.snapshot() } }
        await gate.waitUntilRequested()
        store.handleSystemWillSleep()
        XCTAssertEqual(store.tasks, [hook])
        XCTAssertFalse(store.hasHermesRecoveryRefreshForTesting)
        await store.handleSystemDidWake()
        await gate.resolve([active])
        let result = await refresh.value
        XCTAssertEqual(result, .stopped)
        XCTAssertEqual(store.tasks, [hook])
        _ = await store.shutdown()
    }

    func testSchedulerUsesActiveIntervalThenThreeUnavailableRetriesAndStops() async {
        let harness = HermesRecoveryRefreshHarness(results: [[active], nil, nil, nil, nil])
        let store = fixture(harness)
        store.startHermesRecoveryForTesting()
        await harness.waitForSleepCount(1)
        for count in 2...4 {
            await harness.advance()
            await harness.waitForSleepCount(count)
        }
        let intervals = await harness.intervals
        XCTAssertEqual(intervals, [15, 15, 15, 30])
        await harness.advance()
        await waitForRecoveryToStop(store)
        let calls = await harness.probeCount
        let finalIntervals = await harness.intervals
        XCTAssertEqual(calls, 5)
        XCTAssertEqual(finalIntervals.count, 4)
        XCTAssertTrue(store.tasks.isEmpty)
        XCTAssertFalse(store.hasHermesRecoveryRefreshForTesting)
        _ = await store.shutdown()
    }

    func testSchedulerStopsAtAuthoritativeIdleAndSleepWakeStartsOneFreshCycle() async {
        let harness = HermesRecoveryRefreshHarness(results: [[active], [active], []])
        let store = fixture(harness)
        store.startHermesRecoveryForTesting()
        await harness.waitForSleepCount(1)
        store.handleSystemWillSleep()
        XCTAssertTrue(store.tasks.isEmpty)
        await store.handleSystemDidWake()
        await harness.waitForSleepCount(2)
        XCTAssertTrue(store.tasks.isEmpty)
        await harness.advance()
        await harness.waitForSleepCount(3)
        XCTAssertEqual(store.tasks.map(\.id), [active.sessionId])
        await harness.advance()
        await waitForRecoveryToStop(store)
        let intervals = await harness.intervals
        XCTAssertEqual(intervals, [15, 15, 15])
        XCTAssertTrue(store.tasks.isEmpty)
        XCTAssertFalse(store.hasHermesRecoveryRefreshForTesting)
        _ = await store.shutdown()
    }

    func testLastHookOwnedCandidateCancelsSleepingSchedulerWithoutAnotherProbe() async {
        for endsSession in [false, true] {
            let harness = HermesRecoveryRefreshHarness(results: [[active]])
            let store = fixture(harness)
            store.startHermesRecoveryForTesting()
            await harness.waitForSleepCount(1)
            if endsSession {
                await store.ingestLocalAgentEvent(source: "hermes",
                    event: LocalAgentEvent(sessionId: active.sessionId, action: .sessionEnd))
            } else {
                await store.applyLocalSnapshot(source: "hermes", [task(active.sessionId, status: .waiting)])
            }
            // The fake sleep never advances: ownership itself must cancel it.
            await waitForRecoveryToStop(store)
            let probes = await harness.probeCount
            let intervals = await harness.intervals
            XCTAssertEqual(probes, 1)
            XCTAssertEqual(intervals, [15])
            XCTAssertFalse(store.hasHermesRecoveryRefreshForTesting)
            XCTAssertEqual(store.tasks.map(\.status), endsSession ? [] : [.waiting])
            _ = await store.shutdown()
        }
    }

    func testSupersededReplacementDiscoveryWithdrawsPreviousScopeAndStops() async {
        let gate = HermesRecoveryRefreshProbeGate()
        let harness = HermesRecoveryRefreshHarness(results: [[active]], gatedProbes: [2: gate])
        let store = fixture(harness)
        store.startHermesRecoveryForTesting()
        await harness.waitForSleepCount(1)
        store.startHermesRecoveryForTesting()
        await harness.waitForSleepCount(2)
        await harness.advance()
        await gate.waitUntilRequested()
        XCTAssertEqual(store.tasks.map(\.id), [active.sessionId])
        let hook = task("unrelated", status: .running)
        await store.applyLocalSnapshot(source: "hermes", [hook])
        await gate.resolve([active])
        await waitForRecoveryToStop(store)
        XCTAssertEqual(store.tasks, [hook])
        XCTAssertFalse(store.hasHermesRecoveryRefreshForTesting)
        let probes = await harness.probeCount
        let intervals = await harness.intervals
        XCTAssertEqual(probes, 2)
        XCTAssertEqual(intervals, [15, 15])
        _ = await store.shutdown()
    }

    func testInitialUnavailableAndEmptyHaveNoFollowUpAndPreviewCannotSchedule() async {
        for initial: [HermesDesktopRuntimeSession]? in [nil, []] {
            let harness = HermesRecoveryRefreshHarness(results: [initial])
            let store = fixture(harness)
            store.startHermesRecoveryForTesting()
            await waitForRecoveryToStop(store)
            let intervals = await harness.intervals
            let probes = await harness.probeCount
            XCTAssertTrue(intervals.isEmpty)
            XCTAssertEqual(probes, 1)
            _ = await store.shutdown()
        }
        let preview = TaskStore.presentationFixture()
        preview.startHermesRecoveryForTesting()
        XCTAssertFalse(preview.ownsRuntimeResourcesForTesting)
        XCTAssertFalse(preview.hasHermesRecoveryRefreshForTesting)
    }

    private func waitForRecoveryToStop(_ store: TaskStore) async {
        let deadline = Date.now.addingTimeInterval(2)
        while store.hasScheduledHermesRecoveryForTesting {
            guard Date.now < deadline else {
                XCTFail("Hermes recovery did not stop without shutdown or another fake-clock advance")
                return
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    private func fixture(_ harness: HermesRecoveryRefreshHarness) -> TaskStore {
        TaskStore.hermesRecoveryLifecycleFixture(dependencies: .init(
            probe: { await harness.probe() },
            sleep: { try await harness.sleep($0) },
            now: { Date(timeIntervalSince1970: 100_000) },
            continuousNow: { harness.clock.now() }
        ))
    }

    private func task(_ id: String, status: TaskStatus) -> AgentTask {
        AgentTask(id: id, source: "hermes", title: "Hook task", status: status,
                  createdAt: .now, updatedAt: .now, taskURL: "")
    }
}

private actor HermesRecoveryRefreshHarness {
    nonisolated let clock = HermesSamplerTestClock()
    private var results: [[HermesDesktopRuntimeSession]?]
    private let gatedProbes: [Int: HermesRecoveryRefreshProbeGate]
    private(set) var probeCount = 0
    private(set) var intervals: [TimeInterval] = []
    private var sleeper: (UUID, TimeInterval, CheckedContinuation<Void, Error>)?
    private var waiters: [(probes: Int, sleeps: Int, continuation: CheckedContinuation<Void, Never>)] = []

    init(results: [[HermesDesktopRuntimeSession]?], gatedProbes: [Int: HermesRecoveryRefreshProbeGate] = [:]) {
        self.results = results
        self.gatedProbes = gatedProbes
    }

    func probe() async -> [HermesDesktopRuntimeSession]? {
        probeCount += 1
        notifyWaiters()
        if let gate = gatedProbes[probeCount] { return await gate.snapshot() }
        return results.isEmpty ? nil : results.removeFirst()
    }

    func sleep(_ delay: TimeInterval) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled { continuation.resume(throwing: CancellationError()); return }
                sleeper = (id, delay, continuation)
                intervals.append(delay)
                notifyWaiters()
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    func advance() {
        let current = sleeper
        sleeper = nil
        if let current { clock.advance(current.1); current.2.resume() }
    }

    private func cancel(_ id: UUID) {
        guard let current = sleeper, current.0 == id else { return }
        sleeper = nil
        current.2.resume(throwing: CancellationError())
    }

    func waitForSleepCount(_ count: Int) async {
        guard intervals.count < count else { return }
        await withCheckedContinuation { waiters.append((0, count, $0)) }
    }

    func waitForProbeCount(_ count: Int) async {
        guard probeCount < count else { return }
        await withCheckedContinuation { waiters.append((count, 0, $0)) }
    }

    private func notifyWaiters() {
        let completed = waiters.filter { probeCount >= $0.probes && intervals.count >= $0.sleeps }
        waiters.removeAll { probeCount >= $0.probes && intervals.count >= $0.sleeps }
        for waiter in completed { waiter.continuation.resume() }
    }
}

private actor HermesRecoveryRefreshProbeGate {
    private var requested = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var result: CheckedContinuation<[HermesDesktopRuntimeSession]?, Never>?

    func snapshot() async -> [HermesDesktopRuntimeSession]? {
        requested = true
        let current = waiters
        waiters = []
        current.forEach { $0.resume() }
        return await withCheckedContinuation { result = $0 }
    }

    func waitUntilRequested() async {
        guard !requested else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func resolve(_ observations: [HermesDesktopRuntimeSession]?) {
        result?.resume(returning: observations)
        result = nil
    }
}
