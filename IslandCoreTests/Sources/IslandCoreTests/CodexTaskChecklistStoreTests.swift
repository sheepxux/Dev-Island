import Foundation
import XCTest
@testable import IslandCore

@MainActor
final class CodexTaskChecklistStoreTests: XCTestCase {
    private func observation(at date: Date, turn: String = "one", status: TaskStatus = .running,
                             includesChecklist: Bool = true) -> CodexSessionObservation {
        let task = AgentTask(id: "checklist-session", source: "codex", title: "Workspace",
            status: status, createdAt: date.addingTimeInterval(-10), updatedAt: date, taskURL: "")
        let steps = [CodexTaskChecklist.Step(text: "PRIVATE_CHECKLIST_STEP", status: .inProgress)!]
        return CodexSessionObservation(task: task, turnID: turn,
            taskChecklist: includesChecklist ? CodexTaskChecklist(taskIdentity: task.identity,
                turnID: turn, steps: steps, updatedAt: date) : nil)
    }

    func testCurrentStepsSurviveUnchangedSnapshotButMissingSnapshotRetiresThem() async {
        let store = TaskStore.mock(tasks: [])
        let sample = observation(at: .now.addingTimeInterval(-1))
        await store.applyCodexSessionObservations([sample])
        XCTAssertEqual(store.codexTaskChecklists[sample.task.identity]?.steps.count, 1)
        await store.applyCodexSessionObservations([sample])
        XCTAssertEqual(store.codexTaskChecklists.count, 1)
        await store.applyCodexSessionObservations([
            observation(at: sample.task.updatedAt, includesChecklist: false)])
        XCTAssertTrue(store.codexTaskChecklists.isEmpty, "An unread tail must not retain old progress")
        await store.applyCodexSessionObservations([sample])
        XCTAssertEqual(store.codexTaskChecklists.count, 1)
        await store.applyCodexSessionObservations([])
        XCTAssertTrue(store.codexTaskChecklists.isEmpty)
        _ = await store.shutdown()
    }

    func testNextTurnFailureAndMonitoringDisableClearSteps() async {
        let store = TaskStore.mock(tasks: [])
        await store.applyCodexSessionObservations([observation(at: .now.addingTimeInterval(-2))])
        await store.applyCodexSessionObservations([
            observation(at: .now.addingTimeInterval(-1), turn: "two", includesChecklist: false)])
        XCTAssertTrue(store.codexTaskChecklists.isEmpty)
        await store.applyCodexSessionObservations([observation(at: .now, turn: "two", status: .failed)])
        XCTAssertTrue(store.codexTaskChecklists.isEmpty)
        await store.applyCodexSessionObservations([observation(at: .now, turn: "three")])
        XCTAssertEqual(store.codexTaskChecklists.count, 1)
        store.setCodexSessionMonitoringEnabled(false)
        XCTAssertTrue(store.codexTaskChecklists.isEmpty)
        _ = await store.shutdown()
    }

    func testDisablePreventsRetentionAndShutdownClearsTheContainer() async {
        let store = TaskStore.mock(tasks: [])
        let sample = observation(at: .now.addingTimeInterval(-1))
        await store.applyCodexSessionObservations([sample])
        store.setCodexTaskChecklistsEnabled(false)
        XCTAssertTrue(store.codexTaskChecklists.isEmpty)
        await store.applyCodexSessionObservations([sample])
        XCTAssertTrue(store.codexTaskChecklists.isEmpty)
        store.setCodexTaskChecklistsEnabled(true)
        await store.applyCodexSessionObservations([sample])
        XCTAssertEqual(store.codexTaskChecklists.count, 1)
        _ = await store.shutdown()
        XCTAssertTrue(store.codexTaskChecklists.isEmpty)
    }

    func testEndedTurnExpiresWithoutChangingStepStatusesOrSerializingText() async throws {
        let store = TaskStore.mock(tasks: [])
        let date = Date.now.addingTimeInterval(-1)
        let sample = observation(at: date, status: .completed)
        var transitions: [AgentTask] = []
        store.onTaskTransition = { transitions.append($0.task) }
        await store.applyCodexSessionObservations([sample])
        XCTAssertEqual(store.codexTaskChecklists[sample.task.identity]?.steps.first?.status, .inProgress)
        let encoded = try JSONEncoder().encode(transitions)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("PRIVATE_CHECKLIST_STEP"))
        store.refreshCodexTaskChecklists(now: date.addingTimeInterval(301))
        XCTAssertTrue(store.codexTaskChecklists.isEmpty)
        _ = await store.shutdown()
    }

    func testUnboundChecklistCannotAppearOnAnotherTurn() async {
        let store = TaskStore.mock(tasks: [])
        let sample = observation(at: .now.addingTimeInterval(-1))
        await store.applyCodexSessionObservations([CodexSessionObservation(task: sample.task,
            turnID: "new-turn", taskChecklist: sample.taskChecklist)])
        XCTAssertTrue(store.codexTaskChecklists.isEmpty)
        _ = await store.shutdown()
    }

    func testPromptHookBeforeRolloutPreventsOldChecklistReplay() async {
        let store = TaskStore.mock(tasks: [])
        let sample = observation(at: .now.addingTimeInterval(-10), status: .completed)
        await store.applyCodexSessionObservations([sample])
        XCTAssertEqual(store.codexTaskChecklists.count, 1)
        await store.ingestLocalAgentEvent(source: "codex",
            event: LocalAgentEvent(sessionId: sample.task.id, action: .running))
        XCTAssertTrue(store.codexTaskChecklists.isEmpty)
        await store.applyCodexSessionObservations([sample])
        XCTAssertTrue(store.codexTaskChecklists.isEmpty, "Old rollout cannot restore previous progress")
        var refreshedTask = sample.task
        refreshedTask.status = .running
        refreshedTask.updatedAt = .now
        await store.applyCodexSessionObservations([CodexSessionObservation(task: refreshedTask,
            turnID: "one", taskChecklist: sample.taskChecklist)])
        XCTAssertTrue(store.codexTaskChecklists.isEmpty, "Unrelated newer activity cannot refresh old steps")
        store.setCodexTaskChecklistsEnabled(false)
        store.setCodexTaskChecklistsEnabled(true)
        await store.applyCodexSessionObservations([sample])
        XCTAssertTrue(store.codexTaskChecklists.isEmpty, "Changing the display preference cannot erase the turn fence")
        await store.applyCodexSessionObservations([observation(at: .now, turn: "two")])
        XCTAssertEqual(store.codexTaskChecklists.count, 1)
        _ = await store.shutdown()
    }

    func testPermissionWaitingHookDoesNotDiscardCurrentChecklist() async {
        let store = TaskStore.mock(tasks: [])
        let sample = observation(at: .now.addingTimeInterval(-1))
        await store.applyCodexSessionObservations([sample])
        await store.ingestLocalAgentEvent(source: "codex", event: LocalAgentEvent(sessionId: sample.task.id,
            action: .waiting(phase: "Needs approval", message: "Synthetic")))
        XCTAssertEqual(store.codexTaskChecklists.count, 1)
        _ = await store.shutdown()
    }
}
