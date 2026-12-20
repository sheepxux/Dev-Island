import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class TaskStoreCodexRunningContinuityTests: XCTestCase {
    private let now = CodexRunningFixture.now

    func testRealSnapshotThroughProductionPollKeepsTwoHourTaskWithoutCompletionOrExtraFollow() async throws {
        let log = try CodexRunningLogFixture()
        defer { log.remove() }
        let monitor = CodexSessionLogMonitor(root: log.root)
        let store = TaskStore.codexSessionMonitorFixture()
        _ = await poll(store, monitor, at: now, initial: true)
        let original = store.tasks
        let native = try await CodexRunningServiceFixture.connected(coordinator: store.codexQuestions)
        defer { native.close() }
        store.attachCodexDesktopServiceForTesting(native.service)
        try await sendAndObserve(native.snapshot(), native)
        var transitions: [TaskTransition] = []
        store.onTaskTransition = { transitions.append($0) }
        let ages: [TimeInterval] = [31 * 60, 2 * 60 * 60]
        for age in ages {
            _ = await poll(store, monitor, at: now.addingTimeInterval(age))
            XCTAssertEqual(store.tasks, original)
        }
        XCTAssertTrue(transitions.isEmpty)
        XCTAssertTrue(store.codexQuestions.completionReminderCandidates.isEmpty)
        let traffic = try await native.peer.isReadable(milliseconds: 100)
        XCTAssertFalse(traffic, "Silence must not add follow/refresh traffic")
        _ = await store.shutdown()
    }

    func testProofWithdrawalRemovesOverAgeTaskSynchronouslyWithoutFalseTerminal() async throws {
        let log = try CodexRunningLogFixture()
        defer { log.remove() }
        let monitor = CodexSessionLogMonitor(root: log.root)
        let store = TaskStore.codexSessionMonitorFixture()
        grantProof(store)
        _ = await poll(store, monitor, at: now, initial: true)
        _ = await poll(store, monitor, at: now.addingTimeInterval(31 * 60))
        XCTAssertEqual(store.tasks.count, 1)
        var transitions: [TaskTransition] = []
        store.onTaskTransition = { transitions.append($0) }
        store.codexQuestions.invalidate(conversationID: CodexRunningFixture.rootID)
        XCTAssertTrue(store.tasks.isEmpty, "No filesystem event should be needed to withdraw stale running")
        XCTAssertTrue(transitions.isEmpty)
        _ = await store.shutdown()
    }

    func testCurrentProofIsRecheckedAfterPublicationAwaitForEveryLifecycleRevocation() async throws {
        for revocation in ["dirty", "disconnect", "scope", "sleep", "off", "shutdown"] {
            let log = try CodexRunningLogFixture()
            defer { log.remove() }
            let monitor = CodexSessionLogMonitor(root: log.root)
            let store = TaskStore.codexSessionMonitorFixture()
            grantProof(store)
            _ = await poll(store, monitor, at: now, initial: true)
            _ = await poll(store, monitor, at: now.addingTimeInterval(31 * 60))
            XCTAssertEqual(store.tasks.count, 1, revocation)
            let beforeShutdown = store.tasks
            var lateTransitions: [TaskStatus] = []
            if revocation == "shutdown" {
                // Existing shutdown freezes the last projection. Make the
                // suspended read different so rejection cannot pass by accident.
                try log.append(log.event("task_complete", at: 32 * 60))
                store.onTaskTransition = { lateTransitions.append($0.newStatus) }
            }
            let published = await store.pollCodexSessionMonitorForTesting(monitor, now: now.addingTimeInterval(32 * 60),
                restoringBefore: now.addingTimeInterval(-1), beforePublication: {
                    switch revocation {
                    case "dirty": store.codexQuestions.invalidate(conversationID: CodexRunningFixture.rootID)
                    case "disconnect": store.codexQuestions.disconnect()
                    case "scope": store.codexQuestions.setDesktopRunningScope([])
                    case "sleep": store.handleSystemWillSleep()
                    case "off": store.setCodexSessionMonitoringEnabled(false)
                    default: _ = await store.shutdown()
                    }
                })
            if revocation == "shutdown" {
                XCTAssertFalse(published)
                XCTAssertEqual(store.tasks, beforeShutdown, "The late terminal must not replace the projection frozen at shutdown")
                XCTAssertTrue(lateTransitions.isEmpty)
                XCTAssertFalse(store.ownsRuntimeResourcesForTesting)
            } else {
                XCTAssertTrue(store.tasks.isEmpty, "Late monitor publication cannot undo \(revocation)")
            }
            XCTAssertTrue(store.codexQuestions.desktopRunningProof.turns.isEmpty, revocation)
            _ = await store.shutdown()
        }
    }

    func testDirtyRefreshRunsThroughActualSetTasksAndSourceCandidateLoop() async throws {
        let log = try CodexRunningLogFixture()
        defer { log.remove() }
        let monitor = CodexSessionLogMonitor(root: log.root)
        let store = TaskStore.codexSessionMonitorFixture()
        _ = await poll(store, monitor, at: now, initial: true)
        let native = try await CodexRunningServiceFixture.connected(coordinator: store.codexQuestions)
        defer { native.close() }
        store.attachCodexDesktopServiceForTesting(native.service)
        try await sendAndObserve(native.snapshot(), native)
        _ = await poll(store, monitor, at: now.addingTimeInterval(31 * 60))
        XCTAssertEqual(store.tasks.count, 1)
        try await sendAndObserve(native.patch(base: 1, revision: 2), native)
        XCTAssertTrue(store.tasks.isEmpty)
        _ = await poll(store, monitor, at: now.addingTimeInterval(31 * 60 + 1))
        await fulfillment(of: [native.waits.expectation(nanoseconds: 350_000_000, count: 1)], timeout: 2)
        let prematureUnfollow = try await native.peer.isReadable(milliseconds: 50)
        XCTAssertFalse(prematureUnfollow)
        native.waits.release(nanoseconds: 350_000_000)
        try await native.expectFollow(true)
        try await sendAndObserve(native.snapshot(revision: 2), native)
        _ = await poll(store, monitor, at: now.addingTimeInterval(31 * 60 + 2))
        XCTAssertEqual(store.tasks.first?.status, .running)
        XCTAssertEqual(store.tasks.first?.updatedAt, now)
        _ = await store.shutdown()
    }

    func testEqualAndNewerHookStatusKeepsPriorityOverRetainedLog() async throws {
        for status in [TaskStatus.completed, .failed, .waiting] {
            for offset in [0.0, 1.0] {
                let log = try CodexRunningLogFixture()
                defer { log.remove() }
                let monitor = CodexSessionLogMonitor(root: log.root)
                let store = TaskStore.codexSessionMonitorFixture()
                grantProof(store)
                _ = await poll(store, monitor, at: now, initial: true)
                _ = await poll(store, monitor, at: now.addingTimeInterval(31 * 60))
                var hook = try XCTUnwrap(store.tasks.first)
                hook.status = status
                hook.updatedAt = now.addingTimeInterval(offset)
                await store.applyLocalSnapshot(source: "codex", [hook])
                _ = await poll(store, monitor, at: now.addingTimeInterval(32 * 60))
                XCTAssertEqual(store.tasks.first?.status, status, "\(status), timestamp offset \(offset)")
                XCTAssertEqual(store.tasks.first?.updatedAt, hook.updatedAt)
                _ = await store.shutdown()
            }
        }
    }

    func testSessionEndPreventsOldNativeTurnReturningButAllowsNewSourceTurn() async throws {
        let log = try CodexRunningLogFixture()
        defer { log.remove() }
        let monitor = CodexSessionLogMonitor(root: log.root)
        let store = TaskStore.codexSessionMonitorFixture(localHooksEnabled: true)
        grantProof(store)
        _ = await poll(store, monitor, at: now, initial: true)
        _ = await poll(store, monitor, at: now.addingTimeInterval(31 * 60))
        await store.ingestLocalAgentEvent(source: "codex", event: .init(sessionId: CodexRunningFixture.rootID, action: .sessionEnd))
        XCTAssertTrue(store.tasks.isEmpty)
        store.codexQuestions.apply(snapshot: CodexRunningFixture.snapshot(revision: 2))
        _ = await poll(store, monitor, at: now.addingTimeInterval(32 * 60))
        XCTAssertTrue(store.tasks.isEmpty)
        let newDate = Date.now.addingTimeInterval(2)
        try log.append(log.event("task_started", at: newDate.timeIntervalSince(now), turn: "turn-2"))
        _ = await poll(store, monitor, at: newDate)
        XCTAssertEqual(store.tasks.first?.status, .running)
        XCTAssertEqual(store.tasks.first?.updatedAt.timeIntervalSince1970 ?? 0, floor(newDate.timeIntervalSince1970), accuracy: 0.01)
        XCTAssertFalse(store.codexQuestions.isDesktopRunningTurnCurrent(CodexRunningFixture.key(turn: "turn-2")))
        _ = await poll(store, monitor, at: newDate.addingTimeInterval(31 * 60))
        XCTAssertTrue(store.tasks.isEmpty, "The turnless SessionEnd does not grant T2 the old native T1 proof")
        _ = await store.shutdown()
    }

    func testPendingApprovalWinsThenCancellationReleasesTerminalWithoutNewFileRead() async throws {
        let sourceNow = Date(timeIntervalSince1970: floor(Date.now.timeIntervalSince1970) - 31 * 60)
        let log = try CodexRunningLogFixture(now: sourceNow)
        defer { log.remove() }
        let monitor = CodexSessionLogMonitor(root: log.root)
        let store = TaskStore.codexSessionMonitorFixture()
        grantProof(store)
        _ = await poll(store, monitor, at: sourceNow, initial: true, restoring: sourceNow.addingTimeInterval(-1))
        _ = await poll(store, monitor, at: .now, restoring: sourceNow.addingTimeInterval(-1))
        let waiting = expectation(description: "Real pending approval overlays retained task")
        store.onTaskTransition = { if $0.newStatus == .waiting { waiting.fulfill() } }
        let request = AgentActionRequest(source: "codex", sessionId: CodexRunningFixture.rootID,
            kind: .permission, title: "Synthetic decision", message: "Synthetic request", timeout: 5)
        let decision = Task { await store.awaitActionDecision(for: request) }
        await fulfillment(of: [waiting], timeout: 2)
        store.onTaskTransition = nil
        let terminalDate = Date(timeIntervalSince1970: floor(Date.now.timeIntervalSince1970) + 2)
        try log.append(log.event("task_complete", at: terminalDate.timeIntervalSince(sourceNow)))
        _ = await poll(store, monitor, at: terminalDate, restoring: sourceNow.addingTimeInterval(-1))
        XCTAssertEqual(store.tasks.first?.status, .waiting)
        store.cancelActionRequests(for: request.taskIdentity)
        let result = await decision.value
        XCTAssertNil(result)
        XCTAssertEqual(store.tasks.first?.status, .completed)
        store.codexQuestions.apply(snapshot: CodexRunningFixture.snapshot(revision: 2))
        XCTAssertEqual(store.tasks.first?.status, .completed)
        XCTAssertFalse(store.codexQuestions.isDesktopRunningTurnCurrent(CodexRunningFixture.key()))
        _ = await store.shutdown()
    }

    func testTerminalTransitionRetiresSameTurnBeforeLateNativeSnapshot() async throws {
        let log = try CodexRunningLogFixture()
        defer { log.remove() }
        let monitor = CodexSessionLogMonitor(root: log.root)
        let store = TaskStore.codexSessionMonitorFixture()
        grantProof(store)
        _ = await poll(store, monitor, at: now, initial: true)
        _ = await poll(store, monitor, at: now.addingTimeInterval(31 * 60))
        var statuses: [TaskStatus] = []
        store.onTaskTransition = { statuses.append($0.newStatus) }
        try log.append(log.event("task_complete", at: 31 * 60 + 1))
        _ = await poll(store, monitor, at: now.addingTimeInterval(31 * 60 + 2))
        XCTAssertEqual(statuses, [.completed], "Revocation must not remove the running baseline before its real completion")
        store.codexQuestions.apply(snapshot: CodexRunningFixture.snapshot(revision: 2))
        XCTAssertTrue(store.codexQuestions.desktopRunningProof.turns.isEmpty)
        XCTAssertEqual(store.tasks.first?.status, .completed)
        _ = await store.shutdown()
    }

    func testProofRevisionChangeDoesNotDiscardUnrelatedOnceOnlyFinalBody() async throws {
        let sourceNow = Date(timeIntervalSince1970: floor(Date.now.timeIntervalSince1970) - 1_860)
        let log = try CodexRunningLogFixture(now: sourceNow)
        defer { log.remove() }
        let monitor = CodexSessionLogMonitor(root: log.root, completionRecapsEnabledSince: sourceNow)
        let store = TaskStore.codexSessionMonitorFixture()
        grantProof(store)
        _ = await poll(store, monitor, at: sourceNow, initial: true, restoring: sourceNow.addingTimeInterval(-1))
        let otherFile = log.file.deletingLastPathComponent().appendingPathComponent("rollout-final.jsonl")
        var bytes = try log.line("session_meta", ["id": CodexRunningFixture.secondID, "source": "cli"], at: 1_800)
        bytes += try log.event("task_started", at: 1_800, turn: "other-turn")
        try bytes.write(to: otherFile)
        _ = await poll(store, monitor, at: sourceNow.addingTimeInterval(1_810), restoring: sourceNow.addingTimeInterval(-1))
        bytes += try log.event("task_complete", at: 1_860, turn: "other-turn", extra: ["last_agent_message": "ONCE_ONLY_SYNTHETIC_FINAL"])
        try bytes.write(to: otherFile)
        _ = await store.pollCodexSessionMonitorForTesting(monitor, now: sourceNow.addingTimeInterval(1_861),
            restoringBefore: sourceNow.addingTimeInterval(-1), beforePublication: {
                store.codexQuestions.invalidate(conversationID: CodexRunningFixture.rootID)
            })
        let otherIdentity = TaskIdentity(source: "codex", id: CodexRunningFixture.secondID)
        XCTAssertEqual(store.tasks.first(where: { $0.identity == otherIdentity })?.status, .completed)
        XCTAssertFalse(store.tasks.contains { $0.id == CodexRunningFixture.rootID })
        XCTAssertEqual(store.codexCompletionRecaps[otherIdentity]?.markdown, "ONCE_ONLY_SYNTHETIC_FINAL")
        let serialized = String(decoding: try JSONEncoder().encode(store.tasks), as: UTF8.self)
        XCTAssertFalse(serialized.contains("ONCE_ONLY_SYNTHETIC_FINAL"))
        store.refreshCodexCompletionRecaps(now: sourceNow.addingTimeInterval(2_161))
        XCTAssertTrue(store.codexCompletionRecaps.isEmpty)
        _ = await poll(store, monitor, at: sourceNow.addingTimeInterval(2_162), restoring: sourceNow.addingTimeInterval(-1))
        XCTAssertTrue(store.codexCompletionRecaps.isEmpty, "Transferred body must not replay on an unchanged file")
        _ = await store.shutdown()
    }

    func testContinuitySurvivesDisabledContentAndReminderPreferences() async throws {
        let log = try CodexRunningLogFixture()
        defer { log.remove() }
        let monitor = CodexSessionLogMonitor(root: log.root, taskChecklistsEnabled: false)
        let store = TaskStore.codexSessionMonitorFixture(completionRecapsEnabled: false, taskChecklistsEnabled: false)
        store.codexQuestions.setCompletionReminderTrackingEnabled(false)
        grantProof(store)
        _ = await poll(store, monitor, at: now, initial: true)
        _ = await poll(store, monitor, at: now.addingTimeInterval(2 * 60 * 60))
        XCTAssertEqual(store.tasks.first?.status, .running)
        XCTAssertEqual(store.tasks.first?.updatedAt, now)
        XCTAssertTrue(store.codexCompletionRecaps.isEmpty)
        XCTAssertTrue(store.codexTaskChecklists.isEmpty)
        XCTAssertTrue(store.codexQuestions.completionReminderCandidates.isEmpty)
        _ = await store.shutdown()
    }

    func testNativeNewTurnCanLeadOldTerminalLogWithoutBeingRetired() async throws {
        let log = try CodexRunningLogFixture()
        defer { log.remove() }
        try log.append(log.event("task_complete", at: 1))
        let monitor = CodexSessionLogMonitor(root: log.root)
        let store = TaskStore.codexSessionMonitorFixture()
        grantProof(store, turn: "turn-2")
        _ = await poll(store, monitor, at: now.addingTimeInterval(1), initial: true)
        XCTAssertEqual(store.tasks.first?.status, .completed)
        XCTAssertTrue(store.codexQuestions.isDesktopRunningTurnCurrent(CodexRunningFixture.key(turn: "turn-2")),
                      "Old terminal T1 cannot retire native T2 before its log arrives")
        try log.append(log.event("task_started", at: 2, turn: "turn-2"))
        _ = await poll(store, monitor, at: now.addingTimeInterval(2))
        _ = await poll(store, monitor, at: now.addingTimeInterval(31 * 60 + 2))
        XCTAssertEqual(store.tasks.first?.status, .running)
        XCTAssertEqual(store.tasks.first?.updatedAt, now.addingTimeInterval(2))
        _ = await store.shutdown()
    }

    func testNeutralWithdrawalCannotFallBackToOlderHookCompletion() async throws {
        let log = try CodexRunningLogFixture()
        defer { log.remove() }
        try log.append(log.event("task_started", at: 1, turn: "turn-2"))
        let monitor = CodexSessionLogMonitor(root: log.root)
        let store = TaskStore.codexSessionMonitorFixture()
        let oldHook = AgentTask(id: CodexRunningFixture.rootID, source: "codex", title: "Old completion", status: .completed,
            createdAt: now.addingTimeInterval(-10), updatedAt: now, taskURL: "")
        await store.applyLocalSnapshot(source: "codex", [oldHook])
        grantProof(store, turn: "turn-2")
        _ = await poll(store, monitor, at: now.addingTimeInterval(1), initial: true)
        _ = await poll(store, monitor, at: now.addingTimeInterval(31 * 60 + 1))
        XCTAssertEqual(store.tasks.first?.status, .running)
        var transitions: [TaskStatus] = []
        store.onTaskTransition = { transitions.append($0.newStatus) }
        store.codexQuestions.invalidate(conversationID: CodexRunningFixture.rootID)
        XCTAssertTrue(store.tasks.isEmpty, "Removing T2 evidence cannot promote old Hook completion into the current state")
        XCTAssertTrue(transitions.isEmpty)
        _ = await poll(store, monitor, at: now.addingTimeInterval(32 * 60))
        XCTAssertTrue(store.tasks.isEmpty)
        var newHook = oldHook
        newHook.updatedAt = now.addingTimeInterval(33 * 60)
        await store.applyLocalSnapshot(source: "codex", [newHook])
        XCTAssertEqual(store.tasks.first?.status, .completed, "A truly newer explicit Hook retains ordinary authority")
        _ = await store.shutdown()
    }

    func testFileWatchingFailureWithdrawsExtendedTaskUntilActualHealthyPoll() async throws {
        let log = try CodexRunningLogFixture()
        defer { log.remove() }
        let monitor = CodexSessionLogMonitor(root: log.root)
        let store = TaskStore.codexSessionMonitorFixture()
        grantProof(store)
        _ = await poll(store, monitor, at: now, initial: true)
        _ = await poll(store, monitor, at: now.addingTimeInterval(31 * 60))
        XCTAssertEqual(store.tasks.count, 1)
        var statuses: [TaskStatus] = []
        store.onTaskTransition = { statuses.append($0.newStatus) }
        store.setCodexContinuityFileWatchingForTesting(false)
        XCTAssertTrue(store.tasks.isEmpty, "Unavailable file notifications cannot keep an over-age row forever")
        XCTAssertTrue(statuses.isEmpty)
        _ = await poll(store, monitor, at: now.addingTimeInterval(32 * 60))
        XCTAssertTrue(store.tasks.isEmpty)
        store.setCodexContinuityFileWatchingForTesting(true)
        XCTAssertTrue(store.tasks.isEmpty, "Watcher recovery alone is not a new source observation")
        _ = await poll(store, monitor, at: now.addingTimeInterval(33 * 60))
        XCTAssertEqual(store.tasks.first?.status, .running)
        XCTAssertEqual(store.tasks.first?.updatedAt, now)
        _ = await store.shutdown()
    }

    func testNeutralWithdrawalCannotFallBackToOlderDuplicateLogCompletion() async throws {
        let log = try CodexRunningLogFixture()
        defer { log.remove() }
        try log.append(log.event("task_complete", at: 1))
        let newerFile = log.file.deletingLastPathComponent().appendingPathComponent("rollout-new-turn.jsonl")
        var newer = try log.line("session_meta", ["id": CodexRunningFixture.rootID, "source": "cli"], at: 0)
        newer += try log.event("task_started", at: 2, turn: "turn-2")
        try newer.write(to: newerFile)
        let monitor = CodexSessionLogMonitor(root: log.root)
        let store = TaskStore.codexSessionMonitorFixture()
        grantProof(store, turn: "turn-2")
        _ = await poll(store, monitor, at: now.addingTimeInterval(2), initial: true)
        _ = await poll(store, monitor, at: now.addingTimeInterval(31 * 60 + 2))
        XCTAssertEqual(store.tasks.first?.status, .running)
        var statuses: [TaskStatus] = []
        store.onTaskTransition = { statuses.append($0.newStatus) }
        store.codexQuestions.invalidate(conversationID: CodexRunningFixture.rootID)
        XCTAssertTrue(store.tasks.isEmpty)
        _ = await poll(store, monitor, at: now.addingTimeInterval(32 * 60))
        XCTAssertTrue(store.tasks.isEmpty, "An older completed rollout cannot become current when newer running evidence is withdrawn")
        XCTAssertTrue(statuses.isEmpty)
        _ = await store.shutdown()
    }

    private func grantProof(_ store: TaskStore, turn: String = "turn-1") {
        store.codexQuestions.bind(epoch: CodexRunningFixture.epoch)
        store.codexQuestions.setDesktopConnectionState(.connected)
        store.codexQuestions.setDesktopRunningScope([CodexRunningFixture.rootID])
        store.codexQuestions.apply(snapshot: CodexRunningFixture.snapshot(turn: turn))
    }

    private func poll(_ store: TaskStore, _ monitor: CodexSessionLogMonitor, at date: Date,
                      initial: Bool = false, restoring: Date? = nil) async -> Bool {
        await store.pollCodexSessionMonitorForTesting(monitor, now: date, isInitialSnapshot: initial,
            restoringBefore: restoring ?? now.addingTimeInterval(-1))
    }

    /// Preserve TaskStore's production callback while waiting for socket delivery.
    private func sendAndObserve(_ message: CodexIPCValue, _ fixture: CodexRunningServiceFixture) async throws {
        let changed = expectation(description: "Production running authority callback")
        let production = fixture.coordinator.onDesktopRunningProofChange
        fixture.coordinator.onDesktopRunningProofChange = {
            fixture.coordinator.onDesktopRunningProofChange = production
            production?()
            changed.fulfill()
        }
        try await fixture.peer.send(message)
        await fulfillment(of: [changed], timeout: 2)
        fixture.coordinator.onDesktopRunningProofChange = production
    }
}
