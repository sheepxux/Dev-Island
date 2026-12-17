import Foundation
import XCTest
@testable import IslandCore

/// A question Codex asks without stopping its turn (`request_user_input_async`)
/// shows the session as waiting until it is answered, contract v7.2.81. The
/// shapes below are the ones Codex Desktop 26.1120 writes; the island never
/// answers it.
final class CodexAsyncQuestionTests: XCTestCase {
    private let baseDate = Date(timeIntervalSince1970: 1_788_696_000)

    private func line(_ type: String, at offset: TimeInterval, _ payload: [String: Any]) -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return try! JSONSerialization.data(withJSONObject: [
            "type": type, "timestamp": formatter.string(from: baseDate.addingTimeInterval(offset)), "payload": payload,
        ])
    }

    private func metadata() -> Data {
        line("session_meta", at: 0, ["id": "session-1", "cwd": "/Volumes/External/Projects/Example",
                                    "source": "vscode", "originator": "Codex Desktop"])
    }

    private func event(_ type: String, turn: String = "turn-1", at offset: TimeInterval, extra: [String: Any] = [:]) -> Data {
        var payload = extra
        payload["type"] = type
        payload["turn_id"] = turn
        return line("event_msg", at: offset, payload)
    }

    private func ask(_ callID: String = "call_abc123", title: String? = "Which package manager?\nmore",
                     at offset: TimeInterval = 2, namespace: String? = nil) -> Data {
        var question: [String: Any] = [:]
        if let title { question["title"] = title }
        let arguments = String(decoding: try! JSONSerialization.data(withJSONObject: ["questions": [question]]), as: UTF8.self)
        var payload: [String: Any] = ["type": "function_call", "name": "request_user_input_async",
                                      "call_id": callID, "arguments": arguments, "status": "completed"]
        if let namespace { payload["namespace"] = namespace }
        return line("response_item", at: offset, payload)
    }

    private func reply(to callID: String, at offset: TimeInterval) -> Data {
        let id = String(decoding: try! JSONSerialization.data(withJSONObject: ["request_user_input_async", callID, 0]),
                        as: UTF8.self)
        let replies = String(decoding: try! JSONSerialization.data(withJSONObject: [
            ["answer": "npm", "question": "Which package manager?", "questionItemId": id],
        ]), as: UTF8.self)
        return line("response_item", at: offset, [
            "type": "message", "role": "user",
            "content": [["type": "input_text", "text": "<send_user_message_question_reply>\n\(replies)\n</send_user_message_question_reply>"]],
        ])
    }

    private func started() -> CodexSessionLogParser {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("task_started", at: 1))
        return parser
    }

    func testAQuestionShowsTheSessionWaitingWithItsTitle() throws {
        var parser = started()
        parser.consume(line: ask())
        let question = try XCTUnwrap(parser.observation?.asyncQuestion)
        XCTAssertEqual(question.callID, "call_abc123")
        XCTAssertEqual(question.title, "Which package manager?", "the first line only")
        XCTAssertEqual(parser.observation?.task.status, .running, "the parser keeps the turn's own state")

        var shown = try XCTUnwrap(parser.observation)
        CodexSessionLogMonitor.presentQuestion(&shown, now: baseDate.addingTimeInterval(60))
        XCTAssertEqual(shown.task.status, .waiting)
        XCTAssertEqual(shown.task.currentPhase, CodexSessionPhase.questionAsked)
        XCTAssertEqual(shown.task.waitingMessage, "Which package manager?")
        XCTAssertNil(shown.task.currentActivity)
        // It survives the turn's end: Codex keeps the question open.
        parser.consume(line: event("task_complete", at: 5))
        XCTAssertNotNil(parser.observation?.asyncQuestion)
        XCTAssertEqual(parser.observation?.task.status, .completed)
    }

    @MainActor
    func testTheQuestionReachesTheIsland() async throws {
        var parser = CodexSessionLogParser()
        let now = Date.now
        let shift = now.timeIntervalSince(baseDate) - 10
        parser.consume(line: line("session_meta", at: shift, ["id": "session-1", "cwd": "/Users/dev/app",
                                                              "source": "vscode", "originator": "Codex Desktop"]))
        parser.consume(line: event("task_started", at: shift + 1))
        parser.consume(line: ask(at: shift + 2))
        var shown = try XCTUnwrap(parser.observation)
        CodexSessionLogMonitor.presentQuestion(&shown, now: now)
        let store = TaskStore.codexSessionMonitorFixture()
        await store.applyCodexSessionObservations([shown])
        XCTAssertEqual(store.tasks.map(\.status), [.waiting], "a session that asks must not vanish from the island")
        XCTAssertEqual(store.tasks.first?.waitingMessage, "Which package manager?")
        _ = await store.shutdown()
    }

    func testTheReplyThatNamesTheQuestionClearsIt() {
        var parser = started()
        parser.consume(line: ask())
        parser.consume(line: reply(to: "call_other", at: 3))
        XCTAssertNotNil(parser.observation?.asyncQuestion, "a reply to another question leaves this one")
        parser.consume(line: reply(to: "call_abc123", at: 4))
        XCTAssertNil(parser.observation?.asyncQuestion)
    }

    func testANewTurnOrAnythingTheUserWritesClearsIt() {
        var parser = started()
        parser.consume(line: ask())
        parser.consume(line: event("task_complete", at: 3))
        parser.consume(line: event("task_started", turn: "turn-2", at: 4))
        XCTAssertNil(parser.observation?.asyncQuestion, "a new turn starts from something the user sent")

        var other = started()
        other.consume(line: ask())
        other.consume(line: event("item_completed", at: 3, extra: ["item": [
            "type": "UserMessage", "content": [["type": "text", "text": "Use pnpm instead"]],
        ]]))
        XCTAssertNil(other.observation?.asyncQuestion)
    }

    func testAnOldQuestionIsDroppedAndItsExpiryIsScheduled() throws {
        var parser = started()
        parser.consume(line: ask(at: 2))
        var old = try XCTUnwrap(parser.observation)
        let askedAt = baseDate.addingTimeInterval(2)
        CodexSessionLogMonitor.presentQuestion(&old, now: askedAt.addingTimeInterval(CodexAsyncQuestion.retention + 1))
        XCTAssertEqual(old.task.status, .running)
        XCTAssertNil(old.asyncQuestion)
        XCTAssertEqual(CodexAsyncQuestion.retention, 30 * 60)

        var shown = try XCTUnwrap(parser.observation)
        CodexSessionLogMonitor.presentQuestion(&shown, now: askedAt.addingTimeInterval(10))
        XCTAssertEqual(CodexSessionMonitorSchedule.nextDeadline(for: [shown], hasDeferredReads: false,
                                                                now: askedAt.addingTimeInterval(10)),
                       askedAt.addingTimeInterval(CodexAsyncQuestion.retention))
    }

    func testOnlyTheRealToolCountsAndASkippedSpanForgetsTheQuestion() {
        for record in [ask(namespace: "mcp"), ask("call with spaces"), ask(String(repeating: "c", count: 200))] {
            var parser = started()
            parser.consume(line: record)
            XCTAssertNil(parser.observation?.asyncQuestion)
        }
        var untitled = started()
        untitled.consume(line: ask(title: nil))
        XCTAssertNotNil(untitled.observation?.asyncQuestion)
        XCTAssertNil(untitled.observation?.asyncQuestion?.title)

        var skipped = started()
        skipped.consume(line: ask())
        skipped.resetAfterSkippedRecords()
        skipped.consume(line: event("task_started", turn: "turn-1", at: 9))
        XCTAssertNil(skipped.observation?.asyncQuestion, "the skipped span may have held the answer")
    }

    func testTheReplyParserReadsOnlyTheEnvelope() {
        let id = #"[\"request_user_input_async\",\"call_1\",0]"#
        XCTAssertEqual(CodexAsyncQuestion.answeredCallIDs(inUserText:
            #"<send_user_message_question_reply>[{"questionItemId":"\#(id)"}]</send_user_message_question_reply>"#),
            ["call_1"])
        XCTAssertTrue(CodexAsyncQuestion.answeredCallIDs(inUserText: "questionItemId call_1").isEmpty)
        XCTAssertTrue(CodexAsyncQuestion.answeredCallIDs(inUserText:
            #"<send_user_message_question_reply>[{"questionItemId":"[\"other_tool\",\"call_1\",0]"}]</send_user_message_question_reply>"#).isEmpty)
        XCTAssertTrue(CodexAsyncQuestion.answeredCallIDs(inUserText:
            "<send_user_message_question_reply>not json</send_user_message_question_reply>").isEmpty)
    }

    func testTheReconcilerAdmitsTheQuestionsWaitingAndNoOther() {
        let now = baseDate
        func task(_ id: String) -> AgentTask {
            AgentTask(id: id, source: "codex", title: "workspace", status: .waiting,
                      createdAt: now.addingTimeInterval(-60), updatedAt: now, taskURL: "file:///workspace/")
        }
        var asked = CodexSessionObservation(task: task("asked"), turnID: "turn")
        asked.asyncQuestion = CodexAsyncQuestion(callID: "call_1", title: "Which?", askedAt: now, turnID: "turn")
        let result = CodexSessionReconciler.reconcile(hooks: [], observations: [
            asked, CodexSessionObservation(task: task("fake-approval"), turnID: "turn"),
        ])
        XCTAssertEqual(result.map(\.id), ["asked"])
        XCTAssertEqual(result.first?.status, .waiting)
    }
}
