import Foundation
import XCTest
@testable import IslandCore

/// The Claude Code tool-activity pipeline: lenient payload decoding, the
/// display line, the connector's transient `currentActivity`, and the
/// guarantee that none of it reaches Codable or SQLite history.
final class ClaudeToolActivityTests: XCTestCase {

    // MARK: - Decoding

    private func decode(_ json: String) throws -> ClaudeCodeEvent {
        try XCTUnwrap(LocalAgentDescriptor.decodePayload(Data(json.utf8)) as ClaudeCodeEvent?)
    }

    private func normalized(_ json: String) throws -> LocalAgentEvent {
        try XCTUnwrap(LocalAgentDescriptor.claudeCode.decodeEvent(Data(json.utf8)))
    }

    func testPreToolUseReadBecomesStartedActivity() throws {
        let event = try normalized("""
        {"session_id":"s1","cwd":"/Users/dev/Proj","hook_event_name":"PreToolUse","tool_name":"Read",
         "tool_input":{"file_path":"/Users/dev/Proj/app/components/app-sidebar.tsx","limit":200}}
        """)
        XCTAssertEqual(event.action, .running)
        let activity = try XCTUnwrap(event.toolActivity)
        XCTAssertEqual(activity.tool, "Read")
        XCTAssertEqual(activity.subject, "app-sidebar.tsx")
        XCTAssertNil(activity.detail, "line counts are only known after the call")
        XCTAssertEqual(activity.stage, .started)
        XCTAssertEqual(activity.summary, "Read app-sidebar.tsx")
        XCTAssertFalse(activity.summary.contains("/Users"), "directories never reach the island")
    }

    func testPostToolUseReadCarriesLineCount() throws {
        let event = try normalized("""
        {"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"Read",
         "tool_input":{"file_path":"/w/src/sidebar.tsx"},
         "tool_response":{"type":"text","file":{"filePath":"/w/src/sidebar.tsx","content":"…","numLines":741,"startLine":1,"totalLines":741}}}
        """)
        XCTAssertEqual(event.action, .running)
        let activity = try XCTUnwrap(event.toolActivity)
        XCTAssertEqual(activity.stage, .finished)
        XCTAssertEqual(activity.summary, "Read sidebar.tsx · 741 lines")
    }

    func testEditPatchCountsAndWriteLineCount() throws {
        let edit = try normalized("""
        {"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"Edit",
         "tool_input":{"file_path":"/w/Foo.swift","old_string":"a","new_string":"b"},
         "tool_response":{"filePath":"/w/Foo.swift","structuredPatch":[{"oldStart":1,"oldLines":3,"newStart":1,"newLines":5,
           "lines":[" context","-old","+new one","+new two","+new three"," context"]}]}}
        """)
        XCTAssertEqual(edit.toolActivity?.summary, "Edit Foo.swift · +3 −1")

        let write = try normalized("""
        {"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Write",
         "tool_input":{"file_path":"/w/notes.md","content":"one\\ntwo\\nthree\\n"}}
        """)
        XCTAssertEqual(write.toolActivity?.summary, "Write notes.md · 3 lines")
        XCTAssertEqual(ClaudeToolActivityPresentation.lineCount(""), 0)
        XCTAssertEqual(ClaudeToolActivityPresentation.lineCount("single"), 1)
    }

    func testBashPrefersDescriptionOverCommandAndStringResponsesAreTolerated() throws {
        let described = try normalized("""
        {"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"Bash",
         "tool_input":{"command":"npm test -- --watch=false","description":"Run unit tests"},
         "tool_response":"plain text output"}
        """)
        XCTAssertEqual(described.action, .running)
        XCTAssertEqual(described.toolActivity?.summary, "Bash Run unit tests")

        let bare = try normalized("""
        {"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash",
         "tool_input":{"command":"git status\\n&& git diff"}}
        """)
        XCTAssertEqual(bare.toolActivity?.summary, "Bash git status", "only the first line is shown")

        let interrupted = try normalized("""
        {"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"Bash",
         "tool_input":{"command":"sleep 100"},
         "tool_response":{"stdout":"","stderr":"","interrupted":true,"isImage":false}}
        """)
        XCTAssertEqual(interrupted.toolActivity?.summary, "Bash sleep 100 · interrupted")
    }

    func testSearchToolsReportMatchesFilesAndQueries() throws {
        let grep = try normalized("""
        {"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"Grep",
         "tool_input":{"pattern":"currentActivity","path":"/w"},
         "tool_response":{"mode":"content","numFiles":3,"filenames":["a","b","c"],"content":"…","numLines":12}}
        """)
        XCTAssertEqual(grep.toolActivity?.summary, "Grep currentActivity · 12 matches")

        let grepFiles = try normalized("""
        {"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"Grep",
         "tool_input":{"pattern":"TODO"},
         "tool_response":{"mode":"files_with_matches","numFiles":1,"filenames":["a"]}}
        """)
        XCTAssertEqual(grepFiles.toolActivity?.summary, "Grep TODO · 1 file")

        let glob = try normalized("""
        {"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"Glob",
         "tool_input":{"pattern":"**/*.swift"},
         "tool_response":{"durationMs":4,"numFiles":30,"filenames":[],"truncated":false}}
        """)
        XCTAssertEqual(glob.toolActivity?.summary, "Glob **/*.swift · 30 files")

        let fetch = try normalized("""
        {"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"WebFetch",
         "tool_input":{"url":"https://code.claude.com/docs/en/hooks#askuserquestion","prompt":"summarize"}}
        """)
        XCTAssertEqual(fetch.toolActivity?.summary, "WebFetch code.claude.com")

        let search = try normalized("""
        {"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"WebSearch","tool_input":{"query":"swift actors"}}
        """)
        XCTAssertEqual(search.toolActivity?.summary, "WebSearch swift actors")

        let task = try normalized("""
        {"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Task",
         "tool_input":{"description":"Explore codebase","prompt":"…","subagent_type":"Explore"}}
        """)
        XCTAssertEqual(task.toolActivity?.summary, "Task Explore codebase")
    }

    func testMCPToolsUseTheDisplayNameAndUnknownInputsStayGeneric() throws {
        let mcp = try normalized("""
        {"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"mcp__github__search_issues",
         "tool_input":{"owner":"anthropics","repo":"claude-code","query":"hooks"}}
        """)
        XCTAssertEqual(mcp.toolActivity?.summary, "github: search_issues hooks")

        let opaque = try normalized("""
        {"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"TodoWrite",
         "tool_input":{"todos":[{"content":"x","status":"pending"}]},"tool_response":[{"type":"text","text":"ok"}]}
        """)
        XCTAssertEqual(opaque.action, .running)
        XCTAssertEqual(opaque.toolActivity?.summary, "TodoWrite")
    }

    func testMalformedFieldTypesDoNotDropTheEvent() throws {
        let event = try normalized("""
        {"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Read",
         "tool_input":{"file_path":12,"content":["not","a","string"]}}
        """)
        XCTAssertEqual(event.action, .running)
        XCTAssertEqual(event.toolActivity?.summary, "Read")

        let scalarInput = try normalized("""
        {"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"Read","tool_input":"nope","tool_response":42}
        """)
        XCTAssertEqual(scalarInput.toolActivity?.summary, "Read")
    }

    func testIslandAnsweredToolsNeverBecomeActivity() throws {
        let question = try normalized("""
        {"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"AskUserQuestion",
         "tool_input":{"questions":[{"question":"Q?","header":"H","options":[{"label":"A"}]}]}}
        """)
        XCTAssertEqual(question.action, .ignored, "the synchronous matcher-scoped hook owns the decision")
        XCTAssertNil(question.toolActivity)

        let plan = try normalized("""
        {"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"ExitPlanMode","tool_input":{"plan":"# Plan"}}
        """)
        XCTAssertEqual(plan.action, .ignored)

        let answered = try normalized("""
        {"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"AskUserQuestion",
         "tool_input":{"questions":[]},"tool_response":{"questions":[],"answers":{}}}
        """)
        XCTAssertEqual(answered.action, .running, "Claude resumes once the question is answered")
        XCTAssertNil(answered.toolActivity)
    }

    func testToolEventsWithoutToolNameOrFromSubagentsAreIgnored() throws {
        let nameless = try normalized("""
        {"session_id":"s1","hook_event_name":"PreToolUse","tool_input":{"file_path":"/w/a"}}
        """)
        XCTAssertEqual(nameless.action, .ignored)

        let child = try normalized("""
        {"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Read","agent_id":"child-1","agent_type":"Explore",
         "tool_input":{"file_path":"/w/a.swift"}}
        """)
        XCTAssertEqual(child.action, .ignored, "a subagent's tool must not repaint the owner's line")
    }

    func testFragmentsAreBoundedAndNormalized() throws {
        let longName = String(repeating: "é", count: 500) + ".swift"
        let activity = try XCTUnwrap(ClaudeToolActivityPresentation.activity(
            toolName: "Read",
            input: ClaudeToolInputSummary(filePath: "/w/" + longName),
            response: nil, stage: .started
        ))
        let subject = try XCTUnwrap(activity.subject)
        XCTAssertLessThanOrEqual(subject.count, AgentToolActivity.maximumSubjectCharacters)
        XCTAssertLessThanOrEqual(subject.utf8.count, AgentToolActivity.maximumSubjectBytes)

        let noisy = try XCTUnwrap(ClaudeToolActivityPresentation.activity(
            toolName: "Bash",
            input: ClaudeToolInputSummary(description: "  Run\t\u{07}the\n\n tests  "),
            response: nil, stage: .started
        ))
        XCTAssertEqual(noisy.subject, "Run the tests")
        XCTAssertNil(AgentToolActivity(tool: "   ", stage: .started))
        XCTAssertNil(AgentToolActivity(tool: "Read", subject: "\n", stage: .started)?.subject)
    }

    // MARK: - Connector state

    private func claude(
        _ kind: ClaudeCodeEvent.Kind, tool: String? = nil,
        input: ClaudeToolInputSummary? = nil, response: ClaudeToolResponseSummary? = nil
    ) -> ClaudeCodeEvent {
        ClaudeCodeEvent(hookEventName: kind, sessionId: "s1", cwd: "/Users/dev/Proj",
                        toolName: tool, toolInput: input, toolResponse: response)
    }

    func testConnectorTracksActivityWhileRunningAndClearsItAtTurnBoundaries() async throws {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let now = Date(timeIntervalSince1970: 1_000)
        _ = await connector.apply(claude(.sessionStart), now: now)

        var tasks = await connector.apply(
            claude(.preToolUse, tool: "Read", input: .init(filePath: "/w/a.swift")), now: now + 1)
        XCTAssertEqual(tasks[0].status, .running)
        XCTAssertEqual(tasks[0].currentActivity?.summary, "Read a.swift")
        XCTAssertEqual(tasks[0].updatedAt, now + 1)

        tasks = await connector.apply(
            claude(.postToolUse, tool: "Read", input: .init(filePath: "/w/a.swift"),
                   response: .init(lineCount: 12)), now: now + 2)
        XCTAssertEqual(tasks[0].currentActivity?.summary, "Read a.swift · 12 lines")
        XCTAssertEqual(tasks[0].currentActivity?.stage, .finished)

        // A permission prompt keeps the tool that triggered it visible.
        tasks = await connector.apply(claude(.permissionRequest, tool: "Bash"), now: now + 3)
        XCTAssertEqual(tasks[0].status, .waiting)
        XCTAssertEqual(tasks[0].currentActivity?.summary, "Read a.swift · 12 lines")

        tasks = await connector.apply(
            claude(.postToolUse, tool: "Bash", input: .init(command: "swift test")), now: now + 4)
        XCTAssertEqual(tasks[0].status, .running)
        XCTAssertEqual(tasks[0].currentActivity?.summary, "Bash swift test")

        tasks = await connector.apply(claude(.stop), now: now + 5)
        XCTAssertEqual(tasks[0].status, .completed)
        XCTAssertNil(tasks[0].currentActivity)

        tasks = await connector.apply(
            claude(.preToolUse, tool: "Edit", input: .init(filePath: "/w/b.swift")), now: now + 6)
        XCTAssertEqual(tasks[0].currentActivity?.summary, "Edit b.swift")
        tasks = await connector.apply(claude(.userPromptSubmit), now: now + 7)
        XCTAssertNil(tasks[0].currentActivity, "a new prompt starts with no tool")

        tasks = await connector.apply(
            claude(.preToolUse, tool: "Edit", input: .init(filePath: "/w/b.swift")), now: now + 8)
        XCTAssertNotNil(tasks[0].currentActivity)
        tasks = await connector.apply(claude(.stopFailure), now: now + 9)
        XCTAssertEqual(tasks[0].status, .failed)
        XCTAssertNil(tasks[0].currentActivity)
    }

    func testReceiptFlagsActivityOnlyRefreshesButNotStatusChanges() async throws {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let now = Date(timeIntervalSince1970: 1_000)
        let read = claude(.preToolUse, tool: "Read", input: .init(filePath: "/w/a.swift")).normalized

        // The first tool call of an unknown session creates it: a real change.
        var receipt = await connector.applyWithReceipt(read, now: now)
        XCTAssertTrue(receipt.acceptedMutation)
        XCTAssertFalse(receipt.isActivityRefresh)

        receipt = await connector.applyWithReceipt(read, now: now + 1)
        XCTAssertTrue(receipt.acceptedMutation)
        XCTAssertTrue(receipt.isActivityRefresh)

        receipt = await connector.applyWithReceipt(claude(.permissionRequest, tool: "Bash").normalized, now: now + 2)
        XCTAssertFalse(receipt.isActivityRefresh)
        // Resuming from waiting is a status change even though it carries a tool.
        receipt = await connector.applyWithReceipt(read, now: now + 3)
        XCTAssertTrue(receipt.acceptedMutation)
        XCTAssertFalse(receipt.isActivityRefresh)

        receipt = await connector.applyWithReceipt(claude(.userPromptSubmit).normalized, now: now + 4)
        XCTAssertFalse(receipt.isActivityRefresh, "a prompt without a tool is a turn boundary")
        receipt = await connector.applyWithReceipt(claude(.stop).normalized, now: now + 5)
        XCTAssertFalse(receipt.isActivityRefresh)
        receipt = await connector.applyWithReceipt(nil, now: now + 6)
        XCTAssertFalse(receipt.isActivityRefresh)
    }

    // MARK: - Transience

    func testCurrentActivityIsNotCodable() throws {
        var task = AgentTask(
            id: "s1", source: "claude-code", title: "Proj", status: .running,
            createdAt: Date(timeIntervalSince1970: 1), updatedAt: Date(timeIntervalSince1970: 2),
            taskURL: "file:///Users/dev/Proj/"
        )
        task.currentActivity = AgentToolActivity(tool: "Read", subject: "secret-plan.md", detail: "9 lines", stage: .finished)

        let data = try JSONEncoder().encode(task)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("secret-plan"))
        XCTAssertFalse(json.contains("currentActivity"))
        let decoded = try JSONDecoder().decode(AgentTask.self, from: data)
        XCTAssertNil(decoded.currentActivity)
        XCTAssertEqual(decoded.id, task.id)
    }

    func testCurrentActivityIsNeverPersistedToHistory() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("dev-island-private-activity-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SQLiteStore(databaseURL: directory.appendingPathComponent("tasks.sqlite"))
        var live = AgentTask(
            id: "s1", source: "claude-code", title: "Proj", status: .running,
            createdAt: Date(timeIntervalSince1970: 1), updatedAt: Date(timeIntervalSince1970: 2),
            taskURL: "file:///Users/dev/Proj/"
        )
        live.currentActivity = AgentToolActivity(tool: "Edit", subject: "payroll.csv", stage: .started)

        try await store.open()
        try await store.insertOrReplace(task: live)
        let page = try await store.loadTaskHistory(limit: 200)
        XCTAssertEqual(page.tasks.first?.identity, live.identity)
        XCTAssertNil(page.tasks.first?.currentActivity)

        let bytes = try Data(contentsOf: directory.appendingPathComponent("tasks.sqlite"))
        XCTAssertNil(bytes.range(of: Data("payroll".utf8)), "file names must not reach the database file")
    }

    // MARK: - Publish throttle

    func testThrottlePublishesLeadingEdgeThenOneTrailingFlushPerWindow() {
        var throttle = LocalActivityPublishThrottle(minimumInterval: 0.25)
        let start = Date(timeIntervalSince1970: 10)
        XCTAssertEqual(throttle.activityRefresh(source: "claude-code", now: start), .publishNow)
        XCTAssertEqual(
            throttle.activityRefresh(source: "claude-code", now: start + 0.05),
            .schedule(flushAt: start + 0.25)
        )
        XCTAssertEqual(throttle.activityRefresh(source: "claude-code", now: start + 0.10), .pending)
        XCTAssertEqual(throttle.activityRefresh(source: "claude-code", now: start + 0.20), .pending)
        XCTAssertTrue(throttle.hasPendingFlush(source: "claude-code"))

        // Sources are independent: another agent's burst is paced on its own.
        XCTAssertEqual(throttle.activityRefresh(source: "codex", now: start + 0.10), .publishNow)

        throttle.didPublish(source: "claude-code", now: start + 0.25)
        XCTAssertFalse(throttle.hasPendingFlush(source: "claude-code"))
        XCTAssertEqual(
            throttle.activityRefresh(source: "claude-code", now: start + 0.30),
            .schedule(flushAt: start + 0.50)
        )
        XCTAssertEqual(throttle.activityRefresh(source: "claude-code", now: start + 2), .pending,
                       "a late refresh still rides the scheduled flush")
        throttle.didPublish(source: "claude-code", now: start + 2)
        XCTAssertEqual(throttle.activityRefresh(source: "claude-code", now: start + 3), .publishNow)
    }

    func testStatusChangePublishSupersedesPendingFlush() {
        var throttle = LocalActivityPublishThrottle(minimumInterval: 0.25)
        let start = Date(timeIntervalSince1970: 10)
        XCTAssertEqual(throttle.activityRefresh(source: "claude-code", now: start), .publishNow)
        XCTAssertEqual(throttle.activityRefresh(source: "claude-code", now: start + 0.1), .schedule(flushAt: start + 0.25))
        // A waiting/completed event publishes immediately with the latest
        // activity already inside the snapshot, so the flush is redundant.
        throttle.didPublish(source: "claude-code", now: start + 0.12)
        XCTAssertFalse(throttle.hasPendingFlush(source: "claude-code"))
        XCTAssertEqual(throttle.activityRefresh(source: "claude-code", now: start + 0.2), .schedule(flushAt: start + 0.37))
        throttle.reset(source: "claude-code")
        XCTAssertEqual(throttle.activityRefresh(source: "claude-code", now: start + 0.21), .publishNow)
    }

    func testBurstOfTwentyRefreshesPerSecondPublishesAtMostFiveTimes() {
        var throttle = LocalActivityPublishThrottle()
        let start = Date(timeIntervalSince1970: 10)
        var publishes = 0
        var flushes: [Date] = []
        for step in 0..<20 {
            let now = start + Double(step) * 0.05
            if let due = flushes.first, due <= now {
                flushes.removeFirst()
                throttle.didPublish(source: "claude-code", now: due)
                publishes += 1
            }
            switch throttle.activityRefresh(source: "claude-code", now: now) {
            case .publishNow: publishes += 1
            case .schedule(let flushAt): flushes.append(flushAt)
            case .pending: break
            }
        }
        publishes += flushes.count
        XCTAssertLessThanOrEqual(publishes, 5)
        XCTAssertGreaterThanOrEqual(publishes, 4)
    }
}
