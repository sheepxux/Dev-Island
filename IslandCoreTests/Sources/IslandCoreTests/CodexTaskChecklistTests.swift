import Foundation
import XCTest
@testable import IslandCore

final class CodexTaskChecklistTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_791_158_400)
    private let plan: [[String: String]] = [
        ["step": "Inspect the existing flow", "status": "completed"],
        ["step": "Verify the changed behavior", "status": "in_progress"],
        ["step": "Report the result", "status": "pending"]]

    private func record(_ type: String, at offset: TimeInterval, _ payload: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: ["type": type,
            "timestamp": ISO8601DateFormatter().string(from: now.addingTimeInterval(offset)), "payload": payload])
    }

    private func event(_ type: String, turn: String = "turn-1", at offset: TimeInterval) -> Data {
        record("event_msg", at: offset, ["type": type, "turn_id": turn])
    }

    private func call(_ steps: [[String: String]]? = nil, id: String = "call-1", at offset: TimeInterval = 2,
                      extra: [String: Any] = [:]) -> Data {
        let arguments = String(decoding: try! JSONSerialization.data(withJSONObject: ["plan": steps ?? plan]), as: UTF8.self)
        return record("response_item", at: offset, ["type": "function_call", "name": "update_plan",
            "call_id": id, "arguments": arguments].merging(extra) { _, newer in newer })
    }

    private func result(_ output: Any = "Plan updated", id: String = "call-1", at offset: TimeInterval = 3,
                        extra: [String: Any] = [:]) -> Data {
        record("response_item", at: offset, ["type": "function_call_output", "call_id": id,
            "output": output].merging(extra) { _, newer in newer })
    }

    private func parser(enabled: Bool = true, started: Bool = true) -> CodexSessionLogParser {
        var parser = CodexSessionLogParser(taskChecklistsEnabled: enabled)
        feed(&parser, record("session_meta", at: 0, ["id": "session-1", "source": "cli"]))
        if started { feed(&parser, event("task_started", at: 1)) }
        return parser
    }

    private func feed(_ parser: inout CodexSessionLogParser, _ bytes: Data) {
        parser.consume(line: bytes, referenceDate: now.addingTimeInterval(100))
    }

    func testOnlyExactSuccessfulResultPublishesStepProgress() throws {
        var parser = parser()
        feed(&parser, call())
        XCTAssertNil(parser.observation?.taskChecklist, "A requested update has not succeeded yet")
        feed(&parser, result(id: "other"))
        XCTAssertNil(parser.observation?.taskChecklist)
        feed(&parser, result(at: 4))
        let checklist = try XCTUnwrap(parser.observation?.taskChecklist)
        XCTAssertEqual(checklist.completedCount, 1)
        XCTAssertEqual(checklist.steps.map(\.status), [.completed, .inProgress, .pending])
        XCTAssertEqual(checklist.updatedAt, now.addingTimeInterval(4))
        XCTAssertEqual(checklist.turnID, "turn-1")
        XCTAssertEqual(parser.observation?.task.status, .running)
    }

    func testWrongResultAndInvocationWithoutStartNeverPublish() {
        for output: Any in ["failed to parse function arguments", "Plan updated\n", ["success": true],
                            [["type": "input_text", "text": "Plan updated"]]] {
            var parser = parser()
            feed(&parser, call()); feed(&parser, result(output))
            XCTAssertNil(parser.observation?.taskChecklist)
            feed(&parser, result(at: 4))
            XCTAssertNil(parser.observation?.taskChecklist, "Rejected result retires its pending invocation")
        }
        var noStart = parser(started: false)
        feed(&noStart, event("user_message", at: 1))
        feed(&noStart, call()); feed(&noStart, result())
        XCTAssertNil(noStart.observation?.taskChecklist)
    }

    func testLatestInvocationWinsAndResultsCannotCrossTurns() {
        var parser = parser()
        feed(&parser, call())
        feed(&parser, call([["step": "Latest", "status": "pending"]], id: "call-2", at: 3))
        feed(&parser, result(at: 4))
        XCTAssertNil(parser.observation?.taskChecklist)
        feed(&parser, result(id: "call-2", at: 5))
        XCTAssertEqual(parser.observation?.taskChecklist?.steps.first?.text, "Latest")
        feed(&parser, call(id: "call-3", at: 6))
        feed(&parser, event("task_started", turn: "turn-2", at: 7))
        feed(&parser, result(id: "call-3", at: 8))
        XCTAssertNil(parser.observation?.taskChecklist)
    }

    func testTurnMetadataAndToolNamespaceMustMatch() {
        let scopes: [[String: Any]] = [
            ["turn_id": "other"], ["turn_id": 7],
            ["internal_chat_message_metadata_passthrough": ["turn_id": "other"]],
            ["internal_chat_message_metadata_passthrough": "malformed"],
            ["namespace": "third_party"]]
        for extra in scopes {
            var parser = parser()
            feed(&parser, call(extra: extra)); feed(&parser, result())
            XCTAssertNil(parser.observation?.taskChecklist)
        }
        var parser = parser()
        feed(&parser, call(extra: ["namespace": "functions",
            "internal_chat_message_metadata_passthrough": ["turn_id": "turn-1"]]))
        feed(&parser, result(extra: ["internal_chat_message_metadata_passthrough": ["turn_id": "wrong"]]))
        XCTAssertNil(parser.observation?.taskChecklist)
        feed(&parser, result(at: 4, extra: ["internal_chat_message_metadata_passthrough": ["turn_id": "turn-1"]]))
        XCTAssertNotNil(parser.observation?.taskChecklist)
    }

    func testCompletionPreservesReportedStatusesAndFailureOrNextTurnClears() throws {
        var parser = parser()
        feed(&parser, call()); feed(&parser, result())
        feed(&parser, event("task_complete", at: 4))
        XCTAssertEqual(parser.observation?.task.status, .completed)
        XCTAssertEqual(parser.observation?.taskChecklist?.completedCount, 1)
        feed(&parser, event("task_started", turn: "turn-2", at: 5))
        XCTAssertNil(parser.observation?.taskChecklist)
        feed(&parser, call(at: 6)); feed(&parser, result(at: 7))
        XCTAssertNotNil(parser.observation?.taskChecklist)
        feed(&parser, event("turn_aborted", turn: "turn-2", at: 8))
        XCTAssertNil(parser.observation?.taskChecklist)
        feed(&parser, call(at: 9)); feed(&parser, result(at: 10))
        XCTAssertNil(parser.observation?.taskChecklist)
    }

    func testActivityKeepsCurrentPlanAndEmptySuccessfulPlanRemovesIt() {
        var parser = parser()
        feed(&parser, call()); feed(&parser, result())
        feed(&parser, record("event_msg", at: 4, ["type": "item_completed", "turn_id": "turn-1",
            "item": ["type": "CommandExecution"]]))
        XCTAssertEqual(parser.observation?.taskChecklist?.completedCount, 1)
        feed(&parser, call([], id: "empty", at: 5))
        XCTAssertNotNil(parser.observation?.taskChecklist)
        feed(&parser, result(id: "empty", at: 6))
        XCTAssertNil(parser.observation?.taskChecklist)
    }

    func testDisabledSkippedAndMalformedRecordsCannotRetainOrRebindPlan() {
        var disabled = parser(enabled: false)
        feed(&disabled, call()); feed(&disabled, result())
        XCTAssertNil(disabled.observation?.taskChecklist)
        var parser = parser()
        feed(&parser, call()); feed(&parser, result())
        parser.resetAfterSkippedRecords()
        feed(&parser, call(at: 4)); feed(&parser, result(at: 5))
        XCTAssertNil(parser.observation?.taskChecklist)
        feed(&parser, event("task_started", turn: "turn-2", at: 6))
        feed(&parser, call(at: 7)); feed(&parser, result(at: 8))
        XCTAssertNotNil(parser.observation?.taskChecklist)
        feed(&parser, Data("{broken".utf8))
        feed(&parser, call(at: 9)); feed(&parser, result(at: 10))
        XCTAssertNil(parser.observation?.taskChecklist)
    }

    func testInvalidAndOversizedPlansAreRejectedAtomically() {
        let plans: [[[String: String]]] = [
            [["step": "private", "status": "done"]], [["step": " \n", "status": "pending"]],
            [["step": "private", "status": "pending", "unexpected": "value"]],
            Array(repeating: ["step": "private", "status": "pending"], count: 33),
            Array(repeating: ["step": String(repeating: "中", count: 171), "status": "pending"], count: 20)]
        for plan in plans {
            var parser = parser(); feed(&parser, call(plan)); feed(&parser, result())
            XCTAssertNil(parser.observation?.taskChecklist)
        }
    }

    func testTextIsBoundedLiteralAndExcludedFromTaskSerialization() throws {
        var parser = parser()
        let privateText = "UNIQUE_PLAN_BODY [link](https://example.invalid)\u{001b}\n" + String(repeating: "中", count: 300)
        feed(&parser, call([["step": privateText, "status": "pending"]])); feed(&parser, result())
        let checklist = try XCTUnwrap(parser.observation?.taskChecklist)
        XCTAssertTrue(checklist.isTruncated)
        XCTAssertLessThanOrEqual(checklist.steps[0].text.utf8.count, 512)
        XCTAssertFalse(checklist.steps[0].text.contains("\u{001b}"))
        XCTAssertTrue(checklist.steps[0].text.contains("[link]"))
        let task = try XCTUnwrap(parser.observation?.task)
        let encoded = String(decoding: try JSONEncoder().encode(task), as: UTF8.self)
        XCTAssertFalse(encoded.contains("UNIQUE_PLAN_BODY"))
        XCTAssertFalse(encoded.contains("taskChecklist"))
    }

    func testFutureAndReorderedResultsDoNotRefreshChecklist() {
        var parser = parser()
        feed(&parser, call(at: 3)); feed(&parser, result(at: 2))
        XCTAssertNil(parser.observation?.taskChecklist)
        parser.consume(line: result(at: 800), referenceDate: now)
        XCTAssertNil(parser.observation?.taskChecklist)
        feed(&parser, result(at: 4))
        XCTAssertEqual(parser.observation?.taskChecklist?.updatedAt, now.addingTimeInterval(4))
    }

    func testMalformedLifecycleBoundaryInvalidatesPlanAndLegacyBinding() throws {
        let malformed: [Data] = [
            try JSONSerialization.data(withJSONObject: ["type": "event_msg", "timestamp": "broken",
                "payload": ["type": "task_started", "turn_id": "turn-2"]]),
            record("event_msg", at: 4, ["type": "task_started", "turn_id": 2]),
            record("event_msg", at: 4, ["type": "task_started", "turn_id": ""]),
            record("event_msg", at: 4, ["type": "task_started", "turn_id": "turn-2", "thread_id": 4]),
            record("event_msg", at: 4, ["turn_id": "turn-2"])]
        for bytes in malformed {
            var parser = parser()
            feed(&parser, call()); feed(&parser, result())
            XCTAssertNotNil(parser.observation?.taskChecklist)
            feed(&parser, bytes)
            feed(&parser, call(at: 5)); feed(&parser, result(at: 6))
            XCTAssertNil(parser.observation?.taskChecklist)
        }
        var foreign = parser()
        feed(&foreign, call()); feed(&foreign, result())
        feed(&foreign, record("event_msg", at: 4,
            ["type": "task_started", "turn_id": "turn-2", "thread_id": "other-session"]))
        XCTAssertNotNil(foreign.observation?.taskChecklist, "A valid foreign-thread event is ignored")
    }

    func testOversizedSingleGraphemeCannotCreateAnEmptyStep() {
        let cluster = "a" + String(repeating: "\u{0301}", count: 300)
        XCTAssertEqual(cluster.count, 1)
        XCTAssertNil(CodexTaskChecklist.Step(text: cluster, status: .pending))
        let emoji = "👨‍👩‍👧‍👦"
        XCTAssertEqual(CodexTaskChecklist.Step(text: emoji, status: .pending)?.text, emoji)
    }
}
