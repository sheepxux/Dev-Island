import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class TaskStoreHermesHookReconciliationTests: XCTestCase {
    private let backend = HermesRuntimeBackendIdentity(pid: 123, processStartMicroseconds: 100_000_000, port: 4321)

    func testTwoIndependentIdleReadsHideOnlyProjectionAndUnrelatedPublicationDoesNotRestoreIt() async throws {
        let harness = HermesHookSamplerHarness(results: [sample(.working), sample(.idle), sample(.idle)])
        let store = fixture(harness)
        await store.ingestLocalAgentEvent(source: "hermes", event: event())
        await harness.waitForReads(1)
        let raw = store.hermesRawTasksForTesting
        var transitions: [TaskTransition] = []
        store.onTaskTransition = { transitions.append($0) }
        await harness.advanceWait()
        await harness.waitForReads(2)
        XCTAssertEqual(store.tasks, raw)
        await harness.advanceWait()
        await stopped(store)
        XCTAssertTrue(store.tasks.isEmpty)
        XCTAssertEqual(store.hermesRawTasksForTesting, raw)
        XCTAssertEqual(store.hermesOverlayCountForTesting, 1)
        XCTAssertTrue(transitions.isEmpty)
        XCTAssertTrue(store.storedTaskHistory.isEmpty)
        await store.ingestLocalAgentEvent(source: "hermes", event: event(id: "other", turn: nil, action: .waiting(phase: "Approval", message: nil), origin: false))
        XCTAssertEqual(store.tasks.map(\.id), ["other"])
        XCTAssertEqual(store.hermesOverlayCountForTesting, 1)
        let reads = await harness.readCount
        XCTAssertEqual(reads, 3)
        _ = await store.shutdown()
    }

    func testRealTerminalAfterOverlayRetainsNormalRunningTransitionBaseline() async {
        for action: LocalAgentEvent.Action in [.completed(phase: nil), .failed(phase: "Error")] {
            let harness = HermesHookSamplerHarness(results: [sample(.working), sample(.idle), sample(.idle)])
            let store = fixture(harness)
            await store.ingestLocalAgentEvent(source: "hermes", event: event())
            await harness.waitForReads(1)
            await harness.advanceWait()
            await harness.waitForReads(2)
            await harness.advanceWait()
            await stopped(store)
            var transitions: [TaskTransition] = []
            store.onTaskTransition = { transitions.append($0) }
            await store.ingestLocalAgentEvent(source: "hermes", event: event(action: action))
            XCTAssertEqual(transitions.count, 1)
            XCTAssertEqual(transitions.first?.oldStatus, .running)
            XCTAssertEqual(transitions.first?.newStatus, store.tasks.first?.status)
            XCTAssertEqual(store.hermesOverlayCountForTesting, 0)
            XCTAssertFalse(store.hasScheduledHermesRecoveryForTesting)
            _ = await store.shutdown()
        }
    }

    func testRawNextTurnBeforeConnectorApplyPreventsInFlightIdleCommit() async {
        let readGate = HermesHookSampleGate()
        let harness = HermesHookSamplerHarness(results: [sample(.working), sample(.idle)], gated: [3: readGate])
        let store = fixture(harness)
        await store.ingestLocalAgentEvent(source: "hermes", event: event())
        await harness.waitForReads(1)
        await harness.advanceWait()
        await harness.waitForReads(2)
        await harness.advanceWait()
        await readGate.waitForRequest()
        let hookGate = HermesHookReceiptGate()
        store.holdHermesConnectorForTesting(before: { event in
            if event.generationId == "T2" { await hookGate.hold() }
        })
        let next = Task { await store.ingestLocalAgentEvent(source: "hermes", event: event(turn: "T2")) }
        await hookGate.waitForRequest()
        await readGate.resolve(sample(.idle))
        await stopped(store)
        XCTAssertEqual(store.tasks.first?.status, .running)
        XCTAssertEqual(store.hermesOverlayCountForTesting, 0)
        XCTAssertEqual(store.hermesAttemptsForTesting(sessionID: "session", turnID: "T1"), 3)
        await hookGate.release()
        await next.value
        XCTAssertEqual(store.tasks.first?.status, .running)
        _ = await store.shutdown()
    }

    func testLaterFullPublicationCarriesDelayedAcceptedRowAndOldPublicationCannotOverwriteIt() async {
        let harness = HermesHookSamplerHarness(results: [sample(.working), sample(.idle), sample(.idle)])
        let store = fixture(harness)
        await store.ingestLocalAgentEvent(source: "hermes", event: event())
        await harness.waitForReads(1)
        await harness.advanceWait()
        await harness.waitForReads(2)
        await harness.advanceWait()
        await stopped(store)
        let hookGate = HermesHookReceiptGate()
        store.holdHermesConnectorForTesting(after: { event in
            if event.generationId == "T2" { await hookGate.hold() }
        })
        let delayed = Task { await store.ingestLocalAgentEvent(source: "hermes", event: event(turn: "T2")) }
        await hookGate.waitForRequest()
        XCTAssertTrue(store.tasks.isEmpty)
        await store.ingestLocalAgentEvent(source: "hermes", event: event(id: "other", turn: nil, action: .waiting(phase: "Approval", message: nil), origin: false))
        XCTAssertEqual(Set(store.tasks.map(\.id)), ["session", "other"])
        XCTAssertEqual(store.hermesOverlayCountForTesting, 0)
        let newest = store.hermesRawTasksForTesting
        await hookGate.release()
        await delayed.value
        XCTAssertEqual(store.hermesRawTasksForTesting, newest)
        _ = await store.shutdown()
    }

    func testRejectedOldGenerationKeepsCurrentOverlayAndCannotRestartSampler() async {
        let harness = HermesHookSamplerHarness(results: [sample(.working), sample(.working), sample(.idle), sample(.idle)])
        let store = fixture(harness)
        await store.ingestLocalAgentEvent(source: "hermes", event: event())
        await harness.waitForReads(1)
        await store.ingestLocalAgentEvent(source: "hermes", event: event(turn: "T2"))
        await harness.advanceWait()
        await harness.waitForReads(2)
        await harness.advanceWait()
        await harness.waitForReads(3)
        await harness.advanceWait()
        await stopped(store)
        XCTAssertTrue(store.tasks.isEmpty)
        await store.ingestLocalAgentEvent(source: "hermes", event: event(turn: "T1"))
        XCTAssertTrue(store.tasks.isEmpty)
        XCTAssertEqual(store.hermesOverlayCountForTesting, 1)
        XCTAssertFalse(store.hasScheduledHermesRecoveryForTesting)
        XCTAssertEqual(store.hermesAttemptsForTesting(sessionID: "session", turnID: "T2"), 3)
        _ = await store.shutdown()
    }

    func testListenerDisconnectRejectsHeldNativeIdleAndRestoresRawWithoutTransition() async {
        let gate = HermesHookSampleGate()
        let harness = HermesHookSamplerHarness(results: [sample(.working), sample(.idle)], gated: [3: gate])
        let store = fixture(harness)
        await store.ingestLocalAgentEvent(source: "hermes", event: event())
        await harness.waitForReads(1)
        await harness.advanceWait()
        await harness.waitForReads(2)
        await harness.advanceWait()
        await gate.waitForRequest()
        var transitions: [TaskTransition] = []
        store.onTaskTransition = { transitions.append($0) }
        store.applyLocalHookServiceStatus(.stopped, receiptBoundary: .now)
        await gate.resolve(sample(.idle))
        await stopped(store)
        XCTAssertEqual(store.tasks.first?.status, .running)
        XCTAssertEqual(store.hermesOverlayCountForTesting, 0)
        XCTAssertTrue(transitions.isEmpty)
        store.applyLocalHookServiceStatus(.listening, receiptBoundary: .now)
        XCTAssertFalse(store.hasScheduledHermesRecoveryForTesting)
        _ = await store.shutdown()
    }

    func testAcceptedRealTerminalReceiptSurvivesSleepWhileItsPublicationIsHeld() async {
        let harness = HermesHookSamplerHarness(results: [sample(.working)])
        let store = fixture(harness)
        await store.ingestLocalAgentEvent(source: "hermes", event: event())
        await harness.waitForReads(1)
        let gate = HermesHookReceiptGate()
        store.holdHermesConnectorForTesting(after: { event in
            if case .completed = event.action { await gate.hold() }
        })
        let terminal = Task { await store.ingestLocalAgentEvent(source: "hermes", event: event(action: .completed(phase: nil))) }
        await gate.waitForRequest()
        store.handleSystemWillSleep()
        await gate.release()
        await terminal.value
        await stopped(store)
        XCTAssertEqual(store.hermesRawTasksForTesting.first?.status, .completed)
        XCTAssertEqual(store.tasks.first?.status, .completed)
        XCTAssertEqual(store.hermesHookCandidateCountForTesting, 0)
        _ = await store.shutdown()
    }

    func testRejectedNewPipelineEventCannotRequalifyAnOldAcceptedRow() async {
        let harness = HermesHookSamplerHarness(results: [sample(.working)])
        let store = fixture(harness)
        await store.ingestLocalAgentEvent(source: "hermes", event: event())
        await harness.waitForReads(1)
        let gate = HermesHookReceiptGate()
        store.holdHermesConnectorForTesting(after: { event in
            if event.generationId == "T2" { await gate.hold() }
        })
        let oldPipeline = Task { await store.ingestLocalAgentEvent(source: "hermes", event: event(turn: "T2")) }
        await gate.waitForRequest()
        store.applyLocalHookServiceStatus(.stopped, receiptBoundary: .now)
        store.applyLocalHookServiceStatus(.listening, receiptBoundary: .now)
        await store.ingestLocalAgentEvent(source: "hermes", event: event(turn: "T1"))
        await gate.release()
        await oldPipeline.value
        await stopped(store)
        XCTAssertEqual(store.tasks.first?.status, .running)
        XCTAssertEqual(store.hermesHookCandidateCountForTesting, 0)
        XCTAssertEqual(store.hermesAttemptsForTesting(sessionID: "session", turnID: "T2"), 0)
        let reads = await harness.readCount
        XCTAssertEqual(reads, 1)
        // A genuinely accepted Running event in the new pipeline can enroll.
        store.holdHermesConnectorForTesting()
        await store.ingestLocalAgentEvent(source: "hermes", event: event(turn: "T2"))
        XCTAssertEqual(store.hermesHookCandidateCountForTesting, 1)
        _ = await store.shutdown()
    }

    func testSharedSamplerHasOneFlightAndChargesOnlyDueHookScopes() async {
        let harness = HermesHookSamplerHarness(results: [
            sample(.working, recovered: .working), sample(.working, recovered: .working),
            sample(.working, recovered: .idle), sample(.idle), sample(.idle)
        ])
        let store = fixture(harness)
        store.startHermesRecoveryForTesting()
        await harness.waitForReads(1)
        await harness.waitForWait()
        await store.ingestLocalAgentEvent(source: "hermes", event: event())
        for count in 2...5 {
            await harness.advanceWait()
            await harness.waitForReads(count)
        }
        await stopped(store)
        XCTAssertTrue(store.tasks.isEmpty)
        XCTAssertEqual(store.hermesAttemptsForTesting(sessionID: "session", turnID: "T1"), 3)
        let starts = await harness.readStarts
        XCTAssertEqual(starts, [0, 15, 30, 45, 60])
        let maximum = await harness.maximumInFlight
        XCTAssertEqual(maximum, 1)
        _ = await store.shutdown()
    }

    func testOldObserverAndMissingTurnDoNotStartAnySampler() async {
        let harness = HermesHookSamplerHarness(results: [])
        let store = fixture(harness)
        await store.ingestLocalAgentEvent(source: "hermes", event: event(origin: false))
        await store.ingestLocalAgentEvent(source: "hermes", event: event(id: "missing-turn", turn: nil))
        XCTAssertEqual(store.tasks.count, 2)
        XCTAssertFalse(store.hasScheduledHermesRecoveryForTesting)
        XCTAssertEqual(store.hermesHookCandidateCountForTesting, 0)
        let reads = await harness.readCount
        XCTAssertEqual(reads, 0)
        _ = await store.shutdown()
    }

    func testStorageLeaseRejectsHeldActorPublicationAndLegacySnapshotWithoutTerminalTransition() async throws {
        let store = fixture(HermesHookSamplerHarness(results: []))
        await store.ingestLocalAgentEvent(source: "hermes", event: event(origin: false))
        let raw = store.tasks
        let gate = HermesHookReceiptGate()
        store.holdHermesConnectorForTesting(after: { _ in await gate.hold() })
        let pending = Task { await store.ingestLocalAgentEvent(source: "hermes", event: event(turn: "T2", origin: false)) }
        await gate.waitForRequest()
        var transitions: [TaskTransition] = []
        store.onTaskTransition = { transitions.append($0) }
        let lease = await store.beginHermesPluginStorageMutation()
        XCTAssertNotNil(lease)
        XCTAssertTrue(store.tasks.isEmpty)
        await gate.release()
        await pending.value
        await store.applyLocalSnapshot(source: "hermes", raw)
        await store.ingestLocalAgentEvent(source: "hermes", event: event(turn: "T3", origin: false))
        XCTAssertTrue(store.tasks.isEmpty)
        XCTAssertTrue(store.hermesRawTasksForTesting.isEmpty)
        XCTAssertFalse(store.localHookEventSources.contains("hermes"))
        XCTAssertTrue(transitions.isEmpty)
        XCTAssertTrue(store.storedTaskHistory.isEmpty)
        store.holdHermesConnectorForTesting()
        store.finishHermesPluginStorageMutation(try XCTUnwrap(lease))
        await store.ingestLocalAgentEvent(source: "hermes", event: event(turn: "T4", origin: false))
        XCTAssertEqual(store.tasks.map(\.id), ["session"])
        _ = await store.shutdown()
    }

    func testStorageLeaseInvalidatesHeldNativeReadAndDoesNotRestartSamplerDuringMutation() async throws {
        let gate = HermesHookSampleGate()
        let harness = HermesHookSamplerHarness(results: [], gated: [1: gate])
        let store = fixture(harness)
        await store.ingestLocalAgentEvent(source: "hermes", event: event())
        await gate.waitForRequest()
        let lease = await store.beginHermesPluginStorageMutation()
        XCTAssertNotNil(lease)
        await gate.resolve(sample(.working, recovered: .working))
        await stopped(store)
        await store.recoverHermesDesktopSessions { [.init(sessionId: "late", status: .working)] }
        XCTAssertTrue(store.tasks.isEmpty)
        XCTAssertFalse(store.hasScheduledHermesRecoveryForTesting)
        let count = await harness.readCount
        XCTAssertEqual(count, 1)
        store.finishHermesPluginStorageMutation(try XCTUnwrap(lease))
        _ = await store.shutdown()
    }

    func testStorageLeasePreservesOtherSourcesAndOptOutAndIgnoresStaleFinish() async throws {
        let store = fixture(HermesHookSamplerHarness(results: []))
        store.setHermesNativeApprovalsEnabled(true)
        let first = await store.beginHermesPluginStorageMutation()
        let overlap = await store.beginHermesPluginStorageMutation()
        XCTAssertNotNil(first)
        XCTAssertNil(overlap)
        let other = AgentTask(id: "other", source: "claude-code", title: "Claude", status: .running,
            createdAt: .now, updatedAt: .now, taskURL: "")
        await store.applyLocalSnapshot(source: "claude-code", [other])
        store.setHermesNativeApprovalsEnabled(false)
        store.finishHermesPluginStorageMutation(UUID())
        await store.applyLocalSnapshot(source: "hermes", [AgentTask(id: "ignored", source: "hermes", title: "Hermes",
            status: .running, createdAt: .now, updatedAt: .now, taskURL: "")])
        XCTAssertEqual(store.tasks, [other])
        store.finishHermesPluginStorageMutation(try XCTUnwrap(first))
        XCTAssertFalse(store.hermesNativeApprovalsEnabled)
        let second = await store.beginHermesPluginStorageMutation()
        XCTAssertNotNil(second)
        store.finishHermesPluginStorageMutation(try XCTUnwrap(first))
        let blocked = await store.beginHermesPluginStorageMutation()
        XCTAssertNil(blocked)
        store.finishHermesPluginStorageMutation(try XCTUnwrap(second))
        XCTAssertEqual(store.tasks, [other])
        _ = await store.shutdown()
    }

    func testGracefulShutdownJoinsActiveStorageLeaseAndStaleFinishCannotReleaseIt() async throws {
        let store = fixture(HermesHookSamplerHarness(results: []))
        let active = await store.beginHermesPluginStorageMutation()
        let lease = try XCTUnwrap(active)
        var completed = 0
        let first = Task { let result = await store.shutdown(); completed += 1; return result }
        let second = Task { let result = await store.shutdown(); completed += 1; return result }
        while !store.shutdownStartedForTesting { await Task.yield() }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(completed, 0)
        XCTAssertTrue(store.ownsRuntimeResourcesForTesting)
        store.finishHermesPluginStorageMutation(UUID())
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(completed, 0)
        store.finishHermesPluginStorageMutation(lease)
        let firstResult = await first.value
        let secondResult = await second.value
        XCTAssertEqual(firstResult, .completed)
        XCTAssertEqual(secondResult, .completed)
        XCTAssertEqual(completed, 2)
        XCTAssertFalse(store.ownsRuntimeResourcesForTesting)
    }

    func testStorageLeaseCannotStartWhileSleepingCancelledOrShutDown() async {
        let store = fixture(HermesHookSamplerHarness(results: []))
        store.handleSystemWillSleep()
        let sleeping = await store.beginHermesPluginStorageMutation()
        XCTAssertNil(sleeping)
        await store.handleSystemDidWake()
        let cancelled = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            return await store.beginHermesPluginStorageMutation()
        }
        let result = await cancelled.value
        XCTAssertNil(result)
        _ = await store.shutdown()
        let stopped = await store.beginHermesPluginStorageMutation()
        XCTAssertNil(stopped)
    }

    private func fixture(_ harness: HermesHookSamplerHarness) -> TaskStore {
        TaskStore.hermesHookReconciliationFixture(dependencies: .init(
            sample: { await harness.read() }, sleep: { try await harness.sleep($0) },
            now: { Date(timeIntervalSince1970: 100_000) }, continuousNow: { harness.clock.now() }))
    }

    private func event(id: String = "session", turn: String? = "T1", action: LocalAgentEvent.Action = .running,
                       origin: Bool = true) -> LocalAgentEvent {
        LocalAgentEvent(sessionId: id, generationId: turn, rejectsSupersededGenerationRestart: true,
            runtimeOrigin: origin ? .init(pid: backend.pid, processStartMicroseconds: backend.processStartMicroseconds) : nil,
            action: action)
    }

    private func sample(_ status: HermesDesktopRuntimeSession.Status,
                        recovered: HermesDesktopRuntimeSession.Status? = nil) -> HermesRuntimeSample {
        let identity = HermesRuntimeIdentity(backend: backend, leaseID: "lease", runtimeID: "runtime", sessionID: "session")
        var recovery: [HermesDesktopRuntimeSession] = [.init(sessionId: "session", status: status)]
        if let recovered { recovery.append(.init(sessionId: "recovered", status: recovered)) }
        return HermesRuntimeSample(backend: backend, rows: [.init(identity: identity, status: status)],
            stableLeaseIdentities: [identity], supportsHookReconciliation: true, recoverySessions: recovery)
    }

    private func stopped(_ store: TaskStore) async {
        let limit = Date.now.addingTimeInterval(2)
        while store.hasScheduledHermesRecoveryForTesting, Date.now < limit {
            try? await Task.sleep(for: .milliseconds(2))
        }
        XCTAssertFalse(store.hasScheduledHermesRecoveryForTesting, "Sampler must stop without a further timer or shutdown")
    }
}

private actor HermesHookSamplerHarness {
    nonisolated let clock = HermesSamplerTestClock()
    private var results: [HermesRuntimeSample?]
    private let gated: [Int: HermesHookSampleGate]
    private var sleeper: (UUID, TimeInterval, CheckedContinuation<Void, Error>)?
    private var readWaiters: [(Int, CheckedContinuation<Void, Never>)] = []
    private var sleepWaiters: [CheckedContinuation<Void, Never>] = []
    private var firstStart: ContinuousClock.Instant?
    private var inFlight = 0
    private(set) var maximumInFlight = 0
    private(set) var readCount = 0
    private(set) var readStarts: [TimeInterval] = []

    init(results: [HermesRuntimeSample?], gated: [Int: HermesHookSampleGate] = [:]) {
        self.results = results
        self.gated = gated
    }

    func read() async -> HermesRuntimeSample? {
        let start = clock.now()
        if firstStart == nil { firstStart = start }
        let elapsed = firstStart!.duration(to: start).components
        readStarts.append(Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
        readCount += 1
        inFlight += 1
        maximumInFlight = max(maximumInFlight, inFlight)
        let result: HermesRuntimeSample?
        if let gate = gated[readCount] { result = await gate.read() }
        else { result = results.isEmpty ? nil : results.removeFirst() }
        inFlight -= 1
        let finished = readWaiters.filter { $0.0 <= readCount }
        readWaiters.removeAll { $0.0 <= readCount }
        finished.forEach { $0.1.resume() }
        return result
    }

    func waitForReads(_ count: Int) async {
        if readCount >= count { return }
        await withCheckedContinuation { readWaiters.append((count, $0)) }
    }

    func sleep(_ delay: TimeInterval) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled { continuation.resume(throwing: CancellationError()); return }
                sleeper = (id, delay, continuation)
                let waiters = sleepWaiters
                sleepWaiters.removeAll()
                waiters.forEach { $0.resume() }
            }
        } onCancel: { Task { await self.cancelSleep(id) } }
    }

    func advanceWait() async {
        while sleeper == nil { await withCheckedContinuation { sleepWaiters.append($0) } }
        guard let current = sleeper else { return }
        sleeper = nil
        clock.advance(current.1)
        current.2.resume()
    }

    func waitForWait() async {
        while sleeper == nil { await withCheckedContinuation { sleepWaiters.append($0) } }
    }

    private func cancelSleep(_ id: UUID) {
        guard let current = sleeper, current.0 == id else { return }
        sleeper = nil
        current.2.resume(throwing: CancellationError())
    }
}

private actor HermesHookSampleGate {
    private var requested = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var pending: CheckedContinuation<HermesRuntimeSample?, Never>?

    func read() async -> HermesRuntimeSample? {
        requested = true
        waiters.forEach { $0.resume() }; waiters.removeAll()
        return await withCheckedContinuation { pending = $0 }
    }

    func waitForRequest() async {
        if requested { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func resolve(_ sample: HermesRuntimeSample?) { pending?.resume(returning: sample); pending = nil }
}

private actor HermesHookReceiptGate {
    private var requested = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var pending: CheckedContinuation<Void, Never>?

    func hold() async {
        requested = true
        waiters.forEach { $0.resume() }; waiters.removeAll()
        await withCheckedContinuation { pending = $0 }
    }

    func waitForRequest() async {
        if requested { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() { pending?.resume(); pending = nil }
}
