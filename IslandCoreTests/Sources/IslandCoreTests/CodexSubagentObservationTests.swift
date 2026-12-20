import Foundation
import XCTest
@testable import IslandCore

final class CodexSubagentObservationTests: XCTestCase {
    private let child = "11111111-1111-4111-8111-111111111111"
    private let parent = "22222222-2222-4222-8222-222222222222"
    private let root = "33333333-3333-4333-8333-333333333333"

    private func record(_ type: String, second: Int = 0, _ payload: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: [
            "type": type, "timestamp": String(format: "2026-10-03T12:00:%02dZ", second),
            "payload": payload
        ])
    }

    private func metadata(_ extra: [String: Any]) -> Data {
        record("session_meta", [
            "id": child, "source": "vscode", "originator": "Codex Desktop",
            "cwd": "/project"
        ].merging(extra) { _, new in new })
    }

    private func event(_ type: String, second: Int = 1, extra: [String: Any] = [:]) -> Data {
        record("event_msg", second: second, ["type": type, "turn_id": "turn-1"]
            .merging(extra) { _, new in new })
    }

    private func spawnSource(parent: String, depth: Any = 1, role: String = "worker") -> [String: Any] {
        ["subagent": ["thread_spawn": [
            "parent_thread_id": parent, "depth": depth, "agent_role": role
        ]]]
    }

    func testDirectParentUsesThreadIdentityInsteadOfSharedRootSessionIdentity() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata([
            "parent_thread_id": parent, "session_id": root,
            "thread_source": "subagent", "agent_role": "explorer"
        ]))
        XCTAssertNil(parser.observation, "Relationship metadata is not running activity")
        parser.consume(line: event("task_started"))
        XCTAssertFalse(parser.isIgnoredSession)
        XCTAssertEqual(parser.observation?.task.id, child)
        XCTAssertEqual(parser.observation?.task.parentIdentity, TaskIdentity(source: "codex", id: parent))
        XCTAssertEqual(parser.observation?.task.title, "Explorer")
        XCTAssertEqual(parser.observation?.task.status, .running)
    }

    func testDocumentedNestedParentKeepsDelegationTextOutOfTitleAndActivity() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata(["source": spawnSource(parent: parent)]))
        parser.consume(line: event("user_message", extra: ["message": "Private delegation instructions"]))
        XCTAssertNil(parser.observation)
        parser.consume(line: event("task_started", second: 2))
        let started = parser.observation
        parser.consume(line: event("item_started", second: 3, extra: ["item": [
            "type": "UserMessage", "content": [["type": "text", "text": "Private task details"]]
        ]]))
        XCTAssertEqual(parser.observation, started)
        XCTAssertEqual(parser.observation?.task.title, "Worker")
        parser.consume(line: event("task_complete", second: 4, extra: ["last_agent_message": "Private result"]))
        XCTAssertEqual(parser.observation?.task.status, .completed)
        XCTAssertEqual(parser.observation?.task.title, "Worker")
        XCTAssertEqual(parser.observation?.task.parentIdentity?.id, parent)
    }

    func testArbitraryRoleNicknameAndAgentPathCannotBecomeDisplayContent() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata([
            "parent_thread_id": parent,
            "agent_role": "Private arbitrary role\nsecond line",
            "agent_nickname": "Private nickname", "agent_path": "/root/private-task"
        ]))
        parser.consume(line: event("task_started"))
        XCTAssertEqual(parser.observation?.task.title, "Codex subagent")
        XCTAssertEqual(parser.observation?.task.parentIdentity?.id, parent)
    }

    func testInvalidOrConflictingDirectParentsNeverBecomeMainSessions() {
        let variants: [[String: Any]] = [
            ["parent_thread_id": child],
            ["parent_thread_id": "not-a-thread-id"],
            ["parent_thread_id": parent + "\n"],
            ["parent_thread_id": 42],
            ["parent_thread_id": ["source": "claude-code", "id": parent]],
            ["parent_thread_id": parent, "source": spawnSource(parent: root)],
            ["id": NSNull(), "session_id": child, "parent_thread_id": parent],
            ["id": "legacy-id", "parent_thread_id": parent],
            ["id": child + "\n", "parent_thread_id": parent]
        ]
        for variant in variants {
            var parser = CodexSessionLogParser()
            parser.consume(line: metadata(variant))
            parser.consume(line: event("task_started"))
            XCTAssertTrue(parser.isIgnoredSession)
            XCTAssertNil(parser.observation)
        }
    }

    func testNestedSourceNeedsItsDocumentedDepth() {
        let depths: [Any] = [0, -1, true, 1.5, "1", NSNull()]
        for depth in depths {
            var parser = CodexSessionLogParser()
            parser.consume(line: metadata(["source": spawnSource(parent: parent, depth: depth)]))
            parser.consume(line: event("task_started"))
            XCTAssertTrue(parser.isIgnoredSession, String(describing: depth))
            XCTAssertNil(parser.observation)
        }
    }

    func testBackgroundHelpersRemainExcludedEvenWithAParent() {
        let variants: [[String: Any]] = [
            ["thread_source": "memory_consolidation"],
            ["originator": "Codex Chronicle"],
            ["source": ["internal": "memory_consolidation"]],
            ["source": ["subagent": "review"]],
            ["source": ["subagent": "compact"]]
        ]
        for variant in variants {
            var parser = CodexSessionLogParser()
            parser.consume(line: metadata(["parent_thread_id": parent].merging(variant) { _, new in new }))
            parser.consume(line: event("task_started"))
            XCTAssertTrue(parser.isIgnoredSession)
            XCTAssertNil(parser.observation)
        }
        var delegated = CodexSessionLogParser()
        delegated.consume(line: metadata(["source": spawnSource(parent: parent, role: "memory-profiler")]))
        delegated.consume(line: event("task_started"))
        XCTAssertFalse(delegated.isIgnoredSession, "An arbitrary role is not a background-source classifier")
        XCTAssertEqual(delegated.observation?.task.title, "Codex subagent")
    }

    func testForkAncestryAndSharedRootDoNotInventDelegation() {
        var fork = CodexSessionLogParser()
        fork.consume(line: metadata(["forked_from_id": parent]))
        fork.consume(line: event("task_started"))
        XCTAssertNotNil(fork.observation)
        XCTAssertNil(fork.observation?.task.parentIdentity)

        var helper = CodexSessionLogParser()
        helper.consume(line: metadata(["thread_source": "subagent", "session_id": root]))
        helper.consume(line: event("task_started"))
        XCTAssertTrue(helper.isIgnoredSession)
        XCTAssertNil(helper.observation)
    }

    func testParentCannotChangeOrDisappearInASecondMetadataRecord() {
        let replacements: [[String: Any]] = [["parent_thread_id": root], [:]]
        for replacement in replacements {
            var parser = CodexSessionLogParser()
            parser.consume(line: metadata(["parent_thread_id": parent]))
            parser.consume(line: event("task_started"))
            XCTAssertNotNil(parser.observation)
            parser.consume(line: metadata(replacement))
            parser.consume(line: event("task_complete", second: 2))
            XCTAssertTrue(parser.isIgnoredSession)
            XCTAssertNil(parser.observation)
        }
    }

    func testSkippedRecordsPreserveRelationshipWithoutRestoringDelegationText() {
        var parser = CodexSessionLogParser()
        parser.consume(line: metadata(["parent_thread_id": parent]))
        parser.consume(line: event("task_started"))
        parser.resetAfterSkippedRecords()
        XCTAssertNil(parser.observation)
        parser.consume(line: event("task_complete", second: 8, extra: ["turn_id": "later-turn"]))
        XCTAssertEqual(parser.observation?.task.parentIdentity?.id, parent)
        XCTAssertEqual(parser.observation?.task.title, "Codex subagent")
        XCTAssertEqual(parser.observation?.turnID, "later-turn")
        XCTAssertEqual(parser.observation?.task.status, .completed)
    }

    func testParentIsOmittedFromCodableAndCannotBeRestoredFromInjectedHistory() throws {
        let task = AgentTask(
            id: child, source: "codex", title: "Codex subagent", status: .running,
            createdAt: .now, updatedAt: .now, taskURL: "",
            parentIdentity: TaskIdentity(source: "codex", id: parent)
        )
        let encoded = try JSONEncoder().encode(task)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNil(object["parentIdentity"])
        XCTAssertNil(try JSONDecoder().decode(AgentTask.self, from: encoded).parentIdentity)
        object["parentIdentity"] = ["source": "codex", "id": parent]
        let injected = try JSONSerialization.data(withJSONObject: object)
        XCTAssertNil(try JSONDecoder().decode(AgentTask.self, from: injected).parentIdentity)
    }

    func testModelRejectsCrossSourceSelfAndMalformedParents() {
        for candidate in [
            TaskIdentity(source: "claude-code", id: parent),
            TaskIdentity(source: "codex", id: child),
            TaskIdentity(source: "codex", id: "\n")
        ] {
            let task = AgentTask(id: child, source: "codex", title: "Child", status: .running,
                                 createdAt: .now, updatedAt: .now, taskURL: "", parentIdentity: candidate)
            XCTAssertNil(task.parentIdentity)
        }
    }
}
