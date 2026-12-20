import XCTest
import Foundation
@testable import IslandCore

final class ClaudeCodeConnectorTests: XCTestCase {

    // MARK: - Event decoding (same decoder config as LocalHookServer)

    private func decode(_ json: String) throws -> ClaudeCodeEvent {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(ClaudeCodeEvent.self, from: Data(json.utf8))
    }

    func testDecodeSessionStart() throws {
        let event = try decode("""
        {"session_id":"s1","transcript_path":"/tmp/t.jsonl","cwd":"/Users/dev/Proj","hook_event_name":"SessionStart"}
        """)
        XCTAssertEqual(event.hookEventName, .sessionStart)
        XCTAssertEqual(event.sessionId, "s1")
        XCTAssertEqual(event.cwd, "/Users/dev/Proj")
    }

    func testDecodeNotificationWithType() throws {
        let event = try decode("""
        {"session_id":"s1","hook_event_name":"Notification","message":"Claude needs permission to run Bash","notification_type":"permission_prompt"}
        """)
        XCTAssertEqual(event.hookEventName, .notification)
        XCTAssertEqual(event.notificationType, "permission_prompt")
        XCTAssertEqual(event.message, "Claude needs permission to run Bash")
    }

    func testDecodePermissionRequestWithToolName() throws {
        let event = try decode("""
        {"session_id":"s1","cwd":"/Users/dev/Proj","hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"pwd"}}
        """)
        XCTAssertEqual(event.hookEventName, .permissionRequest)
        XCTAssertEqual(event.toolName, "Bash")
    }

    func testDecodeUnknownEventFails() {
        XCTAssertThrowsError(try decode("""
        {"session_id":"s1","hook_event_name":"PostToolUseFailure"}
        """))
    }

    func testMCPWaitingMessageUsesDisplayNameWhileDecodedToolRemainsOriginal() async throws {
        for (raw, display) in [
            ("mcp__github__search", "github: search"),
            ("mcp__My_server-2.0__read_file", "My_server-2.0: read_file"),
            ("mcp__server___tool", "mcp__server___tool"),
            ("mcp__服务__tool", "mcp__服务__tool"),
        ] {
            let data = try JSONSerialization.data(withJSONObject: [
                "session_id": "mcp-session", "hook_event_name": "PermissionRequest", "tool_name": raw,
            ])
            let decoded = try decode(String(decoding: data, as: UTF8.self))
            let connector = LocalAgentConnector(descriptor: .claudeCode)
            let tasks = await connector.apply(decoded)
            XCTAssertEqual(decoded.toolName, raw)
            XCTAssertEqual(tasks.first?.id, "mcp-session")
            XCTAssertEqual(tasks.first?.status, .waiting)
            XCTAssertEqual(tasks.first?.waitingMessage, "Approval needed: \(display)")
        }
    }

    func testLongMCPWaitingMessageKeepsExistingBoundsAndRawName() async {
        let raw = "mcp__server__" + String(repeating: "x", count: 5_000)
        let decoded = event(.permissionRequest, toolName: raw)
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let tasks = await connector.apply(decoded)
        XCTAssertEqual(decoded.toolName, raw)
        XCTAssertTrue(tasks.first?.waitingMessage?.hasPrefix("Approval needed: server: ") == true)
        XCTAssertEqual(tasks.first?.waitingMessage?.count, LocalAgentEvent.maximumMessageCharacters)
        XCTAssertLessThanOrEqual(tasks.first?.waitingMessage?.utf8.count ?? 0, LocalAgentEvent.maximumMessageBytes)
    }

    // MARK: - Lifecycle mapping

    private func event(
        _ kind: ClaudeCodeEvent.Kind,
        session: String = "s1",
        cwd: String? = "/Users/dev/Proj",
        message: String? = nil,
        type: String? = nil,
        toolName: String? = nil
    ) -> ClaudeCodeEvent {
        ClaudeCodeEvent(
            hookEventName: kind, sessionId: session, cwd: cwd,
            message: message, notificationType: type, toolName: toolName)
    }

    func testSessionLifecycle() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)

        var tasks = await connector.apply(event(.sessionStart))
        XCTAssertEqual(tasks.count, 1)
        XCTAssertEqual(tasks[0].id, "s1")
        XCTAssertEqual(tasks[0].source, "claude-code")
        XCTAssertEqual(tasks[0].status, .running)
        XCTAssertEqual(tasks[0].title, "Proj")
        XCTAssertEqual(tasks[0].taskURL, "file:///Users/dev/Proj/")

        tasks = await connector.apply(event(.permissionRequest, toolName: "Bash"))
        XCTAssertEqual(tasks[0].status, .waiting)
        XCTAssertEqual(tasks[0].waitingMessage, "Approval needed: Bash")

        tasks = await connector.apply(event(.userPromptSubmit))
        XCTAssertEqual(tasks[0].status, .running)

        tasks = await connector.apply(
            event(.notification, message: "Needs permission", type: "permission_prompt"))
        XCTAssertEqual(tasks[0].status, .waiting)
        XCTAssertEqual(tasks[0].waitingMessage, "Needs permission")

        tasks = await connector.apply(event(.userPromptSubmit))
        XCTAssertEqual(tasks[0].status, .running)
        XCTAssertNil(tasks[0].waitingMessage)

        tasks = await connector.apply(event(.stop))
        XCTAssertEqual(tasks[0].status, .completed)

        tasks = await connector.apply(event(.sessionEnd))
        XCTAssertTrue(tasks.isEmpty)
    }

    // MARK: - Compaction

    func testASessionStartAfterCompactionIsDecodedWithItsSource() throws {
        let event = try decode("""
        {"session_id":"s1","cwd":"/Users/dev/Proj","hook_event_name":"SessionStart","source":"compact"}
        """)
        XCTAssertEqual(event.hookEventName, .sessionStart)
        guard case .ignored? = event.normalized?.action else {
            return XCTFail("a session restarted by a compaction changes nothing")
        }
        // Every other reason still starts it, and so does a version of
        // Claude Code that does not say why.
        for source in ["startup", "resume", "clear", "fork"] {
            let started = try decode("""
            {"session_id":"s1","hook_event_name":"SessionStart","source":"\(source)"}
            """)
            guard case .running? = started.normalized?.action else { return XCTFail(source) }
        }
        let unnamed = try decode("""
        {"session_id":"s1","hook_event_name":"SessionStart"}
        """)
        guard case .running? = unnamed.normalized?.action else { return XCTFail("no source") }
        // A source that is not a string never drops the event.
        let odd = try decode("""
        {"session_id":"s1","hook_event_name":"SessionStart","source":7}
        """)
        guard case .running? = odd.normalized?.action else { return XCTFail("odd source") }
    }

    func testAnIdleSessionStaysIdleWhenClaudeCompactsIt() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(event(.userPromptSubmit))
        var tasks = await connector.apply(event(.stop))
        XCTAssertEqual(tasks[0].status, .completed)

        // Idle compaction, or `/compact` typed at the prompt.
        tasks = await connector.apply(compacted())
        XCTAssertEqual(tasks.count, 1)
        XCTAssertEqual(tasks[0].status, .completed, "it used to go back to running and stay there")
    }

    func testACompactionInTheMiddleOfATurnLeavesItRunningOrWaiting() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        var tasks = await connector.apply(event(.userPromptSubmit))
        tasks = await connector.apply(compacted())
        XCTAssertEqual(tasks[0].status, .running)

        tasks = await connector.apply(
            event(.notification, message: "Needs permission", type: "permission_prompt"))
        XCTAssertEqual(tasks[0].status, .waiting)
        tasks = await connector.apply(compacted())
        XCTAssertEqual(tasks[0].status, .waiting, "a request that is still open is still open")
        XCTAssertEqual(tasks[0].waitingMessage, "Needs permission")
    }

    func testACompactionNeverBringsBackASessionTheIslandNoLongerShows() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let tasks = await connector.apply(compacted())
        XCTAssertTrue(tasks.isEmpty)
    }

    func testPreCompactIsDecodedWithoutTheInstructionsTypedAfterIt() throws {
        let event = try decode("""
        {"session_id":"s1","cwd":"/Users/dev/Proj","hook_event_name":"PreCompact","trigger":"manual","custom_instructions":"keep the part about the release"}
        """)
        XCTAssertEqual(event.hookEventName, .preCompact)
        let normalized = try XCTUnwrap(event.normalized)
        XCTAssertEqual(normalized.compaction, .started)
        guard case .ignored = normalized.action else { return XCTFail("compaction is not a turn") }
        XCTAssertNil(normalized.latestPrompt)
        XCTAssertNil(normalized.sessionTitle)
        XCTAssertFalse(String(describing: normalized).contains("release"), "what was typed after /compact is not kept")
        // Its end is the session starting again.
        XCTAssertEqual(compacted().normalized?.compaction, .finished)
        XCTAssertNil(self.event(.userPromptSubmit).normalized?.compaction)
    }

    func testCompactingIsShownOnTheSessionWithoutChangingWhatItIsDoing() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        _ = await connector.apply(event(.userPromptSubmit).normalized, now: start)

        var tasks = await connector.apply(event(.preCompact).normalized, now: start.addingTimeInterval(40))
        XCTAssertEqual(tasks[0].status, .running)
        XCTAssertEqual(tasks[0].compactingSince, start.addingTimeInterval(40))
        XCTAssertEqual(tasks[0].updatedAt, start, "compacting is not activity: the session keeps its place")
        XCTAssertTrue(tasks[0].isCompacting(at: start.addingTimeInterval(52)))

        tasks = await connector.apply(compacted().normalized, now: start.addingTimeInterval(55))
        XCTAssertNil(tasks[0].compactingSince, "the session started again: compaction is over")
        XCTAssertEqual(tasks[0].status, .running)
        XCTAssertEqual(tasks[0].updatedAt, start)
    }

    func testAnIdleSessionCompactsAndStaysIdle() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(event(.userPromptSubmit))
        _ = await connector.apply(event(.stop))
        var tasks = await connector.apply(event(.preCompact))
        XCTAssertEqual(tasks[0].status, .completed)
        XCTAssertNotNil(tasks[0].compactingSince)
        tasks = await connector.apply(compacted())
        XCTAssertEqual(tasks[0].status, .completed)
        XCTAssertNil(tasks[0].compactingSince)
    }

    func testAnySignOfLifeEndsCompaction() async {
        for next in [ClaudeCodeEvent.Kind.userPromptSubmit, .stop, .stopFailure] {
            let connector = LocalAgentConnector(descriptor: .claudeCode)
            _ = await connector.apply(event(.userPromptSubmit))
            var tasks = await connector.apply(event(.preCompact))
            XCTAssertNotNil(tasks[0].compactingSince)
            tasks = await connector.apply(event(next))
            XCTAssertNil(tasks[0].compactingSince, "\(next)")
        }
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(event(.userPromptSubmit))
        _ = await connector.apply(event(.preCompact))
        let tasks = await connector.apply(
            event(.notification, message: "Needs permission", type: "permission_prompt"))
        XCTAssertNil(tasks[0].compactingSince)
    }

    func testCompactionNeverStartsASessionTheIslandDoesNotShow() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let tasks = await connector.apply(event(.preCompact))
        XCTAssertTrue(tasks.isEmpty)
    }

    func testACompactionThatNeverReportsItsEndIsNotShownForEver() {
        var task = AgentTask(id: "s1", source: "claude-code", title: "Proj", status: .running,
                             createdAt: .distantPast, updatedAt: .distantPast, taskURL: "file:///p")
        let now = Date()
        XCTAssertFalse(task.isCompacting(at: now))
        task.compactingSince = now.addingTimeInterval(-30)
        XCTAssertTrue(task.isCompacting(at: now))
        task.compactingSince = now.addingTimeInterval(-AgentTask.compactionDisplayLimit)
        XCTAssertFalse(task.isCompacting(at: now))
    }

    func testCompactingIsNotWrittenToHistory() throws {
        var task = AgentTask(id: "s1", source: "claude-code", title: "Proj", status: .running,
                             createdAt: .distantPast, updatedAt: .distantPast, taskURL: "file:///p")
        task.compactingSince = Date()
        let restored = try JSONDecoder().decode(AgentTask.self, from: JSONEncoder().encode(task))
        XCTAssertNil(restored.compactingSince)
    }

    func testTheStoreKeepsCompactionAlthoughItIsNotActivity() {
        // The store keeps its own row when the connector's is no newer, and
        // compaction deliberately leaves `updatedAt` alone: the note must
        // still get through, both when it is set and when it is cleared.
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        func row(compactingSince: Date?, updatedAt: Date = at) -> AgentTask {
            var task = AgentTask(id: "s1", source: "claude-code", title: "Proj", status: .running,
                                 createdAt: at, updatedAt: updatedAt, taskURL: "file:///p")
            task.compactingSince = compactingSince
            return task
        }
        let started = at.addingTimeInterval(40)
        var merged = StateReconciler.reconcileKeepingAnnotations(
            local: [row(compactingSince: nil)], incoming: [row(compactingSince: started)])
        XCTAssertEqual(merged.first?.compactingSince, started, "it used to be dropped: Compacting never showed")

        merged = StateReconciler.reconcileKeepingAnnotations(
            local: [row(compactingSince: started)], incoming: [row(compactingSince: nil)])
        XCTAssertNil(merged.first?.compactingSince, "it used to stay: the card went on counting")

        // The island's newer row still wins for everything else.
        var decided = row(compactingSince: nil, updatedAt: at.addingTimeInterval(5))
        decided.status = .waiting
        merged = StateReconciler.reconcileKeepingAnnotations(local: [decided], incoming: [row(compactingSince: started)])
        XCTAssertEqual(merged.first?.status, .waiting)
        XCTAssertEqual(merged.first?.updatedAt, at.addingTimeInterval(5))
        XCTAssertEqual(merged.first?.compactingSince, started)
        // A session that left the connector's snapshot is still dropped.
        XCTAssertTrue(StateReconciler.reconcileKeepingAnnotations(local: [decided], incoming: []).isEmpty)
    }

    func testOnlyASessionBeginningIsReportedAsStarting() throws {
        func starts(_ json: String) throws -> Bool { try XCTUnwrap(decode(json).normalized).startsSession }
        XCTAssertTrue(try starts(#"{"session_id":"s1","hook_event_name":"SessionStart"}"#))
        for reason in ["startup", "clear", "fork"] {
            XCTAssertTrue(try starts(#"{"session_id":"s1","hook_event_name":"SessionStart","source":"\#(reason)"}"#), reason)
        }
        XCTAssertFalse(try starts(#"{"session_id":"s1","hook_event_name":"SessionStart","source":"resume"}"#),
                       "a resume picks an old session up again")
        XCTAssertFalse(try starts(#"{"session_id":"s1","hook_event_name":"SessionStart","source":"compact"}"#))
        XCTAssertFalse(try starts(#"{"session_id":"s1","hook_event_name":"UserPromptSubmit","prompt":"go on"}"#),
                       "a new turn is not a session starting")
    }

    func testASessionKnowsWhenItsAgentSaidItStarted() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        // A prompt from a session Dev Island had not heard of (it was
        // relaunched, or the session had dropped off the list).
        var tasks = await connector.apply(event(.userPromptSubmit).normalized, now: at)
        XCTAssertNil(tasks[0].sessionStartedAt, "new to the island is not a session starting")
        XCTAssertEqual(tasks[0].createdAt, at)

        tasks = await connector.apply(event(.sessionStart, session: "s2").normalized, now: at.addingTimeInterval(9))
        XCTAssertEqual(tasks.first { $0.id == "s2" }?.sessionStartedAt, at.addingTimeInterval(9))
    }

    func testAPermissionPromptWaitsForApprovalAndTheRestForInput() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(event(.userPromptSubmit))
        var tasks = await connector.apply(event(.notification, message: "Needs permission", type: "permission_prompt"))
        XCTAssertEqual(tasks[0].currentPhase, "Needs approval")
        tasks = await connector.apply(event(.notification, message: "Waiting for your input", type: "idle_prompt"))
        XCTAssertEqual(tasks[0].currentPhase, "Needs input")
        tasks = await connector.apply(event(.notification, message: "Something"))
        XCTAssertEqual(tasks[0].currentPhase, "Needs input")
    }

    func testClaudeCodeSubscribesToPreCompact() {
        XCTAssertTrue(LocalAgentDescriptor.claudeCode.hookEvents.contains("PreCompact"))
    }

    private func compacted(session: String = "s1") -> ClaudeCodeEvent {
        ClaudeCodeEvent(hookEventName: .sessionStart, sessionId: session, cwd: "/Users/dev/Proj", source: "compact")
    }

    func testStopFailureMarksFailed() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(event(.sessionStart))
        let tasks = await connector.apply(event(.stopFailure))
        XCTAssertEqual(tasks[0].status, .failed)
    }

    func testIgnorableNotificationDoesNotCreateSession() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let tasks = await connector.apply(event(.notification, type: "auth_success"))
        XCTAssertTrue(tasks.isEmpty)
    }

    func testNotificationWithoutTypeTreatedAsWaiting() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(event(.sessionStart))
        let tasks = await connector.apply(event(.notification, message: "Attention"))
        XCTAssertEqual(tasks[0].status, .waiting)
    }

    func testQuotaAutoResumeFiredRestoresRunningAndClearsPriorAttention() async throws {
        let resumed = try decode("""
        {"session_id":"s1","hook_event_name":"Notification","notification_type":"quota_auto_resume_fired","message":"Usage is available again"}
        """)
        for prior in [event(.permissionRequest, toolName: "Bash"), event(.stopFailure)] {
            let connector = LocalAgentConnector(descriptor: .claudeCode)
            _ = await connector.apply(event(.sessionStart))
            _ = await connector.apply(prior)

            let tasks = await connector.apply(resumed)

            XCTAssertEqual(tasks.count, 1)
            XCTAssertEqual(tasks.first?.status, .running)
            XCTAssertNil(tasks.first?.currentPhase)
            XCTAssertNil(tasks.first?.waitingMessage)
        }
    }

    func testQuotaAutoResumeFiredRecoversSessionFirstObservedAfterPause() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)

        let tasks = await connector.apply(event(.notification, type: "quota_auto_resume_fired"))

        XCTAssertEqual(tasks.count, 1)
        XCTAssertEqual(tasks.first?.id, "s1")
        XCTAssertEqual(tasks.first?.status, .running)
        XCTAssertNil(tasks.first?.waitingMessage)
    }

    func testQuotaAutoResumeStaleAndDisabledDoNotRestoreRunning() async {
        for type in ["quota_auto_resume_stale", "quota_auto_resume_disabled"] {
            let connector = LocalAgentConnector(descriptor: .claudeCode)
            _ = await connector.apply(event(.sessionStart))

            let tasks = await connector.apply(event(.notification, message: "Resume manually", type: type))

            XCTAssertEqual(tasks.count, 1)
            XCTAssertEqual(tasks.first?.status, .waiting)
            XCTAssertEqual(tasks.first?.currentPhase, "Needs input")
            XCTAssertEqual(tasks.first?.waitingMessage, "Resume manually")
        }
    }

    func testChildQuotaAutoResumeCannotResumeWaitingOwner() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let waiting = await connector.apply(event(.permissionRequest, toolName: "Bash"))
        let childResume = ClaudeCodeEvent(hookEventName: .notification, sessionId: "s1",
            notificationType: "quota_auto_resume_fired", agentId: "child")
        XCTAssertEqual(childResume.normalized?.action, .ignored)

        let tasks = await connector.apply(childResume)

        XCTAssertEqual(tasks, waiting)
    }

    func testStopOnUnseenSessionCreatesCompletedTask() async {
        // Dev Island may launch mid-session — a lone Stop should still
        // surface the session instead of being dropped.
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let tasks = await connector.apply(event(.stop))
        XCTAssertEqual(tasks.count, 1)
        XCTAssertEqual(tasks[0].status, .completed)
    }

    func testMultipleSessionsSortedByCreation() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let t0 = Date(timeIntervalSince1970: 1_000)
        _ = await connector.apply(event(.sessionStart, session: "a"), now: t0)
        let tasks = await connector.apply(
            event(.sessionStart, session: "b", cwd: "/Users/dev/Other"),
            now: t0.addingTimeInterval(60))
        XCTAssertEqual(tasks.map(\.id), ["a", "b"])
    }

    func testFinishedSessionsPrunedAfterTTL() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let t0 = Date(timeIntervalSince1970: 1_000)
        _ = await connector.apply(event(.sessionStart, session: "old"), now: t0)
        _ = await connector.apply(event(.stop, session: "old"), now: t0)

        // Just under the TTL: still visible.
        var tasks = await connector.apply(
            event(.sessionStart, session: "new"),
            now: t0.addingTimeInterval(LocalAgentConnector.finishedTTL - 1))
        XCTAssertEqual(tasks.count, 2)

        // Past the TTL: pruned.
        tasks = await connector.apply(
            event(.userPromptSubmit, session: "new"),
            now: t0.addingTimeInterval(LocalAgentConnector.finishedTTL + 1))
        XCTAssertEqual(tasks.map(\.id), ["new"])
    }
}
