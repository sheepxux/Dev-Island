import Foundation
import XCTest
@testable import IslandCore

/// The model and output speed the parser reads reach the rows through the
/// store, and leave with the monitoring.
@MainActor
final class CodexSessionRowDetailsStoreTests: XCTestCase {
    func testTheModelAndSpeedReachTheRowsAndLeaveWithMonitoring() async {
        let store = TaskStore.mock(tasks: [])
        let date = Date.now.addingTimeInterval(-1)
        let task = AgentTask(id: "row-details", source: "codex", title: "Workspace",
            status: .running, createdAt: date.addingTimeInterval(-10), updatedAt: date, taskURL: "")
        let model = AgentModelLabel(model: "gpt-6.2-astra", effort: "high")
        let speed = AgentOutputSpeed(outputTokens: 400, seconds: 10)
        await store.applyCodexSessionObservations([
            CodexSessionObservation(task: task, turnID: "one", model: model, outputSpeed: speed),
        ])
        XCTAssertEqual(store.codexSessionModels[task.identity], model)
        XCTAssertEqual(store.codexSessionOutputSpeeds[task.identity], speed)

        store.setCodexSessionMonitoringEnabled(false)
        XCTAssertTrue(store.codexSessionModels.isEmpty)
        XCTAssertTrue(store.codexSessionOutputSpeeds.isEmpty)
        _ = await store.shutdown()
    }
}
