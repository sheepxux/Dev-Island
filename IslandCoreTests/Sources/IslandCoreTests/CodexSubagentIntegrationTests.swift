import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class CodexSubagentIntegrationTests: XCTestCase {
    private let parentID = "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA"
    private let childID = "BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB"
    private let date = Date(timeIntervalSince1970: 1_788_690_000)

    private func task(_ id: String, source: String = "codex", status: TaskStatus = .running,
                      offset: TimeInterval = 0, parent: String? = nil) -> AgentTask {
        AgentTask(id: id, source: source, title: parent == nil ? "Workspace" : "Explorer",
                  status: status, createdAt: date, updatedAt: date.addingTimeInterval(offset),
                  taskURL: "file:///workspace/",
                  parentIdentity: parent.map { TaskIdentity(source: source, id: $0) })
    }

    func testFreshHookAndPendingRequestKeepObservedFamilyWithoutChangingParent() {
        let parent = task(parentID)
        let observedChild = task(childID, status: .completed, parent: parentID)
        let pendingChild = task(childID, status: .waiting, offset: 20)
        let snapshot = CodexSessionReconciler.reconcile(
            hooks: [parent, pendingChild],
            observations: [.init(task: observedChild, turnID: "turn")],
            pendingTasks: [pendingChild])
        XCTAssertEqual(snapshot.first { $0.id == childID }?.parentIdentity, parent.identity)
        XCTAssertEqual(snapshot.first { $0.id == childID }?.status, .waiting)
        XCTAssertEqual(snapshot.first { $0.id == parentID }, parent,
                       "A child completion never infers the parent's result")
    }

    func testChildLifecycleIsQuietButRealPendingRequestRemainsAnswerable() async {
        let store = TaskStore.mock(tasks: [])
        var transitions: [TaskTransition] = []
        store.onTaskTransition = { transitions.append($0) }
        let parent = task(parentID)
        await store.applyCodexSessionObservations([
            .init(task: parent, turnID: "parent-turn"),
            .init(task: task(childID, parent: parentID), turnID: "child-turn")
        ], isInitialSnapshot: true)
        await store.applyCodexSessionObservations([
            .init(task: parent, turnID: "parent-turn"),
            .init(task: task(childID, status: .completed, offset: 1, parent: parentID), turnID: "child-turn")
        ])
        XCTAssertTrue(transitions.isEmpty)
        XCTAssertEqual(store.tasks.first { $0.id == parentID }?.status, .running)

        let request = AgentActionRequest(source: "codex", sessionId: childID, kind: .permission,
                                         title: "Allow command", message: "Synthetic child request", timeout: 5)
        let response = Task { @MainActor in await store.awaitActionDecision(for: request) }
        for _ in 0..<100 where store.pendingActionRequests.isEmpty { await Task.yield() }
        XCTAssertEqual(store.pendingActionRequests.map(\.id), [request.id])
        XCTAssertEqual(store.tasks.first { $0.id == childID }?.status, .waiting)
        XCTAssertEqual(store.tasks.first { $0.id == childID }?.parentIdentity, parent.identity)
        XCTAssertTrue(store.respond(to: request.id, decision: .deny))
        let decision = await response.value
        XCTAssertEqual(decision, .deny)
        XCTAssertTrue(store.pendingActionRequests.isEmpty)
        XCTAssertTrue(transitions.isEmpty, "Actual decisions remain separate from lifecycle notifications")
        _ = await store.shutdown()
    }

    func testHookOwnershipKeepsKnownParentAfterObservationPruningAndMonitoringOff() async {
        let store = TaskStore.mock(tasks: [])
        await store.applyCodexSessionObservations([
            .init(task: task(childID, parent: parentID), turnID: "child-turn")
        ])
        await store.applyLocalSnapshot(source: "codex", [task(childID, offset: 1)])
        await store.applyCodexSessionObservations([])
        store.setCodexSessionMonitoringEnabled(false)
        await store.applyLocalSnapshot(source: "codex", [task(childID, status: .completed, offset: 2)])
        XCTAssertEqual(store.tasks.count, 1, "A missing parent must not be manufactured")
        XCTAssertEqual(store.tasks.first?.parentIdentity, TaskIdentity(source: "codex", id: parentID))
        XCTAssertEqual(store.tasks.first?.status, .completed)
        _ = await store.shutdown()
    }

    func testLateHookAfterChildLeavesEveryLiveSnapshotDoesNotBecomeARoot() async {
        let store = TaskStore.mock(tasks: [])
        await store.applyCodexSessionObservations([
            .init(task: task(childID, parent: parentID), turnID: "child-turn")
        ])
        await store.applyCodexSessionObservations([])
        await store.applyLocalSnapshot(source: "codex", [])
        XCTAssertTrue(store.tasks.isEmpty)
        var transitions: [TaskTransition] = []
        store.onTaskTransition = { transitions.append($0) }
        await store.applyLocalSnapshot(source: "codex", [task(childID, status: .completed, offset: 2)])
        XCTAssertEqual(store.tasks.first?.parentIdentity, TaskIdentity(source: "codex", id: parentID))
        XCTAssertTrue(transitions.isEmpty)
        _ = await store.shutdown()
    }

    func testRelationshipCacheEvictsInactiveIdentitiesBeforeLiveOnesWithoutReparenting() {
        var cache = CodexSubagentRelationshipCache(limit: 2)
        let first = task(childID, parent: parentID)
        let second = task("CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC", parent: parentID)
        let third = task("DDDDDDDD-DDDD-4DDD-8DDD-DDDDDDDDDDDD", parent: parentID)
        cache.record([first, second], preserving: [])
        cache.record([third], preserving: [first.identity])
        XCTAssertEqual(cache.identities, [first.identity, third.identity])
        XCTAssertNil(cache.parent(for: second.identity))
        cache.record([task(childID, parent: third.id)], preserving: [first.identity])
        XCTAssertEqual(cache.parent(for: first.identity), TaskIdentity(source: "codex", id: parentID))
        let otherSource = task(first.id, source: "claude-code", parent: parentID)
        XCTAssertNil(cache.parent(for: otherSource.identity))
    }

    func testMetadataArrivingAfterHookRemovesOnlyChildHistoryAndProgress() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("codex-family-history-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let sqlite = SQLiteStore(databaseURL: directory.appendingPathComponent("tasks.sqlite"))
        try await sqlite.open()
        let sameIDOtherSource = task(childID, source: "claude-code")
        let unrelated = task("unrelated", source: "hermes")
        try await sqlite.insertOrReplace(tasks: [sameIDOtherSource, unrelated])
        let store = TaskStore.maintenanceTestStore(sqliteStore: sqlite, tasks: [])
        await store.applyLocalSnapshot(source: "codex", [task(childID)])
        for identity in [task(childID).identity, sameIDOtherSource.identity, unrelated.identity] {
            try await sqlite.insertProgressEvent(source: identity.source, taskId: identity.id,
                                                 type: "running", message: "Synthetic event")
        }
        _ = await store.refreshStoredTaskHistory()
        XCTAssertEqual(store.storedTaskHistoryTotalCount, 3)
        let parent = task(parentID)
        await store.applyCodexSessionObservations([
            .init(task: parent, turnID: "parent-turn"),
            .init(task: task(childID, parent: parentID), turnID: "child-turn")
        ])
        let retained = Set([parent.identity, sameIDOtherSource.identity, unrelated.identity])
        let history = try await sqlite.loadTaskHistory(limit: 200)
        XCTAssertEqual(Set(history.tasks.map(\.identity)), retained)
        XCTAssertEqual(Set(store.storedTaskHistory.map(\.identity)), retained)
        let counts = try await sqlite.storedRecordCounts()
        XCTAssertEqual(counts, .init(tasks: 3, progressEvents: 2))
        let activity = try await sqlite.dailyActivity(dayStart: date.addingTimeInterval(-1),
                                                      dayEnd: date.addingTimeInterval(86_400))
        XCTAssertEqual(activity.sessionCount, 3)
        XCTAssertEqual(store.tasks.first { $0.id == childID }?.parentIdentity, parent.identity)
        _ = await store.shutdown()
    }

    func testChildInsertionNeverPersistsAndCleanupRollsBackWithFailedRootWrite() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("codex-family-atomic-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let sqlite = SQLiteStore(databaseURL: directory.appendingPathComponent("tasks.sqlite"))
        try await sqlite.open()
        let child = task(childID, parent: parentID)
        try await sqlite.insertOrReplace(task: child)
        var counts = try await sqlite.storedRecordCounts()
        XCTAssertEqual(counts, .init(tasks: 0, progressEvents: 0))
        try await sqlite.insertOrReplace(task: task(childID))
        try await sqlite.insertProgressEvent(source: "codex", taskId: childID,
                                             type: "running", message: "Synthetic event")
        do {
            try await sqlite.insertOrReplace(tasks: [task("")], excluding: [child.identity])
            XCTFail("An invalid root must roll back child cleanup too")
        } catch {}
        counts = try await sqlite.storedRecordCounts()
        XCTAssertEqual(counts, .init(tasks: 1, progressEvents: 1))
        try await sqlite.insertOrReplace(task: child)
        counts = try await sqlite.storedRecordCounts()
        XCTAssertEqual(counts, .init(tasks: 0, progressEvents: 0))
    }

    func testOlderQueuedCodexSnapshotCannotRestoreChildAfterNewerCleanup() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("codex-family-revision-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let sqlite = SQLiteStore(databaseURL: directory.appendingPathComponent("tasks.sqlite"))
        try await sqlite.open()
        let unclassified = task(childID)
        let parent = task(parentID)
        let unrelated = task(childID, source: "claude-code")
        try await sqlite.insertOrReplace(task: unrelated)
        try await sqlite.insertOrReplace(tasks: [unclassified], codexSnapshotRevision: 1)
        try await sqlite.insertProgressEvent(source: "codex", taskId: childID,
                                             type: "running", message: "Synthetic event")
        // Model actor delivery order explicitly: revision 2 was captured while
        // this ID looked like a root, but reaches persistence after revision 3.
        try await sqlite.insertOrReplace(tasks: [parent], excluding: [unclassified.identity],
                                         codexSnapshotRevision: 3)
        try await sqlite.insertOrReplace(tasks: [unclassified], codexSnapshotRevision: 2)
        try await sqlite.insertOrReplace(tasks: [unclassified], codexSnapshotRevision: 3)
        let page = try await sqlite.loadTaskHistory(limit: 200)
        XCTAssertEqual(Set(page.tasks.map(\.identity)), [parent.identity, unrelated.identity])
        let counts = try await sqlite.storedRecordCounts()
        XCTAssertEqual(counts, .init(tasks: 2, progressEvents: 0))
        do {
            try await sqlite.insertOrReplace(tasks: [task("")], codexSnapshotRevision: 4)
            XCTFail("An invalid publication must fail")
        } catch {}
        let next = task(parentID, status: .completed, offset: 1)
        try await sqlite.insertOrReplace(tasks: [next], codexSnapshotRevision: 4)
        let updated = try await sqlite.loadTaskHistory(limit: 200)
        XCTAssertEqual(updated.tasks.first { $0.identity == parent.identity }?.status, .completed,
                       "A failed transaction must not advance the source revision")
    }

    func testChildrenCannotExpandOrCrowdOutDesktopQuestionSubscriptions() {
        let root = task(parentID)
        let children = (0..<20).map { index in
            task(UUID().uuidString, offset: Double(index + 1), parent: parentID)
        }
        XCTAssertEqual(CodexDesktopQuestionService.trackedSessionIDs(in: children + [root]), [parentID])
        XCTAssertTrue(CodexDesktopQuestionService.trackedSessionIDs(in: children).isEmpty)
    }

    func testQueuedTerminalRootSurvivesRemovalFromNewerSnapshotAndChildCleanup() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("codex-history-order-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let sqlite = SQLiteStore(databaseURL: directory.appendingPathComponent("tasks.sqlite"))
        try await sqlite.open()
        let gate = HistoryWriteGate(pausing: 2)
        let store = TaskStore.maintenanceTestStore(sqliteStore: sqlite, tasks: [],
                                                  beforeCodexHistoryWrite: gate.beforeWrite)
        let root = task(parentID)
        let unclassifiedChild = task(childID)
        await store.applyLocalSnapshot(source: "codex", [root, unclassifiedChild])
        try await sqlite.insertProgressEvent(source: "codex", taskId: childID,
                                             type: "running", message: "Synthetic event")
        let terminal = Task { @MainActor in
            await store.applyLocalSnapshot(source: "codex", [task(parentID, status: .completed, offset: 1), unclassifiedChild])
        }
        for _ in 0..<200 where !gate.isPaused { await Task.yield() }
        XCTAssertTrue(gate.isPaused)
        let replacementID = "CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC"
        let removal = Task { @MainActor in
            await store.applyLocalSnapshot(source: "codex", [task(replacementID, offset: 2),
                                                               task(childID, offset: 2, parent: parentID)])
        }
        for _ in 0..<200 where !store.tasks.contains(where: { $0.id == replacementID }) { await Task.yield() }
        XCTAssertFalse(store.tasks.contains { $0.id == parentID })
        XCTAssertEqual(gate.revisions, [1, 2], "Newer writes must wait before reaching storage")
        gate.release()
        await terminal.value
        await removal.value
        XCTAssertEqual(gate.revisions, [1, 2, 3])
        let history = try await sqlite.loadTaskHistory(limit: 200)
        XCTAssertEqual(history.tasks.first { $0.id == parentID }?.status, .completed,
                       "A terminal root must be committed before a newer snapshot drops it")
        XCTAssertEqual(Set(history.tasks.map(\.id)), [parentID, replacementID])
        let counts = try await sqlite.storedRecordCounts()
        XCTAssertEqual(counts, .init(tasks: 2, progressEvents: 0))
        _ = await store.shutdown()
    }

    func testFailedQueuedWriteDoesNotBlockReversionToLastCommittedRows() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("codex-history-failure-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let sqlite = SQLiteStore(databaseURL: directory.appendingPathComponent("tasks.sqlite"))
        try await sqlite.open()
        let gate = HistoryWriteGate(pausing: 2)
        let store = TaskStore.maintenanceTestStore(sqliteStore: sqlite, tasks: [],
                                                  beforeCodexHistoryWrite: gate.beforeWrite)
        await store.applyLocalSnapshot(source: "codex", [task(parentID)])
        var invalid = task(parentID, status: .completed, offset: 1)
        invalid.title = String(repeating: "x", count: SQLiteStore.maximumStoredTitleBytes + 1)
        let invalidTask = invalid
        let failing = Task { @MainActor in
            await store.applyLocalSnapshot(source: "codex", [invalidTask])
        }
        for _ in 0..<200 where !gate.isPaused { await Task.yield() }
        XCTAssertTrue(gate.isPaused)
        let reversion = Task { @MainActor in
            await store.applyLocalSnapshot(source: "codex", [task(parentID, offset: 2)])
        }
        for _ in 0..<200 where store.tasks.first?.status != .running { await Task.yield() }
        gate.release()
        await failing.value
        await reversion.value
        XCTAssertEqual(gate.revisions, [1, 2, 3], "A prior failure must release the next publication")
        let history = try await sqlite.loadTaskHistory(limit: 200)
        XCTAssertEqual(history.tasks.first?.status, .running)
        XCTAssertEqual(history.tasks.first?.updatedAt, date.addingTimeInterval(2),
                       "Matching committed rows must still be queued while an intervening write is pending")
        // Once the latest write settles, the tail no longer forces duplicate writes.
        await store.applyLocalSnapshot(source: "codex", [task(parentID, offset: 3)])
        XCTAssertEqual(gate.revisions, [1, 2, 3])
        _ = await store.shutdown()
    }

    func testClearHistoryFollowsPendingCodexWriteWithoutResurrectingRows() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("codex-history-clear-order-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let sqlite = SQLiteStore(databaseURL: directory.appendingPathComponent("tasks.sqlite"))
        try await sqlite.open()
        let gate = HistoryWriteGate(pausing: 1)
        let store = TaskStore.maintenanceTestStore(sqliteStore: sqlite, tasks: [],
                                                  beforeCodexHistoryWrite: gate.beforeWrite)
        let pending = Task { @MainActor in
            await store.applyLocalSnapshot(source: "codex", [task(parentID)])
        }
        for _ in 0..<200 where !gate.isPaused { await Task.yield() }
        XCTAssertTrue(gate.isPaused)
        var clearStarted = false
        let clearing = Task { @MainActor in
            clearStarted = true
            return await store.clearStoredTaskHistory()
        }
        for _ in 0..<200 where !clearStarted { await Task.yield() }
        XCTAssertTrue(clearStarted)
        gate.release()
        await pending.value
        let cleared = await clearing.value
        XCTAssertTrue(cleared)
        XCTAssertEqual(gate.revisions, [1, 2])
        let counts = try await sqlite.storedRecordCounts()
        XCTAssertEqual(counts, .init(tasks: 0, progressEvents: 0))
        XCTAssertEqual(store.tasks.map(\.id), [parentID])
        _ = await store.shutdown()
    }

    func testShutdownWaitsForBlockedHistoryTailAndRejectsLaterPublications() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("codex-history-shutdown-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let sqlite = SQLiteStore(databaseURL: directory.appendingPathComponent("tasks.sqlite"))
        try await sqlite.open()
        let gate = HistoryWriteGate(pausing: 1)
        let store = TaskStore.maintenanceTestStore(sqliteStore: sqlite, tasks: [],
                                                  beforeCodexHistoryWrite: gate.beforeWrite)
        let firstWrite = Task { @MainActor in
            await store.applyLocalSnapshot(source: "codex", [task(parentID)])
        }
        for _ in 0..<200 where !gate.isPaused { await Task.yield() }
        XCTAssertTrue(gate.isPaused)
        let terminalWrite = Task { @MainActor in
            await store.applyLocalSnapshot(source: "codex", [task(parentID, status: .completed, offset: 1)])
        }
        for _ in 0..<200 where store.tasks.first?.status != .completed { await Task.yield() }
        XCTAssertEqual(store.tasks.first?.status, .completed)

        var shutdownReturned = false
        let shutdown = Task { @MainActor in
            let result = await store.shutdown()
            shutdownReturned = true
            return result
        }
        for _ in 0..<200 where !store.shutdownStartedForTesting { await Task.yield() }
        XCTAssertTrue(store.shutdownStartedForTesting)
        // Give the inert shutdown operation an opportunity to reach its join.
        // Only the explicitly blocked history chain can keep it outstanding.
        for _ in 0..<20 { await Task.yield() }
        XCTAssertFalse(shutdownReturned, "Quit must wait for every already-enqueued Codex write")
        let tasksAtShutdown = store.tasks
        let later = task(childID, offset: 2)
        await store.applyLocalSnapshot(source: "codex", [later])
        await store.applyCodexSessionObservations([.init(task: later, turnID: "late-turn")])
        XCTAssertEqual(store.tasks, tasksAtShutdown, "No new snapshot may publish after shutdown starts")
        XCTAssertEqual(gate.revisions, [1])

        gate.release()
        await firstWrite.value
        await terminalWrite.value
        let result = await shutdown.value
        XCTAssertEqual(result, .completed)
        XCTAssertTrue(shutdownReturned)
        XCTAssertEqual(gate.revisions, [1, 2], "Late ingress must not append another history write")
        let history = try await sqlite.loadTaskHistory(limit: 200)
        XCTAssertEqual(history.tasks.map(\.id), [parentID])
        XCTAssertEqual(history.tasks.first?.status, .completed)
    }
}

@MainActor
private final class HistoryWriteGate {
    let pausedRevision: UInt64
    private(set) var revisions: [UInt64] = []
    private(set) var isPaused = false
    private var isReleased = false
    private var continuation: CheckedContinuation<Void, Never>?

    init(pausing revision: UInt64) { pausedRevision = revision }

    func beforeWrite(_ revision: UInt64) async {
        revisions.append(revision)
        guard revision == pausedRevision, !isReleased else { return }
        await withCheckedContinuation {
            continuation = $0
            isPaused = true
        }
    }

    func release() {
        isReleased = true
        continuation?.resume()
        continuation = nil
    }
}
