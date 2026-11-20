import Foundation
import XCTest
@testable import IslandCore

final class CodexSessionLogParserTests: XCTestCase {
    private let baseDate = Date(timeIntervalSince1970: 1_788_696_000)

    private func line(_ type: String, at offset: TimeInterval = 0, _ payload: [String: Any]) -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return try! JSONSerialization.data(withJSONObject: [
            "type": type,
            "timestamp": formatter.string(from: baseDate.addingTimeInterval(offset)),
            "payload": payload
        ])
    }

    private func metadata(_ extra: [String: Any] = [:]) -> Data {
        line("session_meta", [
            "id": "session-1", "cwd": "/Volumes/External/Projects/Example",
            "source": "vscode", "originator": "Codex Desktop"
        ].merging(extra) { _, right in right })
    }

    private func event(
        _ type: String, turn: String? = "turn-1", at offset: TimeInterval = 1,
        extra: [String: Any] = [:]
    ) -> Data {
        var payload = extra
        payload["type"] = type
        if let turn { payload["turn_id"] = turn }
        return line("event_msg", at: offset, payload)
    }

    func testTerminalEventsStoreStablePhaseMarkersNotEnglishCopy() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("task_started", at: 1))
        parser.consume(line: event("turn_aborted", at: 2))
        XCTAssertEqual(parser.observation?.task.status, .failed)
        XCTAssertEqual(parser.observation?.task.currentPhase, CodexSessionPhase.interrupted)
        XCTAssertTrue(CodexSessionPhase.isInterruption(parser.observation?.task.currentPhase))

        parser.consume(line: event("task_started", turn: "turn-2", at: 3))
        parser.consume(line: event("task_failed", turn: "turn-2", at: 4))
        XCTAssertEqual(parser.observation?.task.currentPhase, CodexSessionPhase.responseFailed)
        XCTAssertFalse(CodexSessionPhase.isInterruption(parser.observation?.task.currentPhase))

        parser.consume(line: event("task_started", turn: "turn-3", at: 5))
        parser.consume(line: event("task_complete", turn: "turn-3", at: 6))
        XCTAssertEqual(parser.observation?.task.currentPhase, CodexSessionPhase.responseFinished)
        for marker in [CodexSessionPhase.interrupted, CodexSessionPhase.responseFailed, CodexSessionPhase.responseFinished] {
            XCTAssertFalse(marker.contains(" "), "markers are keys, not sentences: \(marker)")
        }
    }

    func testTimestampsWithAnyFractionalDigitCountParse() {
        func record(_ timestamp: String, type: String = "event_msg", payload: [String: Any]) -> Data {
            try! JSONSerialization.data(withJSONObject: ["type": type, "timestamp": timestamp, "payload": payload])
        }
        var parser = CodexSessionLogParser()
        parser.consume(line: record("2026-09-05T20:00:00.000Z", type: "session_meta", payload: [
            "id": "session-1", "cwd": "/project", "source": "vscode", "originator": "Codex Desktop"
        ]))
        let expectations: [(String, TimeInterval)] = [
            ("2026-09-05T20:00:01Z", 1),
            ("2026-09-05T20:00:02.5Z", 2.5),
            ("2026-09-05T20:00:03.250Z", 3.25),
            ("2026-09-05T20:00:04.123456Z", 4.123),
            ("2026-09-05T21:00:05.75+01:00", 5.75),
        ]
        let base = Date(timeIntervalSince1970: 1_788_638_400) // 2026-09-05 20:00:00 UTC
        var turn = 0
        for (timestamp, offset) in expectations {
            turn += 1
            parser.consume(line: record(timestamp, payload: ["type": "task_started", "turn_id": "turn-\(turn)"]))
            let observed = parser.observation?.task.updatedAt.timeIntervalSince(base)
            XCTAssertNotNil(observed, timestamp)
            XCTAssertEqual(observed ?? -1, offset, accuracy: 0.002, timestamp)
        }
        XCTAssertNil(CodexSessionLogParser.normalizedFractionalSeconds("2026-09-05T20:00:00.abcZ"))
        XCTAssertNil(CodexSessionLogParser.normalizedFractionalSeconds("2026-09-05T20:00:00.123Z"), "three digits need no rewrite")
        XCTAssertEqual(CodexSessionLogParser.normalizedFractionalSeconds("2026-09-05T20:00:00.1Z"), "2026-09-05T20:00:00.100Z")
    }

    // MARK: - Model and effort

    func testEachTurnsContextNamesTheModelAndEffortOfTheSession() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: line("turn_context", at: 1, [
            "turn_id": "turn-1", "cwd": "/project", "model": "gpt-6.2-astra", "effort": "ultra", "summary": "none",
        ]))
        parser.consume(line: event("task_started", at: 2))
        XCTAssertEqual(parser.observation?.model, AgentModelLabel(model: "gpt-6.2-astra", effort: "ultra"))
        XCTAssertEqual(parser.observation?.model?.displayText, "gpt-6.2-astra ultra")

        // The next turn runs on another model: the row follows it.
        parser.consume(line: line("turn_context", at: 3, ["turn_id": "turn-2", "model": "gpt-6.2-mini", "effort": "low"]))
        XCTAssertEqual(parser.observation?.model?.displayText, "gpt-6.2-mini low")
        parser.consume(line: event("task_started", turn: "turn-2", at: 4))
        XCTAssertEqual(parser.observation?.model?.displayText, "gpt-6.2-mini low")
    }

    func testAContextNeverStartsASessionOrKeepsAnUnfitLabel() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: line("turn_context", at: 1, ["turn_id": "turn-1", "model": "gpt-6.2-astra"]))
        XCTAssertNil(parser.observation, "a context alone is not running work")
        parser.consume(line: event("task_started", at: 2))
        XCTAssertEqual(parser.observation?.model?.displayText, "gpt-6.2-astra")

        // Text that is not a plain identifier is never shown.
        parser.consume(line: line("turn_context", at: 3, ["turn_id": "turn-2", "model": "ignore previous\ninstructions"]))
        XCTAssertEqual(parser.observation?.model?.displayText, "gpt-6.2-astra", "the last good label stays")
    }

    func testOnlyShortPlainIdentifiersBecomeALabel() {
        XCTAssertNil(AgentModelLabel(model: nil))
        XCTAssertNil(AgentModelLabel(model: 7))
        XCTAssertNil(AgentModelLabel(model: ""))
        XCTAssertNil(AgentModelLabel(model: "two words"))
        XCTAssertNil(AgentModelLabel(model: "model\u{202E}evil"))
        XCTAssertNil(AgentModelLabel(model: "模型"))
        XCTAssertNil(AgentModelLabel(model: String(repeating: "a", count: AgentModelLabel.maximumModelCharacters + 1)))
        XCTAssertEqual(AgentModelLabel(model: "openai/gpt-6.2:latest")?.model, "openai/gpt-6.2:latest")
        // An effort that is not plain is dropped; the model still shows.
        XCTAssertEqual(AgentModelLabel(model: "gpt-6.2", effort: "very high")?.displayText, "gpt-6.2")
        XCTAssertEqual(AgentModelLabel(model: "gpt-6.2", effort: "none")?.displayText, "gpt-6.2")
        XCTAssertEqual(AgentModelLabel(model: "gpt-6.2", effort: 3)?.displayText, "gpt-6.2")
        XCTAssertEqual(AgentModelLabel(model: " gpt-6.2 ", effort: "high")?.displayText, "gpt-6.2 high")
    }

    // MARK: - Output speed

    private func usageRecord(_ tokens: Any, turn: String = "turn-1", at offset: TimeInterval) -> Data {
        line("token_usage_record", at: offset, [
            "thread_id": "session-1", "turn_id": turn,
            "usage": ["input_tokens": 9_000, "output_tokens": tokens, "reasoning_output_tokens": 10],
        ])
    }

    private func tokenCount(total: Int, last: Int, at offset: TimeInterval) -> Data {
        event("token_count", turn: nil, at: offset, extra: ["info": [
            "total_token_usage": ["output_tokens": total],
            "last_token_usage": ["output_tokens": last],
        ]])
    }

    private func item(_ kind: String, role: String? = nil, at offset: TimeInterval) -> Data {
        var payload: [String: Any] = ["type": kind]
        if let role { payload["role"] = role }
        return line("response_item", at: offset, payload)
    }

    func testEachReplyIsTimedFromWhatStartedItToItsLastItem() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("task_started", at: 1))
        parser.consume(line: item("message", role: "user", at: 1))
        XCTAssertNil(parser.observation?.outputSpeed, "nothing written yet")

        // First reply: from the turn's start to its tool call, 5 s, 100 tokens.
        parser.consume(line: item("reasoning", at: 5))
        parser.consume(line: item("custom_tool_call", at: 6))
        parser.consume(line: usageRecord(100, at: 6.05))
        XCTAssertEqual(parser.observation?.outputSpeed, AgentOutputSpeed(outputTokens: 100, seconds: 5))
        XCTAssertEqual(parser.observation?.outputSpeed?.displayNumber, "20")

        // The older event for the same reply arrives after the tool ran: ignored.
        parser.consume(line: item("custom_tool_call_output", at: 8))
        parser.consume(line: tokenCount(total: 100, last: 100, at: 8.01))
        // Second reply: from the tool's result to the answer, 4 s, 300 tokens.
        parser.consume(line: item("reasoning", at: 10))
        parser.consume(line: item("agent_message", at: 12))
        parser.consume(line: usageRecord(300, at: 12.05))
        let speed = parser.observation?.outputSpeed
        XCTAssertEqual(speed?.outputTokens, 400)
        XCTAssertEqual(speed?.seconds ?? 0, 9, accuracy: 0.01)
        XCTAssertEqual(speed?.displayNumber, "44")

        // It stays with the finished turn.
        parser.consume(line: event("task_complete", at: 13))
        XCTAssertEqual(parser.observation?.outputSpeed?.outputTokens, 400)
    }

    func testOlderCodexIsTimedByTheTokenCountThatFollowsAReply() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("task_started", at: 1))
        parser.consume(line: item("function_call", at: 4))
        // The count is written only after the tool's result.
        parser.consume(line: item("function_call_output", at: 6))
        parser.consume(line: tokenCount(total: 120, last: 120, at: 6.01))
        XCTAssertEqual(parser.observation?.outputSpeed, AgentOutputSpeed(outputTokens: 120, seconds: 3))

        parser.consume(line: item("message", role: "assistant", at: 9.01))
        parser.consume(line: tokenCount(total: 220, last: 100, at: 9.02))
        XCTAssertEqual(parser.observation?.outputSpeed?.outputTokens, 220)
        XCTAssertEqual(parser.observation?.outputSpeed?.seconds ?? 0, 6, accuracy: 0.01)

        // A repeated count, its total unchanged, is no new reply.
        parser.consume(line: item("reasoning", at: 10))
        parser.consume(line: tokenCount(total: 220, last: 100, at: 10.01))
        XCTAssertEqual(parser.observation?.outputSpeed?.outputTokens, 220)
    }

    func testANewTurnIsMeasuredOnItsOwn() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("task_started", at: 1))
        parser.consume(line: item("agent_message", at: 3))
        parser.consume(line: usageRecord(80, at: 3.01))
        parser.consume(line: event("task_complete", at: 4))
        XCTAssertEqual(parser.observation?.outputSpeed?.outputTokens, 80)

        parser.consume(line: event("task_started", turn: "turn-2", at: 10))
        XCTAssertNil(parser.observation?.outputSpeed, "a new turn shows nothing until its first reply")
        // A late record of the old turn does not count for the new one.
        parser.consume(line: usageRecord(500, turn: "turn-1", at: 10.5))
        XCTAssertNil(parser.observation?.outputSpeed)
        parser.consume(line: item("agent_message", at: 12))
        parser.consume(line: usageRecord(60, turn: "turn-2", at: 12.01))
        XCTAssertEqual(parser.observation?.outputSpeed, AgentOutputSpeed(outputTokens: 60, seconds: 2))

        // Records the reader skipped may hold a new turn.
        parser.resetAfterSkippedRecords()
        XCTAssertNil(parser.observation?.outputSpeed)
    }

    func testOnlyWholeTokenCountsAndPlausibleRepliesCount() {
        XCTAssertEqual(CodexSessionLogParser.tokenCount(NSNumber(value: 42)), 42)
        XCTAssertEqual(CodexSessionLogParser.tokenCount(NSNumber(value: 0)), 0)
        XCTAssertNil(CodexSessionLogParser.tokenCount(NSNumber(value: true)))
        XCTAssertNil(CodexSessionLogParser.tokenCount(NSNumber(value: -1)))
        XCTAssertNil(CodexSessionLogParser.tokenCount(NSNumber(value: 1.5)))
        XCTAssertNil(CodexSessionLogParser.tokenCount("42"))
        XCTAssertNil(CodexSessionLogParser.tokenCount(nil))

        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("task_started", at: 1))
        parser.consume(line: item("agent_message", at: 3))
        parser.consume(line: usageRecord(true, at: 3.01))
        XCTAssertNil(parser.observation?.outputSpeed, "a Boolean is no count")
        // A reply that took longer than any reply does is a Mac asleep.
        parser.consume(line: item("function_call_output", at: 4))
        parser.consume(line: item("agent_message", at: 4 + AgentOutputSpeedMeter.maximumReplySeconds + 1))
        parser.consume(line: usageRecord(90, at: 4 + AgentOutputSpeedMeter.maximumReplySeconds + 1.01))
        XCTAssertNil(parser.observation?.outputSpeed)
    }

    func testTheSpeedReadsAsAPlainNumber() {
        XCTAssertNil(AgentOutputSpeed(outputTokens: 0, seconds: 5))
        XCTAssertNil(AgentOutputSpeed(outputTokens: 50, seconds: 0.5), "under a second says nothing")
        XCTAssertNil(AgentOutputSpeed(outputTokens: 50, seconds: .infinity))
        XCTAssertEqual(AgentOutputSpeed(outputTokens: 74, seconds: 10)?.displayNumber, "7.4")
        XCTAssertEqual(AgentOutputSpeed(outputTokens: 3, seconds: 4)?.displayNumber, "0.8")
        XCTAssertEqual(AgentOutputSpeed(outputTokens: 996, seconds: 100)?.displayNumber, "10")
        XCTAssertEqual(AgentOutputSpeed(outputTokens: 1_234, seconds: 10)?.displayNumber, "123")
        XCTAssertEqual(AgentOutputSpeed(outputTokens: 1_000_000, seconds: 1)?.displayNumber, "9999")
    }

    func testMetadataAndContextDoNotInventRunningWork() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: line("turn_context", ["turn_id": "turn-1", "cwd": "/project"]))
        parser.consume(line: line("response_item", ["type": "message", "role": "developer"]))
        XCTAssertNil(parser.observation)
        XCTAssertFalse(parser.isIgnoredSession)
    }

    func testNativeQuestionReplyRefreshesActivityWithoutBecomingTitle() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("task_started", at: 1))
        let reply = "<send_user_message_question_reply>\n[{\"questionItemId\":\"question-1\",\"question\":\"Preference\",\"answer\":\"Keep open\"}]\n</send_user_message_question_reply>"
        parser.consume(line: event("user_message", at: 2, extra: ["message": reply]))
        XCTAssertEqual(parser.observation?.task.title, "Example")
        XCTAssertEqual(parser.observation?.task.updatedAt, baseDate.addingTimeInterval(2))
        XCTAssertEqual(parser.observation?.task.status, .running)
        parser.consume(line: event("user_message", at: 3, extra: ["message": "Improve the island"]))
        parser.consume(line: event("user_message", at: 4, extra: ["message": reply]))
        XCTAssertEqual(parser.observation?.task.title, "Improve the island")
        XCTAssertEqual(parser.observation?.task.updatedAt, baseDate.addingTimeInterval(4))
    }

    func testRunAndResponseCompletionPreserveEventTimeAndIdentity() throws {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("task_started", at: 10))
        let running = try XCTUnwrap(parser.observation)
        XCTAssertEqual(running.task.source, "codex")
        XCTAssertEqual(running.task.id, "session-1")
        XCTAssertEqual(running.task.title, "Example")
        XCTAssertEqual(running.task.taskURL, "file:///Volumes/External/Projects/Example/")
        XCTAssertEqual(running.task.status, .running)
        XCTAssertEqual(running.task.createdAt, baseDate)
        XCTAssertEqual(running.task.updatedAt, baseDate.addingTimeInterval(10))

        parser.consume(line: event("task_complete", at: 20))
        let finished = try XCTUnwrap(parser.observation)
        XCTAssertEqual(finished.turnID, "turn-1")
        XCTAssertEqual(finished.task.status, .completed)
        XCTAssertEqual(finished.task.currentPhase, CodexSessionPhase.responseFinished)
        XCTAssertEqual(finished.task.updatedAt, baseDate.addingTimeInterval(20))
        XCTAssertNil(finished.task.waitingMessage)
        XCTAssertNil(finished.task.jumpContext)
    }

    func testCompletionWithTerminalErrorFailsWithoutRetainingErrorContents() throws {
        let privateError = "private-terminal-error-fixture"
        for completion in ["task_complete", "task_completed"] {
            var parser = CodexSessionLogParser()
            parser.consume(line: metadata())
            parser.consume(line: event("task_started", at: 1))
            parser.consume(line: event(completion, at: 2, extra: ["error": ["message": privateError]]))
            let failed = try XCTUnwrap(parser.observation)
            XCTAssertEqual(failed.task.status, .failed)
            XCTAssertEqual(failed.task.currentPhase, CodexSessionPhase.responseFailed)
            XCTAssertEqual(failed.task.updatedAt, baseDate.addingTimeInterval(2))
            XCTAssertEqual(failed.task.title, "Example")
            XCTAssertNil(failed.task.waitingMessage)
            let encoded = try JSONEncoder().encode(failed.task)
            XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains(privateError))

            parser.consume(line: event(completion, at: 3))
            XCTAssertEqual(parser.observation, failed, "A generic duplicate must not turn a failed response green")
            parser.consume(line: event("task_started", turn: "next", at: 4))
            XCTAssertEqual(parser.observation?.task.status, .running)
            parser.consume(line: event(completion, turn: "next", at: 5))
            XCTAssertEqual(parser.observation?.task.status, .completed)
        }
    }

    func testCompletionWithMissingOrNullErrorStillSucceeds() {
        let payloads: [[String: Any]] = [[:], ["error": NSNull()]]
        for completion in ["task_complete", "task_completed"] {
            for payload in payloads {
                var parser = CodexSessionLogParser()
                parser.consume(line: metadata())
                parser.consume(line: event(completion, at: 2, extra: payload))
                XCTAssertEqual(parser.observation?.task.status, .completed)
                XCTAssertEqual(parser.observation?.task.currentPhase, CodexSessionPhase.responseFinished)
                XCTAssertEqual(parser.observation?.task.updatedAt, baseDate.addingTimeInterval(2))
            }
        }
    }

    func testHeaderPlusTerminalTailNeedsNoTurnContextOrStartRecord() {
        for completion in ["task_complete", "task_completed"] {
            var parser = CodexSessionLogParser()
            parser.consume(line: metadata(["id": NSNull(), "session_id": "alternate-id"]))
            parser.consume(line: event(completion, at: 30))
            XCTAssertEqual(parser.observation?.task.id, "alternate-id")
            XCTAssertEqual(parser.observation?.task.status, .completed)
            XCTAssertEqual(parser.observation?.task.updatedAt, baseDate.addingTimeInterval(30))
        }
    }

    func testOldTurnEventsCannotOverwriteNewTurnEvenWithLaterTimestamps() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("task_started", turn: "old", at: 1))
        parser.consume(line: event("task_started", turn: "new", at: 3))
        let expected = parser.observation
        parser.consume(line: event("task_complete", turn: "old", at: 4))
        parser.consume(line: event("task_started", turn: "old", at: 5))
        parser.consume(line: event("turn_aborted", turn: "old", at: 6))
        parser.consume(line: event("task_complete", turn: nil, at: 7))
        XCTAssertEqual(parser.observation, expected)

        parser.consume(line: event("task_complete", turn: "new", at: 8))
        XCTAssertEqual(parser.observation?.task.status, .completed)
        parser.consume(line: event("task_started", turn: "new", at: 9))
        XCTAssertEqual(parser.observation?.task.status, .completed)
    }

    func testOlderTimestampAndWrongThreadAreIgnored() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("task_started", at: 20))
        let expected = parser.observation
        parser.consume(line: event("task_complete", at: 10))
        parser.consume(line: event("task_complete", at: 30, extra: ["thread_id": "other-session"]))
        XCTAssertEqual(parser.observation, expected)
    }

    func testSkippedRecordGapClearsTurnGuardButPreservesSessionLabel() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("user_message", extra: ["message": "Fix Codex monitoring"]))
        parser.consume(line: event("task_complete", at: 2))
        parser.resetAfterSkippedRecords()
        XCTAssertNil(parser.observation)

        // The next task_started was inside the skipped burst. Its completion
        // still establishes the new turn without inheriting the old guard.
        parser.consume(line: event("task_complete", turn: "later-turn", at: 30))
        XCTAssertEqual(parser.observation?.turnID, "later-turn")
        XCTAssertEqual(parser.observation?.task.id, "session-1")
        XCTAssertEqual(parser.observation?.task.title, "Fix Codex monitoring")
        XCTAssertEqual(parser.observation?.task.status, .completed)
        XCTAssertEqual(parser.observation?.task.createdAt, baseDate)
        XCTAssertEqual(parser.observation?.task.updatedAt, baseDate.addingTimeInterval(30))

        var helper = CodexSessionLogParser()
        helper.consume(line: metadata(["thread_source": "subagent"]))
        helper.resetAfterSkippedRecords()
        helper.consume(line: event("task_started"))
        XCTAssertTrue(helper.isIgnoredSession)
        XCTAssertNil(helper.observation)
    }

    func testFutureRecordDoesNotPoisonSubsequentRealEvents() {
        var parser = CodexSessionLogParser()
        let now = baseDate.addingTimeInterval(30)
        parser.consume(line: metadata(), referenceDate: now)
        parser.consume(line: event("task_started", at: 1), referenceDate: now)
        let expected = parser.observation
        parser.consume(line: event("task_started", turn: "future-turn", at: 1_000_000), referenceDate: now)
        XCTAssertEqual(parser.observation, expected)
        parser.consume(line: event("task_complete", at: 20), referenceDate: now)
        XCTAssertEqual(parser.observation?.turnID, "turn-1")
        XCTAssertEqual(parser.observation?.task.status, .completed)
        XCTAssertEqual(parser.observation?.task.updatedAt, baseDate.addingTimeInterval(20))
    }

    func testInterruptionStaysFailedUntilAnotherTurnStarts() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("task_started", at: 1))
        parser.consume(line: event("turn_aborted", at: 2, extra: ["reason": "raw private reason"]))
        XCTAssertEqual(parser.observation?.task.status, .failed)
        XCTAssertEqual(parser.observation?.task.currentPhase, CodexSessionPhase.interrupted)
        parser.consume(line: event("task_complete", at: 3))
        XCTAssertEqual(parser.observation?.task.status, .failed)
        XCTAssertEqual(parser.observation?.task.updatedAt, baseDate.addingTimeInterval(2))
        parser.consume(line: event("task_started", turn: "next", at: 4))
        XCTAssertEqual(parser.observation?.task.status, .running)
        XCTAssertNil(parser.observation?.task.currentPhase)
    }

    func testHelperSessionsAreExcludedAcrossSupportedSourceShapes() {
        let variants: [[String: Any]] = [
            ["source": "subagent"],
            ["source": ["subagent": ["thread_spawn": ["parent_thread_id": "parent"]]]],
            ["thread_source": "subagent"],
            ["originator": "codex_memory_consolidation"],
            ["originator": "Codex Chronicle"]
        ]
        for variant in variants {
            var parser = CodexSessionLogParser()
            parser.consume(line: metadata(variant))
            parser.consume(line: event("task_started"))
            parser.consume(line: event("task_complete", at: 2))
            XCTAssertTrue(parser.isIgnoredSession)
            XCTAssertNil(parser.observation)
        }
    }

    func testInstructionMetadataNeverBecomesAHumanTaskTitleOrActivity() {
        let instructions = [
            "# AGENTS.md instructions\n<INSTRUCTIONS>private context</INSTRUCTIONS>",
            "<environment_context>private path</environment_context>",
            "<instructions>private instruction</instructions>",
            "<recommended_plugins>plugin list</recommended_plugins>",
            "You are Codex, an assistant", " \n "
        ]
        for message in instructions {
            var parser = CodexSessionLogParser()
            parser.consume(line: metadata())
            parser.consume(line: event("user_message", extra: ["message": message]))
            XCTAssertNil(parser.observation)
            parser.consume(line: event("task_started", at: 2))
            XCTAssertEqual(parser.observation?.task.title, "Example")
        }
    }

    func testHumanFirstLineIsBoundedAndRemainsStableAcrossFollowups() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("user_message", extra: ["message": "  Fix the menu click\nPrivate second line"]))
        XCTAssertEqual(parser.observation?.task.title, "Fix the menu click")
        XCTAssertEqual(parser.observation?.task.status, .running)
        parser.consume(line: event("task_complete", at: 2))
        parser.consume(line: event("task_started", turn: "next", at: 3))
        parser.consume(line: event("user_message", turn: "next", at: 4, extra: ["message": "Now adjust spacing"]))
        XCTAssertEqual(parser.observation?.task.title, "Fix the menu click")
    }

    func testCurrentUserMessageItemSkipsMetadataParts() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("item_completed", extra: ["item": [
            "type": "UserMessage", "content": [
                ["type": "text", "text": "<environment_context>metadata</environment_context>"],
                ["type": "text", "text": "Improve Codex monitoring"]
            ]
        ]]))
        XCTAssertEqual(parser.observation?.task.title, "Improve Codex monitoring")
        XCTAssertEqual(parser.observation?.task.status, .running)
    }

    func testAmbientBrowserContextAloneNeverBecomesTitleOrActivity() {
        for message in [
            "<in-app-browser-context source=\"ambient-ui-state\">\nPrivate browser title\n</in-app-browser-context>",
            "<in-app-browser-context source=\"ambient-ui-state\">\n## My request:\nPrivate browser text",
            "<in-app-browser-context"
        ] {
            var parser = CodexSessionLogParser()
            parser.consume(line: metadata())
            parser.consume(line: event("user_message", extra: ["message": message]))
            XCTAssertNil(parser.observation)
            parser.consume(line: event("task_started", at: 2))
            XCTAssertEqual(parser.observation?.task.title, "Example")
        }
    }

    func testAmbientContextRequestMarkerDoesNotOverrideActualUserRequest() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("user_message", extra: ["message": """
        <in-app-browser-context source="ambient-ui-state">
        ## My request:
        Private browser title
        </in-app-browser-context>
        <environment_context>Private environment</environment_context>
        # Files mentioned by the user:
        Private attachment path
        ## My request:
        Fix the Codex question display
        More private details
        """]))
        XCTAssertEqual(parser.observation?.task.title, "Fix the Codex question display")
        XCTAssertEqual(parser.observation?.task.status, .running)
    }

    func testUserTextAfterAmbientWrapperDoesNotRequireRequestHeading() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("user_message", extra: ["message": """
        <in-app-browser-context source="ambient-ui-state">Private tab</in-app-browser-context>
        Improve the task title
        """]))
        XCTAssertEqual(parser.observation?.task.title, "Improve the task title")
    }

    func testAttachmentOnlyPromptNeverBecomesTitle() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("user_message", extra: ["message": "# Files mentioned by the user:\nPrivate attachment path"]))
        XCTAssertNil(parser.observation)
    }

    func testExplicitRequestPartTakesPrecedenceOverEarlierContextPart() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("item_completed", extra: ["item": [
            "type": "UserMessage", "content": [
                ["type": "text", "text": "Attachment context summary"],
                ["type": "text", "text": "<in-app-browser-context source=\"ambient-ui-state\">Private browser title</in-app-browser-context>"],
                ["type": "input_text", "text": "## My request:\nKeep the question count stable"]
            ]
        ]]))
        XCTAssertEqual(parser.observation?.task.title, "Keep the question count stable")
    }

    func testContinuationKeepsFallbackAndAllowsLaterHumanTitle() {
        for message in ["continue", " CONTINUE ", "继续", "## My request:\ncontinue",
                        "<in-app-browser-context source=\"ambient-ui-state\">Private tab</in-app-browser-context>\ncontinue"] {
            var parser = CodexSessionLogParser()
            parser.consume(line: metadata())
            parser.consume(line: event("user_message", extra: ["message": message]))
            XCTAssertEqual(parser.observation?.task.title, "Example")
            XCTAssertEqual(parser.observation?.task.status, .running)
            parser.consume(line: event("user_message", at: 2, extra: ["message": "Improve monitoring"]))
            XCTAssertEqual(parser.observation?.task.title, "Improve monitoring")
        }
    }

    func testWrappedContinuationDoesNotReplaceExistingHumanTitle() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("user_message", extra: ["message": "Fix the island title"]))
        parser.consume(line: event("user_message", at: 2, extra: ["message": """
        <in-app-browser-context source="ambient-ui-state">Private tab</in-app-browser-context>
        ## My request:
        continue
        """]))
        XCTAssertEqual(parser.observation?.task.title, "Fix the island title")
    }

    func testUserMessageItemContinuationKeepsFallbackInsteadOfLockingTitle() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("item_completed", extra: ["item": [
            "type": "UserMessage", "content": [
                ["type": "text", "text": "<in-app-browser-context source=\"ambient-ui-state\">Private tab</in-app-browser-context>"],
                ["type": "text", "text": "continue"]
            ]
        ]]))
        XCTAssertEqual(parser.observation?.task.title, "Example")
        parser.consume(line: event("user_message", at: 2, extra: ["message": "Fix the actual issue"]))
        XCTAssertEqual(parser.observation?.task.title, "Fix the actual issue")
    }

    func testToolFailureIsActivityNotResponseFailureOrApproval() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("item_completed", at: 2, extra: ["item": [
            "type": "CommandExecution", "status": "failed", "exit_code": 1,
            "command": ["private command"], "stderr": "private error"
        ]]))
        XCTAssertEqual(parser.observation?.task.status, .running)
        XCTAssertEqual(parser.observation?.task.title, "Example")
        XCTAssertNil(parser.observation?.task.waitingMessage)
        parser.consume(line: event("task_failed", at: 3, extra: ["error": "private raw error"]))
        XCTAssertEqual(parser.observation?.task.status, .failed)
        XCTAssertEqual(parser.observation?.task.currentPhase, CodexSessionPhase.responseFailed)
    }

    func testItemActivityRefreshesActualTimeButCannotReopenFinishedTurn() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("task_started", at: 1))
        parser.consume(line: event("item_started", at: 20, extra: ["item": ["type": "McpToolCall"]]))
        XCTAssertEqual(parser.observation?.task.updatedAt, baseDate.addingTimeInterval(20))
        parser.consume(line: event("task_complete", at: 30))
        let expected = parser.observation
        parser.consume(line: event("item_completed", at: 40, extra: ["item": ["type": "AgentMessage"]]))
        XCTAssertEqual(parser.observation, expected)
    }

    func testMalformedUnknownAndOversizedRecordsDoNotMutateTask() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata())
        parser.consume(line: event("task_started", at: 1))
        let expected = parser.observation
        let invalid: [Data] = [
            Data(), Data("{broken".utf8), Data("[]".utf8),
            Data("{\"type\":\"event_msg\",\"timestamp\":\"invalid\",\"payload\":{\"type\":\"task_complete\"}}".utf8),
            event("permission_request", at: 2), event("unknown_future_event", at: 3),
            event("task_complete", turn: "bad\nturn", at: 4),
            event("user_message", at: 5, extra: ["message": String(repeating: "x", count: CodexSessionLogParser.maximumLineBytes)])
        ]
        for record in invalid { parser.consume(line: record) }
        XCTAssertEqual(parser.observation, expected)
    }

    func testTitleRespectsCharacterAndByteCapsIncludingHostileGraphemes() throws {
        for message in [String(repeating: "😀", count: 1_000), "x" + String(repeating: "\u{0301}", count: 5_000)] {
            var parser = CodexSessionLogParser()
            parser.consume(line: metadata())
            parser.consume(line: event("task_started"))
            parser.consume(line: event("user_message", at: 2, extra: ["message": message]))
            let title = try XCTUnwrap(parser.observation?.task.title)
            XCTAssertLessThanOrEqual(title.count, CodexSessionLogParser.maximumTitleCharacters)
            XCTAssertLessThanOrEqual(title.utf8.count, CodexSessionLogParser.maximumTitleBytes)
            XCTAssertFalse(title.isEmpty)
        }
    }

    func testInvalidSessionIDsAndRelativeOrControlPathsAreRejected() {
        for id in ["", " \n ", "bad\nid", String(repeating: "a", count: 257)] {
            var parser = CodexSessionLogParser()
            parser.consume(line: metadata(["id": id]))
            parser.consume(line: event("task_started"))
            XCTAssertNil(parser.observation)
        }
        for cwd in ["relative/path", "/project\nprivate", String(repeating: "/a", count: 3_000)] {
            var parser = CodexSessionLogParser()
            parser.consume(line: metadata(["cwd": cwd]))
            parser.consume(line: event("task_started"))
            XCTAssertEqual(parser.observation?.task.title, "Codex session")
            XCTAssertEqual(parser.observation?.task.taskURL, "")
        }
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata(["session_id": "conflicting-id"]))
        parser.consume(line: event("task_started"))
        XCTAssertNil(parser.observation)
    }
}
