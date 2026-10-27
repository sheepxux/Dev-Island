import Foundation
import XCTest
@testable import IslandCore

final class ClaudeSubagentActivityTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 100_000)

    private func child(_ kind: ClaudeCodeEvent.Kind, owner: String = "owner", id: String = "child",
                       type: String? = "Explore", prompt: String? = nil) -> ClaudeCodeEvent {
        ClaudeCodeEvent(hookEventName: kind, sessionId: owner, cwd: "/tmp/project",
                        agentId: id, agentType: type, promptId: prompt)
    }

    private func owner(_ kind: ClaudeCodeEvent.Kind = .sessionStart, id: String = "owner") -> ClaudeCodeEvent {
        ClaudeCodeEvent(hookEventName: kind, sessionId: id, cwd: "/tmp/project")
    }

    func testOfficialSubagentPayloadDecodesWithoutRetainingTranscriptOrResponse() throws {
        let raw = Data("""
        {"hook_event_name":"SubagentStop","session_id":"owner","agent_id":"child",
         "agent_type":"Explore","prompt_id":"prompt-1","agent_transcript_path":"/private/transcript",
         "last_assistant_message":"private response","stop_hook_active":false}
        """.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let event = try decoder.decode(ClaudeCodeEvent.self, from: raw)
        let normalized = try XCTUnwrap(event.normalized)
        XCTAssertEqual(normalized.sessionId, "owner")
        XCTAssertEqual(normalized.action, .ignored)
        XCTAssertEqual(normalized.subagentActivity?.agentId, "child")
        XCTAssertEqual(normalized.subagentActivity?.title, "Explorer")
        XCTAssertEqual(normalized.subagentActivity?.promptId, "prompt-1")
        XCTAssertEqual(normalized.subagentActivity?.kind, .responseFinished)
        XCTAssertNil(event.message)
        XCTAssertNil(normalized.jumpContext)
    }

    func testStartedAndFinishedChildNeverMutateWaitingOwner() async throws {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(owner(), now: t0)
        let waiting = await connector.apply(ClaudeCodeEvent(hookEventName: .permissionRequest,
            sessionId: "owner", toolName: "Bash"), now: t0)
        let originalOwner = try XCTUnwrap(waiting.first)
        var tasks = await connector.apply(child(.subagentStart), now: t0.addingTimeInterval(1))
        XCTAssertEqual(tasks.first, originalOwner)
        let started = try XCTUnwrap(tasks.first { $0.parentIdentity != nil })
        XCTAssertEqual(started.parentIdentity, originalOwner.identity)
        XCTAssertEqual(started.status, .running)
        XCTAssertEqual(started.title, "Explorer")
        XCTAssertEqual(started.taskURL, "")
        XCTAssertNil(started.jumpContext)
        tasks = await connector.apply(child(.subagentStop), now: t0.addingTimeInterval(2))
        XCTAssertEqual(tasks.first, originalOwner)
        XCTAssertEqual(tasks.last?.id, started.id)
        XCTAssertEqual(tasks.last?.status, .completed)
        XCTAssertEqual(tasks.last?.currentPhase, "Response finished")
    }

    func testInternalHelperStopWithoutObservedStartCreatesNothing() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let original = await connector.apply(owner(), now: t0)
        let tasks = await connector.apply(child(.subagentStop, type: ""), now: t0)
        XCTAssertEqual(tasks, original)
    }

    func testOrphanStartCannotCreateOrInventOwner() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        let orphan = await connector.apply(child(.subagentStart), now: t0)
        XCTAssertTrue(orphan.isEmpty)
        _ = await connector.apply(owner(), now: t0)
        let afterStop = await connector.apply(child(.subagentStop), now: t0)
        XCTAssertEqual(afterStop.count, 1)
        XCTAssertEqual(afterStop.first?.status, .running)
    }

    func testSameChildIDInDifferentOwnersHasDistinctIdentity() async throws {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(owner(id: "one"), now: t0)
        _ = await connector.apply(owner(id: "two"), now: t0)
        _ = await connector.apply(child(.subagentStart, owner: "one"), now: t0)
        let tasks = await connector.apply(child(.subagentStart, owner: "two"), now: t0)
        let children = tasks.filter { $0.parentIdentity != nil }
        XCTAssertEqual(children.count, 2)
        XCTAssertEqual(Set(children.map(\.identity)).count, 2)
        XCTAssertEqual(Set(children.compactMap { $0.parentIdentity?.id }), ["one", "two"])
        XCTAssertTrue(children.allSatisfy { $0.id.utf8.count < LocalAgentEvent.maximumSessionIDBytes })
    }

    func testOwnerEndRemovesChildrenWithoutCompletion() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(owner(), now: t0)
        _ = await connector.apply(child(.subagentStart), now: t0)
        let ended = await connector.apply(owner(.sessionEnd), now: t0)
        XCTAssertTrue(ended.isEmpty)
        _ = await connector.apply(owner(), now: t0)
        let lateStop = await connector.apply(child(.subagentStop), now: t0)
        XCTAssertEqual(lateStop.count, 1)
        XCTAssertEqual(lateStop.first?.status, .running)
    }

    func testOwnerResponseStopDoesNotInventChildCompletion() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(owner(), now: t0)
        _ = await connector.apply(child(.subagentStart), now: t0)
        let tasks = await connector.apply(owner(.stop), now: t0)
        XCTAssertEqual(tasks.first?.status, .completed)
        XCTAssertEqual(tasks.last?.status, .running)
    }

    func testOwnerTTLRemovesChildrenSilently() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(owner(), now: t0)
        _ = await connector.apply(child(.subagentStart), now: t0)
        _ = await connector.apply(owner(.stop), now: t0)
        let tasks = await connector.apply(nil, now: t0.addingTimeInterval(LocalAgentConnector.finishedTTL + 1))
        XCTAssertTrue(tasks.isEmpty)
    }

    func testFinishedChildExpiresWhileFreshOwnerRemains() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(owner(), now: t0)
        _ = await connector.apply(child(.subagentStart), now: t0)
        _ = await connector.apply(child(.subagentStop), now: t0)
        let tasks = await connector.apply(owner(.userPromptSubmit),
            now: t0.addingTimeInterval(LocalAgentConnector.finishedTTL + 1))
        XCTAssertEqual(tasks.count, 1)
        XCTAssertNil(tasks.first?.parentIdentity)
    }

    func testResumeAcceptsStartButRejectsStopFromPreviousPrompt() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(owner(), now: t0)
        _ = await connector.apply(child(.subagentStart, prompt: "first"), now: t0)
        _ = await connector.apply(child(.subagentStop, prompt: "first"), now: t0)
        _ = await connector.apply(child(.subagentStart, prompt: "second"), now: t0)
        var tasks = await connector.apply(child(.subagentStop, prompt: "first"), now: t0)
        XCTAssertEqual(tasks.last?.status, .running)
        tasks = await connector.apply(child(.subagentStop), now: t0)
        XCTAssertEqual(tasks.last?.status, .running)
        tasks = await connector.apply(child(.subagentStop, prompt: "second"), now: t0)
        XCTAssertEqual(tasks.last?.status, .completed)
    }

    func testResumeWithinOnePromptIsSupportedAndDuplicateStopDoesNotRefreshTTL() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(owner(), now: t0)
        _ = await connector.apply(child(.subagentStart), now: t0)
        _ = await connector.apply(child(.subagentStop), now: t0)
        let duplicated = await connector.apply(child(.subagentStop), now: t0.addingTimeInterval(10))
        XCTAssertEqual(duplicated.last?.updatedAt, t0)
        let resumed = await connector.apply(child(.subagentStart), now: t0.addingTimeInterval(20))
        XCTAssertEqual(resumed.last?.status, .running)
        XCTAssertEqual(resumed.last?.createdAt, t0)
    }

    func testInnerLifecycleDoesNotEndOwnerButPermissionsRetainReplyOwner() {
        for kind: ClaudeCodeEvent.Kind in [.sessionStart, .userPromptSubmit, .stop, .stopFailure, .sessionEnd] {
            XCTAssertEqual(child(kind).normalized?.action, .ignored)
        }
        let permission = child(.permissionRequest).normalized
        XCTAssertEqual(permission?.sessionId, "owner")
        XCTAssertEqual(permission?.action, .waiting(phase: "Needs approval", message: "Approval needed"))
        let completion = ClaudeCodeEvent(hookEventName: .notification, sessionId: "owner",
            notificationType: "agent_completed", agentId: "child")
        XCTAssertEqual(completion.normalized?.action, .ignored)
    }

    func testMainAgentTypeDoesNotImplyChildIdentity() {
        let main = ClaudeCodeEvent(hookEventName: .stop, sessionId: "owner", agentType: "custom-main")
        XCTAssertEqual(main.normalized?.action, .completed(phase: nil))
        XCTAssertNil(main.normalized?.subagentActivity)
    }

    func testInvalidSubagentIdentityOrPromptIsDropped() {
        for invalid in ["", "  ", "bad\nchild", String(repeating: "x", count: 257)] {
            XCTAssertNil(child(.subagentStart, id: invalid).normalized)
            XCTAssertNil(child(.subagentStart, prompt: invalid).normalized)
        }
        XCTAssertNil(ClaudeCodeEvent(hookEventName: .subagentStop, sessionId: "owner").normalized)
        XCTAssertNil(child(.subagentStart, owner: " ").normalized)
    }

    func testTitleIsBoundedAndCannotCarryMultilineControlCharacters() throws {
        let activity = try XCTUnwrap(LocalSubagentActivity(agentId: "child",
            title: "reviewer\n" + String(repeating: "界", count: 1_000), kind: .started))
        XCTAssertLessThanOrEqual(activity.title.count, LocalSubagentActivity.maximumTitleCharacters)
        XCTAssertLessThanOrEqual(activity.title.utf8.count, LocalSubagentActivity.maximumTitleBytes)
        XCTAssertFalse(activity.title.contains("\n"))
        XCTAssertEqual(LocalSubagentActivity(agentId: "child", title: "\n", kind: .started)?.title, "Subagent")
    }

    func testChildFloodCannotEvictOwnerAndGlobalMemoryIsBounded() async {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        for ownerIndex in 0..<5 {
            let id = "owner-\(ownerIndex)"
            _ = await connector.apply(owner(id: id), now: t0)
            for index in 0..<40 {
                _ = await connector.apply(child(.subagentStart, owner: id, id: "child-\(index)"), now: t0)
            }
        }
        let tasks = await connector.apply(nil, now: t0)
        XCTAssertEqual(tasks.filter { $0.parentIdentity == nil }.count, 5)
        let children = tasks.filter { $0.parentIdentity != nil }
        XCTAssertEqual(children.count, LocalSubagentActivityTable.maximumChildren)
        XCTAssertTrue(Dictionary(grouping: children, by: \.parentIdentity).values.allSatisfy {
            $0.count <= LocalSubagentActivityTable.maximumChildrenPerOwner
        })
    }

    func testJumpContextAttachmentPreservesChildMetadata() throws {
        let normalized = try XCTUnwrap(child(.subagentStart).normalized)
        XCTAssertEqual(normalized.withJumpContext(nil).subagentActivity, normalized.subagentActivity)
    }

    func testFetchIncludesActivityWithoutSeparateForegroundSession() async throws {
        let connector = LocalAgentConnector(descriptor: .claudeCode)
        _ = await connector.apply(owner(), now: t0)
        _ = await connector.apply(child(.subagentStart), now: t0)
        let tasks = try await connector.fetchTasks()
        XCTAssertEqual(tasks.filter { $0.parentIdentity == nil }.count, 1)
        XCTAssertEqual(tasks.filter { $0.parentIdentity != nil }.count, 1)
    }
}
