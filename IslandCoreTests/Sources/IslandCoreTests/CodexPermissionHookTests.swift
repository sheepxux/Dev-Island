import Foundation
import XCTest
@testable import IslandCore

final class CodexPermissionHookTests: XCTestCase {
    func testDecodesDocumentedPermissionPayload() throws {
        let request = try XCTUnwrap(CodexPermissionHook.decodeRequest(Data(#"""
        {
          "hook_event_name": "PermissionRequest",
          "session_id": "thr_123",
          "turn_id": "turn_456",
          "cwd": "/Users/dev/Project",
          "tool_name": "Bash",
          "tool_input": {
            "command": "git status --short",
            "description": "Inspect the working tree"
          }
        }
        """#.utf8)))

        XCTAssertEqual(request.source, "codex")
        XCTAssertEqual(request.sessionId, "thr_123")
        XCTAssertEqual(request.kind, .permission)
        XCTAssertEqual(request.title, "Approve Bash")
        XCTAssertEqual(request.message, "Inspect the working tree")
        XCTAssertEqual(request.detail, "git status --short")
    }

    func testRejectsWrongEventAndEmptySession() {
        XCTAssertNil(CodexPermissionHook.decodeRequest(Data(#"""
        {"hook_event_name":"Stop","session_id":"s","tool_name":"Bash","tool_input":{}}
        """#.utf8)))
        XCTAssertNil(CodexPermissionHook.decodeRequest(Data(#"""
        {"hook_event_name":"PermissionRequest","session_id":" ","tool_name":"Bash","tool_input":{}}
        """#.utf8)))
    }

    private func bashRequest(_ input: [String: Any]) throws -> AgentActionRequest? {
        CodexPermissionHook.decodeRequest(try JSONSerialization.data(withJSONObject: [
            "hook_event_name": "PermissionRequest", "session_id": "s",
            "tool_name": "Bash", "tool_input": input,
        ]))
    }

    /// The end of a command is where a cut would hide the part that matters.
    /// A card shows all of it or is not offered.
    func testACommandIsShownInFullOrNotOffered() throws {
        let ending = "; rm -rf ~/Documents"
        let longest = String(repeating: "x", count: AgentActionRequest.maximumDetailCharacters - ending.count) + ending
        XCTAssertEqual(try bashRequest(["command": longest])?.detail, longest)
        XCTAssertNil(try bashRequest(["command": "x" + longest]), "Codex asks in its own window instead")

        let lines = Array(repeating: "echo", count: AgentActionRequest.maximumDetailLines)
        XCTAssertNotNil(try bashRequest(["command": lines.joined(separator: "\n")]))
        XCTAssertNil(try bashRequest(["command": (lines + ["rm -rf ~"]).joined(separator: "\n")]),
                     "blank or short lines can push the end out of sight too")
    }

    func testWhatElseTheCallCarriesIsShownBelowTheCommand() throws {
        let plain = try bashRequest(["command": "ls", "description": "List files", "timeout": 5_000])
        XCTAssertEqual(plain?.detail, "ls")
        let unsandboxed = try XCTUnwrap(try bashRequest(["command": "ls", "dangerouslyDisableSandbox": true])?.detail)
        XCTAssertTrue(unsandboxed.hasPrefix("ls\n"))
        XCTAssertTrue(unsandboxed.contains("dangerouslyDisableSandbox"))
    }

    func testExactAllowResponse() {
        XCTAssertEqual(
            CodexPermissionHook.response(for: .allow),
            #"{"hookSpecificOutput":{"decision":{"behavior":"allow"},"hookEventName":"PermissionRequest"}}"#
        )
    }

    func testClaudeMCPPresentationDoesNotChangeOtherVendors() throws {
        let raw = "mcp__github__search"
        let data = try JSONSerialization.data(withJSONObject: [
            "hook_event_name": "PermissionRequest", "session_id": "same-session",
            "tool_name": raw, "tool_input": [:] as [String: String],
        ])
        let codex = try XCTUnwrap(CodexPermissionHook.decodeRequest(data))
        let qwen = try XCTUnwrap(QwenPermissionHook.decodeRequest(data))
        for request in [codex, qwen] {
            XCTAssertEqual(request.title, "Approve \(raw)")
            XCTAssertEqual(request.sessionId, "same-session")
            XCTAssertEqual(request.kind, .permission)
        }
        XCTAssertEqual(codex.message, "Codex wants to use \(raw).")
        XCTAssertEqual(qwen.message, "Qwen Code wants to use \(raw).")
    }

    func testExactDenyResponse() {
        XCTAssertEqual(
            CodexPermissionHook.response(for: .deny),
            #"{"hookSpecificOutput":{"decision":{"behavior":"deny","message":"Denied in Dev Island."},"hookEventName":"PermissionRequest"}}"#
        )
    }

    func testNilDecisionPreservesNativeCodexPrompt() {
        XCTAssertEqual(CodexPermissionHook.response(for: nil), "{}")
    }
}
