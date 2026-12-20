import Foundation
import XCTest
@testable import IslandCore

final class CodexTaskChecklistMonitorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_791_158_400)

    private func line(_ type: String, _ payload: [String: Any], at offset: TimeInterval) throws -> Data {
        var bytes = try JSONSerialization.data(withJSONObject: ["type": type,
            "timestamp": ISO8601DateFormatter().string(from: now.addingTimeInterval(offset)), "payload": payload])
        bytes.append(10)
        return bytes
    }

    private func fixture() throws -> (URL, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("CodexChecklist-\(UUID())")
        let folder = root.appendingPathComponent("2026/10/05")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("rollout-checklist.jsonl")
        var bytes = try line("session_meta", ["id": "session-1", "source": "cli"], at: 0)
        bytes += try line("event_msg", ["type": "task_started", "turn_id": "turn-1"], at: 1)
        bytes += try line("response_item", ["type": "function_call", "name": "update_plan", "call_id": "call-1",
            "arguments": "{\"plan\":[{\"step\":\"Read-only fixture\",\"status\":\"in_progress\"}]}"], at: 2)
        bytes += try line("response_item", ["type": "function_call_output", "call_id": "call-1", "output": "Plan updated"], at: 3)
        try bytes.write(to: file)
        return (root, file)
    }

    private func append(_ bytes: Data, to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: bytes)
    }

    func testIncompleteTailWithholdsThenRestoresOnlyAuthoritativeCurrentPlan() async throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let monitor = CodexSessionLogMonitor(root: root)
        let first = await monitor.poll(now: now.addingTimeInterval(4))
        XCTAssertEqual(first.first?.taskChecklist?.steps.first?.text, "Read-only fixture")
        let passive = try line("event_msg", ["type": "token_count"], at: 5)
        try append(passive.prefix(20), to: file)
        let partial = await monitor.poll(now: now.addingTimeInterval(5))
        XCTAssertNil(partial.first?.taskChecklist)
        try append(passive.dropFirst(20), to: file)
        let restored = await monitor.poll(now: now.addingTimeInterval(6))
        XCTAssertEqual(restored.first?.taskChecklist, first.first?.taskChecklist)

        let next = try line("event_msg", ["type": "task_started", "turn_id": "turn-2"], at: 7)
        try append(next.prefix(20), to: file)
        let secondPartial = await monitor.poll(now: now.addingTimeInterval(7))
        XCTAssertNil(secondPartial.first?.taskChecklist)
        try append(next.dropFirst(20), to: file)
        let nextTurn = await monitor.poll(now: now.addingTimeInterval(8))
        XCTAssertEqual(nextTurn.first?.turnID, "turn-2")
        XCTAssertNil(nextTurn.first?.taskChecklist)
    }

    func testDisabledAndRemovedFileReleasePlanText() async throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let disabled = CodexSessionLogMonitor(root: root, taskChecklistsEnabled: false)
        let snapshot = await disabled.poll(now: now.addingTimeInterval(4))
        XCTAssertEqual(snapshot.first?.task.status, .running)
        XCTAssertNil(snapshot.first?.taskChecklist)
        let enabled = CodexSessionLogMonitor(root: root)
        let before = await enabled.poll(now: now.addingTimeInterval(4))
        XCTAssertNotNil(before.first?.taskChecklist)
        try FileManager.default.removeItem(at: file)
        let after = await enabled.poll(now: now.addingTimeInterval(5), forceDiscovery: true)
        XCTAssertTrue(after.isEmpty)
    }

    func testOverlongRecordInvalidatesBindingEvenWhenFollowedByOldTurnResult() async throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        var limits = CodexSessionLogMonitor.Limits()
        limits.lineBytes = 512
        let monitor = CodexSessionLogMonitor(root: root, limits: limits)
        let initial = await monitor.poll(now: now.addingTimeInterval(4))
        XCTAssertNotNil(initial.first?.taskChecklist)
        try append(Data((String(repeating: "x", count: 600) + "\n").utf8), to: file)
        let after = await monitor.poll(now: now.addingTimeInterval(5))
        XCTAssertNil(after.first?.taskChecklist)
    }

    func testGlobalReadBudgetWithholdsCachedChecklistWhenNewBytesHaveNotBeenRead() async throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let other = file.deletingLastPathComponent().appendingPathComponent("rollout-busy.jsonl")
        let original = try String(contentsOf: file, encoding: .utf8)
        try Data(original.replacingOccurrences(of: "session-1", with: "session-2").utf8).write(to: other)
        var limits = CodexSessionLogMonitor.Limits()
        limits.pollBytes = 2_048
        limits.tailBytes = 8_192
        let monitor = CodexSessionLogMonitor(root: root, limits: limits)
        let initial = await monitor.poll(now: now.addingTimeInterval(4), forceDiscovery: true)
        XCTAssertEqual(initial.filter { $0.taskChecklist != nil }.count, 2)

        try append(line("event_msg", ["type": "task_started", "turn_id": "turn-2"], at: 5), to: file)
        var burst = Data()
        for _ in 0..<30 {
            burst += try line("event_msg", ["type": "token_count", "ignored": String(repeating: "x", count: 80)], at: 5)
        }
        try append(burst, to: other)
        // Busy candidate consumes this pass's budget before the changed
        // checklist candidate can even re-read its prefix.
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(10)], ofItemAtPath: file.path)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(11)], ofItemAtPath: other.path)
        let deferred = await monitor.poll(now: now.addingTimeInterval(6), forceDiscovery: true)
        let hasDeferredReads = await monitor.hasDeferredReads
        XCTAssertTrue(hasDeferredReads)
        let withheld = try XCTUnwrap(deferred.first { $0.task.id == "session-1" })
        XCTAssertNil(withheld.taskChecklist, "Old complete metadata cannot prove no new turn exists")
        XCTAssertNil(withheld.completionRecap)
        for _ in 0..<5 { _ = await monitor.poll(now: now.addingTimeInterval(7)) }
        let drained = await monitor.poll(now: now.addingTimeInterval(8))
        let next = try XCTUnwrap(drained.first { $0.task.id == "session-1" })
        XCTAssertEqual(next.turnID, "turn-2")
        XCTAssertNil(next.taskChecklist)
    }

    func testUnterminatedOverlongTailWithholdsFinalBodyAndPlan() async throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        var limits = CodexSessionLogMonitor.Limits()
        limits.lineBytes = 512
        let monitor = CodexSessionLogMonitor(root: root, limits: limits, completionRecapsEnabledSince: now)
        let initial = await monitor.poll(now: now.addingTimeInterval(4))
        XCTAssertNotNil(initial.first?.taskChecklist)
        try append(line("event_msg", ["type": "task_complete", "turn_id": "turn-1",
            "last_agent_message": "SYNTHETIC_FINAL_BODY"], at: 5), to: file)
        try append(Data(String(repeating: "x", count: 600).utf8), to: file)
        let unterminated = await monitor.poll(now: now.addingTimeInterval(6))
        XCTAssertNil(unterminated.first?.taskChecklist)
        XCTAssertNil(unterminated.first?.completionRecap,
                     "A dropped but unterminated record is still an incomplete logical tail")
    }

    func testCompletedChecklistExpiresInUnchangedParserAndCannotReplay() async throws {
        let (root, file) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(line("event_msg", ["type": "task_complete", "turn_id": "turn-1"], at: 4), to: file)
        let monitor = CodexSessionLogMonitor(root: root)
        let first = await monitor.poll(now: now.addingTimeInterval(5))
        XCTAssertNotNil(first.first?.taskChecklist)
        let deadline = await monitor.nextTaskChecklistExpiry
        XCTAssertEqual(deadline, now.addingTimeInterval(304))
        let expired = await monitor.poll(now: now.addingTimeInterval(304))
        XCTAssertNil(expired.first?.taskChecklist)
        XCTAssertEqual(expired.first?.task.status, .completed, "Task metadata retains its separate two-hour lifetime")
        let nextDeadline = await monitor.nextTaskChecklistExpiry
        XCTAssertNil(nextDeadline)
        let repeated = await monitor.poll(now: now.addingTimeInterval(305))
        XCTAssertNil(repeated.first?.taskChecklist)
    }
}
