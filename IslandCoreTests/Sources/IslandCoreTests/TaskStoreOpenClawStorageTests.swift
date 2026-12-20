import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class TaskStoreOpenClawStorageTests: XCTestCase {
    func testLeaseWithdrawsRowsAndRejectsHeldActorPublicationWithoutTerminalHistory() async throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        let store = TaskStore.openClawStorageFixture(configURL: fixture.config, volumeInspector: fixture.inspector)
        let event = try activity(fixture)
        await store.ingestLocalAgentEvent(source: "openclaw", event: event)
        XCTAssertEqual(store.tasks.count, 1)
        let raw = store.tasks
        let gate = OpenClawStoragePublicationGate()
        store.holdOpenClawConnectorForTesting { await gate.hold() }
        let pending = Task { await store.ingestLocalAgentEvent(source: "openclaw", event: event) }
        await gate.waitForStart()
        var transitions: [TaskTransition] = []
        store.onTaskTransition = { transitions.append($0) }
        let lease = await store.beginOpenClawPluginStorageMutation()
        XCTAssertNotNil(lease)
        XCTAssertTrue(store.tasks.isEmpty)
        await gate.release()
        await pending.value
        await store.applyLocalSnapshot(source: "openclaw", raw)
        await store.ingestLocalAgentEvent(source: "openclaw", event: event)
        XCTAssertTrue(store.tasks.isEmpty)
        XCTAssertFalse(store.localHookEventSources.contains("openclaw"))
        XCTAssertTrue(transitions.isEmpty)
        XCTAssertTrue(store.storedTaskHistory.isEmpty)
        store.holdOpenClawConnectorForTesting()
        store.finishOpenClawPluginStorageMutation(try XCTUnwrap(lease))
        await store.ingestLocalAgentEvent(source: "openclaw", event: event)
        XCTAssertEqual(store.tasks.count, 1)
        _ = await store.shutdown()
    }

    func testFileDriftWhileActorPublicationIsHeldCannotPublishTaskOrReceipt() async throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        let store = TaskStore.openClawStorageFixture(configURL: fixture.config, volumeInspector: fixture.inspector)
        let event = try activity(fixture)
        let gate = OpenClawStoragePublicationGate()
        store.holdOpenClawConnectorForTesting { await gate.hold() }
        let pending = Task { await store.ingestLocalAgentEvent(source: "openclaw", event: event) }
        await gate.waitForStart()
        let file = fixture.local.appendingPathComponent("handler.js")
        try fixture.replace(Data(contentsOf: file), at: file)
        await gate.release()
        await pending.value
        XCTAssertTrue(store.tasks.isEmpty)
        XCTAssertFalse(store.hasReceivedCurrentOpenClawPluginActivity)
        XCTAssertFalse(store.localHookEventSources.contains("openclaw"))
        _ = await store.shutdown()
    }

    func testExternalVolumeDriftWithdrawsWithoutCompletionAndPreservesOtherSources() async throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        _ = try fixture.move()
        let store = TaskStore.openClawStorageFixture(configURL: fixture.config, volumeInspector: fixture.inspector)
        let other = AgentTask(id: "other", source: "claude-code", title: "Other", status: .running,
                              createdAt: .now, updatedAt: .now, taskURL: "")
        await store.applyLocalSnapshot(source: "claude-code", [other])
        await store.ingestLocalAgentEvent(source: "openclaw", event: try activity(fixture))
        XCTAssertEqual(store.tasks.count, 2)
        var transitions: [TaskTransition] = []
        store.onTaskTransition = { transitions.append($0) }
        fixture.probe.ownership = false
        await store.revalidateOpenClawPluginActivity()
        XCTAssertEqual(store.tasks, [other])
        XCTAssertTrue(transitions.isEmpty)
        XCTAssertTrue(store.storedTaskHistory.isEmpty)
        XCTAssertFalse(store.localHookEventSources.contains("openclaw"))
        _ = await store.shutdown()
    }

    func testLateOldGenerationCannotWithdrawValidSuccessor() async throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        let stale = try activity(fixture)
        _ = try fixture.move()
        let store = TaskStore.openClawStorageFixture(configURL: fixture.config, volumeInspector: fixture.inspector)
        let fresh = try activity(fixture)
        await store.ingestLocalAgentEvent(source: "openclaw", event: fresh)
        let accepted = store.tasks
        XCTAssertEqual(accepted.count, 1)
        await store.ingestLocalAgentEvent(source: "openclaw", event: stale)
        XCTAssertEqual(store.tasks, accepted)
        XCTAssertTrue(store.localHookEventSources.contains("openclaw"))
        _ = await store.shutdown()
    }

    func testIdleVolumeCheckRevokesReceiptAndRowsWithoutAnotherEvent() async throws {
        let fixture = try OpenClawStorageTestFixture(); defer { fixture.remove() }
        _ = try fixture.move()
        let store = TaskStore.openClawStorageFixture(configURL: fixture.config, volumeInspector: fixture.inspector)
        let build = OpenClawPluginBuildLabel(OpenClawHookPack.currentBuildIdentifier)
        let event = try activity(fixture).withOpenClawPluginBuildLabel(build)
            .resolvingOpenClawPluginBuild(expected: build)
        let authority = store.localHookBuildReceiptAuthority
        let serve = authority.beginServe(serverToken: 1, expectedBuildIdentifier: OpenClawHookPack.currentBuildIdentifier)
        let permit = try XCTUnwrap(authority.issue(source: "openclaw", serve: serve))
        await LocalHookBuildReceiptContext.$current.withValue(.init(source: "openclaw", event: event, permit: permit)) {
            await store.ingestLocalAgentEvent(source: "openclaw", event: event)
        }
        XCTAssertTrue(store.hasReceivedCurrentOpenClawPluginActivity)
        XCTAssertEqual(store.tasks.count, 1)
        fixture.probe.ownership = false
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while (!store.tasks.isEmpty || store.hasReceivedCurrentOpenClawPluginActivity), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(store.hasReceivedCurrentOpenClawPluginActivity)
        XCTAssertTrue(store.tasks.isEmpty)
        XCTAssertFalse(store.localHookEventSources.contains("openclaw"))
        _ = await store.shutdown()
        XCTAssertFalse(store.ownsRuntimeResourcesForTesting)
    }

    func testLeasePreservesApprovalPreferenceAndRejectsStaleFinishAndOverlap() async throws {
        let store = TaskStore.presentationFixture()
        store.setOpenClawNativeApprovalsEnabled(true)
        let first = await store.beginOpenClawPluginStorageMutation()
        XCTAssertNotNil(first)
        let overlap = await store.beginOpenClawPluginStorageMutation()
        XCTAssertNil(overlap)
        store.setOpenClawNativeApprovalsEnabled(false)
        store.finishOpenClawPluginStorageMutation(UUID())
        XCTAssertTrue(store.ownsRuntimeResourcesForTesting)
        store.finishOpenClawPluginStorageMutation(try XCTUnwrap(first))
        let second = await store.beginOpenClawPluginStorageMutation()
        store.finishOpenClawPluginStorageMutation(try XCTUnwrap(first))
        let stillExclusive = await store.beginOpenClawPluginStorageMutation()
        XCTAssertNil(stillExclusive)
        XCTAssertFalse(store.openClawNativeApprovalsEnabled)
        store.finishOpenClawPluginStorageMutation(try XCTUnwrap(second))
        _ = await store.shutdown()
    }

    func testShutdownJoinsLeaseAndSleepingOrCancelledStartCannotAcquireIt() async throws {
        let store = TaskStore.presentationFixture()
        store.handleSystemWillSleep()
        let sleeping = await store.beginOpenClawPluginStorageMutation()
        XCTAssertNil(sleeping)
        await store.handleSystemDidWake()
        let cancelled = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            return await store.beginOpenClawPluginStorageMutation()
        }
        let cancelledLease = await cancelled.value
        XCTAssertNil(cancelledLease)
        let active = await store.beginOpenClawPluginStorageMutation()
        let lease = try XCTUnwrap(active)
        var finished = false
        let shutdown = Task { let result = await store.shutdown(); finished = true; return result }
        while !store.shutdownStartedForTesting { await Task.yield() }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertFalse(finished)
        store.finishOpenClawPluginStorageMutation(UUID())
        XCTAssertFalse(finished)
        store.finishOpenClawPluginStorageMutation(lease)
        let result = await shutdown.value
        XCTAssertEqual(result, .completed)
        XCTAssertFalse(store.ownsRuntimeResourcesForTesting)
        let stopped = await store.beginOpenClawPluginStorageMutation()
        XCTAssertNil(stopped)
    }

    private func activity(_ fixture: OpenClawStorageTestFixture) throws -> LocalAgentEvent {
        let snapshot = try OpenClawStorageAdmission.capture(configURL: fixture.config, volumeInspector: fixture.inspector)
        return LocalAgentEvent(sessionId: "agent:main:storage", generationId: "turn", action: .running)
            .withOpenClawLoadedStorage(snapshot.loaded)
    }
}

private actor OpenClawStoragePublicationGate {
    private var started = false
    private var released = false
    private var continuation: CheckedContinuation<Void, Never>?
    func hold() async {
        started = true
        guard !released else { return }
        await withCheckedContinuation { continuation = $0 }
    }
    func release() { released = true; continuation?.resume(); continuation = nil }
    func waitForStart() async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !started, ContinuousClock.now < deadline { await Task.yield() }
        XCTAssertTrue(started)
    }
}
