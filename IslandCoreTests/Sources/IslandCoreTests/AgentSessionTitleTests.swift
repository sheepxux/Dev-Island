import Foundation
import XCTest
@testable import IslandCore

/// A live session is titled by the name the user gave it, or by the first
/// line of the first prompt the user wrote. The title lives in memory only.
final class AgentSessionTitleTests: XCTestCase {
    func testThePromptsFirstLineTitlesTheSession() {
        XCTAssertEqual(AgentSessionTitle(prompt: "\n\n  Fix the login   bug\nIt happens on Safari only.")?.text,
                       "Fix the login bug")
        XCTAssertEqual(AgentSessionTitle(prompt: "Fix it")?.origin, .prompt)
    }

    func testPastedBlocksAreSkipped() {
        let prompt = """
        <pasted_content id="a1">
        Traceback (most recent call last):
          File "app.py", line 3
        </pasted_content id="a1">
        Why does this crash on start?
        """
        XCTAssertEqual(AgentSessionTitle(prompt: prompt)?.text, "Why does this crash on start?")
        XCTAssertNil(AgentSessionTitle(prompt: "<pasted_content id=\"b\">\nonly a paste\n</pasted_content id=\"b\">"))
    }

    func testPromptsTheAgentWroteOrThatSayNothingGiveNoTitle() {
        XCTAssertNil(AgentSessionTitle(prompt: "<task-notification>\nBackground task finished\n</task-notification>"))
        XCTAssertNil(AgentSessionTitle(prompt: "/compact"))
        XCTAssertNil(AgentSessionTitle(prompt: "continue"))
        XCTAssertNil(AgentSessionTitle(prompt: "继续"))
        XCTAssertNil(AgentSessionTitle(prompt: "   \n\t"))
        XCTAssertNil(AgentSessionTitle(prompt: nil))
        XCTAssertEqual(AgentSessionTitle(prompt: "/review the auth module")?.text, "/review the auth module",
                       "a command with words of its own still says what the session is for")
    }

    func testHiddenAndDirectionalCharactersCannotReshapeTheTitle() {
        XCTAssertEqual(AgentSessionTitle(prompt: "Fix\u{202E}gol\u{200B} login")?.text, "Fix gol login")
        XCTAssertEqual(AgentSessionTitle(named: "auth\u{0007}refactor")?.text, "auth refactor")
    }

    func testLongTitlesEndInAnEllipsisWithinTheirBudget() throws {
        let long = String(repeating: "word ", count: 40)
        let title = try XCTUnwrap(AgentSessionTitle(prompt: long)?.text)
        XCTAssertTrue(title.hasSuffix("…"))
        XCTAssertLessThanOrEqual(title.count, AgentSessionTitle.maximumCharacters)
        XCTAssertLessThanOrEqual(title.utf8.count, AgentSessionTitle.maximumUTF8Bytes)

        let wide = try XCTUnwrap(AgentSessionTitle(prompt: String(repeating: "修", count: 200))?.text)
        XCTAssertLessThanOrEqual(wide.count, AgentSessionTitle.maximumCharacters)
        XCTAssertLessThanOrEqual(wide.utf8.count, AgentSessionTitle.maximumUTF8Bytes)

        let exact = String(repeating: "a", count: AgentSessionTitle.maximumCharacters)
        XCTAssertEqual(AgentSessionTitle(prompt: exact)?.text, exact, "a title that fits is never cut")
    }

    func testOnlyTheStartOfAHugePromptIsRead() {
        let buried = String(repeating: "\n", count: AgentSessionTitle.maximumScannedUTF8Bytes + 10) + "late text"
        XCTAssertNil(AgentSessionTitle(prompt: buried))
        let huge = "Summarize this log\n" + String(repeating: "x", count: 2_000_000)
        XCTAssertEqual(AgentSessionTitle(prompt: huge)?.text, "Summarize this log")
    }

    func testALineTheScanLimitCutsThroughNeverBecomesTheTitle() throws {
        let limit = AgentSessionTitle.maximumScannedUTF8Bytes
        let open = "<pasted_content id=\"p\">\n", close = "\n</pasted_content id=\"p\">\n"
        for question in ["修复登录页面的错误", "Fix the login page error"] {
            for slack in 1...6 {
                let filler = String(repeating: "x", count: limit - open.utf8.count - close.utf8.count - slack)
                let title = AgentSessionTitle(prompt: open + filler + close + question)
                XCTAssertNil(title, "a fragment of “\(question)” (\(slack) bytes kept) must not title the session")
            }
        }

        // A whole line before the cut still titles the session.
        XCTAssertEqual(AgentSessionTitle(prompt: "Summarize this\n" + String(repeating: "y", count: limit * 2))?.text,
                       "Summarize this")
        // One enormous line is its own title: cut between characters, with an ellipsis.
        let single = try XCTUnwrap(AgentSessionTitle(prompt: String(repeating: "修", count: limit))?.text)
        XCTAssertTrue(single.hasSuffix("…"))
        XCTAssertFalse(single.contains("\u{FFFD}"))
        XCTAssertLessThanOrEqual(single.count, AgentSessionTitle.maximumCharacters)
    }

    func testANameReplacesAnythingAndAPromptOnlyFillsAGap() throws {
        let first = try XCTUnwrap(AgentSessionTitle(prompt: "Fix the login bug"))
        let second = try XCTUnwrap(AgentSessionTitle(prompt: "Now add a test"))
        let named = try XCTUnwrap(AgentSessionTitle(named: "auth-refactor"))

        XCTAssertEqual(AgentSessionTitle.merging(nil, with: first), first)
        XCTAssertEqual(AgentSessionTitle.merging(first, with: second), first, "rows do not retitle every turn")
        XCTAssertEqual(AgentSessionTitle.merging(first, with: named), named)
        XCTAssertEqual(AgentSessionTitle.merging(named, with: second), named)
        XCTAssertEqual(AgentSessionTitle.merging(named, with: nil), named)
    }
}

/// End to end through Claude Code's decoder and the shared connector.
final class ClaudeSessionTitleConnectorTests: XCTestCase {
    private let session = "22222222-2222-4222-8222-222222222222"

    private func event(_ json: String) -> LocalAgentEvent? {
        LocalAgentDescriptor.claudeCode.decodeEvent(Data(json.utf8))
    }

    private func apply(_ connector: LocalAgentConnector, _ json: String) async -> AgentTask? {
        await connector.apply(event(json)).first { $0.id == session }
    }

    private func applied(_ connector: LocalAgentConnector, _ json: String,
                         file: StaticString = #filePath, line: UInt = #line) async throws -> AgentTask {
        let task = await apply(connector, json)
        return try XCTUnwrap(task, file: file, line: line)
    }

    func testTheFirstPromptTitlesTheLiveSessionAndLaterOnesDoNot() async throws {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await apply(connector, #"{"hook_event_name":"SessionStart","session_id":"\#(session)","cwd":"/Users/dev/app","source":"startup"}"#)
        var task = try await applied(connector,
            #"{"hook_event_name":"UserPromptSubmit","session_id":"\#(session)","cwd":"/Users/dev/app","prompt":"Fix the login bug\nDetails follow"}"#)
        XCTAssertEqual(task.title, "app", "the stored title keeps naming the project")
        XCTAssertEqual(task.sessionTitle?.text, "Fix the login bug")

        task = try await applied(connector,
            #"{"hook_event_name":"PreToolUse","session_id":"\#(session)","tool_name":"Read","tool_input":{"file_path":"/Users/dev/app/a.swift"}}"#)
        XCTAssertEqual(task.sessionTitle?.text, "Fix the login bug")
        task = try await applied(connector, #"{"hook_event_name":"Stop","session_id":"\#(session)"}"#)
        XCTAssertEqual(task.sessionTitle?.text, "Fix the login bug", "a finished turn keeps its title")
        task = try await applied(connector,
            #"{"hook_event_name":"UserPromptSubmit","session_id":"\#(session)","prompt":"Now add a test"}"#)
        XCTAssertEqual(task.sessionTitle?.text, "Fix the login bug")
    }

    func testANameTheUserGaveTheSessionWins() async throws {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await apply(connector, #"{"hook_event_name":"UserPromptSubmit","session_id":"\#(session)","prompt":"Fix the login bug"}"#)
        let task = try await applied(connector,
            #"{"hook_event_name":"UserPromptSubmit","session_id":"\#(session)","prompt":"go","session_title":"auth-refactor"}"#)
        XCTAssertEqual(task.sessionTitle, AgentSessionTitle(named: "auth-refactor"))

        let resumed = LocalAgentConnector(descriptor: .claudeCode)
        let start = try await applied(resumed,
            #"{"hook_event_name":"SessionStart","session_id":"\#(session)","source":"resume","session_title":"auth-refactor"}"#)
        XCTAssertEqual(start.sessionTitle?.text, "auth-refactor")
    }

    func testAMalformedPromptNeverDropsTheEvent() async throws {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let task = try await applied(connector,
            #"{"hook_event_name":"UserPromptSubmit","session_id":"\#(session)","prompt":42,"session_title":{"x":1}}"#)
        XCTAssertEqual(task.status, .running)
        XCTAssertNil(task.sessionTitle)
    }

    func testASubagentsPromptNeverTitlesItsOwner() async throws {
        XCTAssertNil(event(#"{"hook_event_name":"UserPromptSubmit","session_id":"\#(session)","agent_id":"child-1","prompt":"Search the repo"}"#)?.sessionTitle)
    }

    func testTheTitleNeverEntersPersistedTaskData() async throws {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let task = try await applied(connector,
            #"{"hook_event_name":"UserPromptSubmit","session_id":"\#(session)","cwd":"/Users/dev/app","prompt":"secret-sentinel-prompt"}"#)
        XCTAssertNotNil(task.sessionTitle)
        let encoded = String(decoding: try JSONEncoder().encode(task), as: UTF8.self)
        XCTAssertFalse(encoded.contains("secret-sentinel-prompt"))
        XCTAssertFalse(encoded.contains("sessionTitle"))
    }
}
