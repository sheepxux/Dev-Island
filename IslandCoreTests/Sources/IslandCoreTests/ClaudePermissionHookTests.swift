import Foundation
import XCTest
@testable import IslandCore

final class ClaudePermissionHookTests: XCTestCase {
    func testDecodesOfficialPermissionPayload() throws {
        let request = try XCTUnwrap(ClaudePermissionHook.decodeRequest(Data(#"""
        {
          "session_id": "abc123",
          "transcript_path": "/Users/dev/.claude/project/session.jsonl",
          "cwd": "/Users/dev/Project",
          "permission_mode": "default",
          "hook_event_name": "PermissionRequest",
          "tool_name": "Bash",
          "tool_input": {
            "command": "rm -rf node_modules",
            "description": "Remove node_modules directory"
          },
          "permission_suggestions": []
        }
        """#.utf8)))

        XCTAssertEqual(request.source, "claude-code")
        XCTAssertEqual(request.sessionId, "abc123")
        XCTAssertEqual(request.title, "Approve Bash")
        XCTAssertEqual(request.message, "Remove node_modules directory")
        XCTAssertEqual(request.detail, "rm -rf node_modules")
    }

    func testUsesSharedDocumentedDecisionShape() {
        XCTAssertEqual(
            ClaudePermissionHook.response(for: .allow),
            CodexPermissionHook.response(for: .allow)
        )
        XCTAssertEqual(
            ClaudePermissionHook.response(for: .deny),
            #"{"hookSpecificOutput":{"decision":{"behavior":"deny","message":"Denied in Dev Island."},"hookEventName":"PermissionRequest"}}"#
        )
        XCTAssertEqual(ClaudePermissionHook.response(for: nil), "{}")
    }

    func testMCPNamesAreReadableInTitleAndDefaultExplanation() throws {
        for (raw, display) in [
            ("mcp__github__search", "github: search"),
            ("mcp__My_server-2.0__read_file", "My_server-2.0: read_file"),
            ("mcp___server__tool", "_server: tool"),
        ] {
            let request = try permissionRequest(tool: raw)
            XCTAssertEqual(request.title, "Approve \(display)")
            XCTAssertEqual(request.message, "Claude Code wants to use \(display).")
            XCTAssertEqual(request.source, "claude-code")
            XCTAssertEqual(request.sessionId, "mcp-session")
            XCTAssertEqual(request.kind, .permission)
            XCTAssertNil(request.detail)
        }
    }

    func testUnknownOrAmbiguousMCPNamesRemainActionableWithOriginalText() throws {
        for raw in [
            "Bash", "MCP__server__tool", "mcp__server", "mcp____tool", "mcp__server__",
            "mcp__server__tool__extra", "mcp__server___tool", "mcp__server____tool",
            " mcp__server__tool", "mcp__server__tool ", "mcp__服务__tool",
            "mcp__server__to\nol", "mcp__server__to\u{0000}ol", "mcp__server__tool:other",
        ] {
            let request = try permissionRequest(tool: raw)
            XCTAssertEqual(request.title, "Approve \(raw)")
            XCTAssertEqual(request.message, "Claude Code wants to use \(raw).")
            XCTAssertEqual(request.kind, .permission)
        }
    }

    func testMCPFormattingPreservesVendorExplanationAndFullDetail() throws {
        let raw = "mcp__github__search"
        let explanation = "Use mcp__github__search to inspect the chosen repository."
        let command = "example --tool mcp__github__search --query 'all results'"
        let commandRequest = try permissionRequest(
            tool: raw, input: ["description": explanation, "command": command]
        )
        XCTAssertEqual(commandRequest.title, "Approve github: search")
        XCTAssertEqual(commandRequest.message, explanation)
        XCTAssertEqual(commandRequest.detail, command)

        let input = ["tool": raw, "query": "Keep _ and : exactly"]
        let jsonRequest = try permissionRequest(tool: raw, input: input)
        let detail = try XCTUnwrap(jsonRequest.detail).data(using: .utf8)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: XCTUnwrap(detail)) as? [String: String], input)
    }

    func testLongMCPNamesKeepExistingDisplayBounds() throws {
        let raw = "mcp__server__" + String(repeating: "x", count: 5_000)
        let request = try permissionRequest(tool: raw)
        XCTAssertTrue(request.title.hasPrefix("Approve server: "))
        XCTAssertEqual(request.title.count, AgentActionRequest.maximumTitleCharacters)
        XCTAssertEqual(request.message.count, AgentActionRequest.maximumMessageCharacters)
        XCTAssertLessThanOrEqual(request.title.utf8.count, AgentActionRequest.maximumTitleBytes)
        XCTAssertLessThanOrEqual(request.message.utf8.count, AgentActionRequest.maximumMessageBytes)
    }

    private func permissionRequest(tool: String, input: [String: String] = [:]) throws -> AgentActionRequest {
        let data = try JSONSerialization.data(withJSONObject: [
            "hook_event_name": "PermissionRequest", "session_id": "mcp-session",
            "tool_name": tool, "tool_input": input,
        ])
        return try XCTUnwrap(ClaudePermissionHook.decodeRequest(data))
    }
}
