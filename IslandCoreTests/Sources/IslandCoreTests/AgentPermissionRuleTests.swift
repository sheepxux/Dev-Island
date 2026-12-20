import Foundation
import XCTest
@testable import IslandCore

/// "Always allow" accepts a rule Claude Code itself suggested, unchanged.
/// These pin which suggestions qualify, that the response echoes the entry
/// exactly, and that nothing else can widen a permission.
final class AgentPermissionRuleTests: XCTestCase {
    private func permissionRequest(suggestions: String?, toolInput: String = #"{"command":"npm run lint","description":"Lint"}"#) -> Data {
        var body = """
        {"hook_event_name":"PermissionRequest","session_id":"11111111-1111-4111-8111-111111111111",
         "cwd":"/Users/dev/Code/app","permission_mode":"default","tool_name":"Bash","tool_input":\(toolInput)
        """
        if let suggestions { body += #","permission_suggestions":"# + suggestions }
        return Data((body + "}").utf8)
    }

    private let lintRule = #"""
    [{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"npm run lint:*"}],"behavior":"allow","destination":"localSettings"}]
    """#

    func testClaudeCodeOffersItsOwnAllowRule() throws {
        let request = try XCTUnwrap(ClaudePermissionHook.decodeRequest(permissionRequest(suggestions: lintRule)))
        let rule = try XCTUnwrap(request.suggestedAllowRule)
        XCTAssertEqual(rule.displayText, "Bash(npm run lint:*)")
        XCTAssertEqual(rule.destination, .localSettings)
        XCTAssertEqual(rule.rules, [.init(toolName: "Bash", ruleContent: "npm run lint:*")])
    }

    func testAcceptingTheRuleEchoesTheEntryUnchanged() throws {
        let request = try XCTUnwrap(ClaudePermissionHook.decodeRequest(permissionRequest(suggestions: lintRule)))
        let rule = try XCTUnwrap(request.suggestedAllowRule)
        let output = ClaudePermissionHook.response(forActionResponse: .permissionAllowingRule(rule))
        let decision = try XCTUnwrap(
            (try JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])?["hookSpecificOutput"] as? [String: Any]
        )
        XCTAssertEqual(decision["hookEventName"] as? String, "PermissionRequest")
        let body = try XCTUnwrap(decision["decision"] as? [String: Any])
        XCTAssertEqual(body["behavior"] as? String, "allow")
        let updates = try XCTUnwrap(body["updatedPermissions"] as? [[String: Any]])
        XCTAssertEqual(updates.count, 1)

        let echoed = try JSONSerialization.data(withJSONObject: updates[0], options: [.sortedKeys])
        let sent = try JSONSerialization.data(
            withJSONObject: (try JSONSerialization.jsonObject(with: Data(lintRule.utf8)) as! [Any])[0],
            options: [.sortedKeys]
        )
        XCTAssertEqual(echoed, sent, "the suggestion goes back exactly as Claude Code sent it")
    }

    func testFutureFieldsOfTheSuggestionAreKept() throws {
        let withExtra = #"""
        [{"type":"addRules","rules":[{"toolName":"Read"}],"behavior":"allow","destination":"session","note":"kept"}]
        """#
        let rule = try XCTUnwrap(ClaudePermissionHook.decodeRequest(permissionRequest(suggestions: withExtra))?.suggestedAllowRule)
        XCTAssertEqual(rule.displayText, "Read", "a rule without content covers the whole tool")
        let object = try XCTUnwrap(rule.entryObject as? [String: Any])
        XCTAssertEqual(object["note"] as? String, "kept")
    }

    func testOnlyAnAllowRuleQualifiesAndModeChangesNeverDo() throws {
        let unsafe = [
            #"[{"type":"setMode","mode":"bypassPermissions","destination":"session"}]"#,
            #"[{"type":"setMode","mode":"acceptEdits","destination":"session"}]"#,
            #"[{"type":"addRules","rules":[{"toolName":"Bash"}],"behavior":"deny","destination":"session"}]"#,
            #"[{"type":"addRules","rules":[{"toolName":"Bash"}],"behavior":"ask","destination":"session"}]"#,
            #"[{"type":"replaceRules","rules":[{"toolName":"Bash"}],"behavior":"allow","destination":"session"}]"#,
            #"[{"type":"removeRules","rules":[{"toolName":"Bash"}],"behavior":"allow","destination":"session"}]"#,
            #"[{"type":"addDirectories","directories":["/"],"destination":"session"}]"#,
            #"[{"type":"addRules","rules":[{"toolName":"Bash"}],"behavior":"allow","destination":"managedSettings"}]"#,
            #"[{"type":"addRules","rules":[],"behavior":"allow","destination":"session"}]"#,
            #"[{"type":"addRules","rules":[{"toolName":""}],"behavior":"allow","destination":"session"}]"#,
            #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":42}],"behavior":"allow","destination":"session"}]"#,
            #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"ls\nrm -rf ~"}],"behavior":"allow","destination":"session"}]"#,
            #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"ls ‮rm"}],"behavior":"allow","destination":"session"}]"#,
            #"{"type":"addRules"}"#,
            "[]",
        ]
        for suggestions in unsafe {
            let request = ClaudePermissionHook.decodeRequest(permissionRequest(suggestions: suggestions))
            XCTAssertNotNil(request, suggestions)
            XCTAssertNil(request?.suggestedAllowRule, suggestions)
        }
        XCTAssertNil(ClaudePermissionHook.decodeRequest(permissionRequest(suggestions: nil))?.suggestedAllowRule)
    }

    func testTheFirstQualifyingSuggestionIsChosenPastAModeChange() throws {
        let mixed = #"""
        [{"type":"setMode","mode":"bypassPermissions","destination":"session"},
         {"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"git status"}],"behavior":"allow","destination":"projectSettings"}]
        """#
        let rule = try XCTUnwrap(ClaudePermissionHook.decodeRequest(permissionRequest(suggestions: mixed))?.suggestedAllowRule)
        XCTAssertEqual(rule.displayText, "Bash(git status)")
        XCTAssertEqual(rule.destination, .projectSettings)
    }

    func testVendorsWithoutTheDocumentedContractNeverOfferOrWiden() throws {
        // Codex shares the request codec but its contract has not been
        // verified for permission updates.
        let codex = permissionRequest(suggestions: lintRule)
        XCTAssertNil(CodexPermissionHook.decodeRequest(codex)?.suggestedAllowRule)

        let claude = try XCTUnwrap(ClaudePermissionHook.decodeRequest(permissionRequest(suggestions: lintRule))?.suggestedAllowRule)
        let reduced = CodexPermissionHook.response(forActionResponse: .permissionAllowingRule(claude))
        XCTAssertTrue(reduced.contains(#""behavior":"allow""#))
        XCTAssertFalse(reduced.contains("updatedPermissions"), "elsewhere an accepted rule only allows this request")
    }

    func testPlainAllowCarriesNoPermissionUpdate() {
        let output = ClaudePermissionHook.response(forActionResponse: .permission(.allow))
        XCTAssertFalse(output.contains("updatedPermissions"))
        XCTAssertTrue(ClaudePermissionHook.response(forActionResponse: .permission(.deny)).contains(#""behavior":"deny""#))
    }

    func testOversizedSuggestionsAreRefused() {
        let many = (0..<9).map { #"{"toolName":"Bash","ruleContent":"cmd \#($0)"}"# }.joined(separator: ",")
        let tooMany = #"[{"type":"addRules","rules":["# + many + #"],"behavior":"allow","destination":"session"}]"#
        XCTAssertNil(ClaudePermissionHook.decodeRequest(permissionRequest(suggestions: tooMany))?.suggestedAllowRule)
        let long = String(repeating: "a", count: AgentPermissionRule.maximumRuleContentCharacters + 1)
        let tooLong = #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":""# + long + #""}],"behavior":"allow","destination":"session"}]"#
        XCTAssertNil(ClaudePermissionHook.decodeRequest(permissionRequest(suggestions: tooLong))?.suggestedAllowRule)
    }
}

/// The store accepts only the request's own suggestion.
@MainActor
final class SuggestedAllowRuleStoreTests: XCTestCase {
    private func rule(_ content: String) throws -> AgentPermissionRule {
        let json = #"{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":""# + content + #""}],"behavior":"allow","destination":"localSettings"}"#
        return try XCTUnwrap(AgentPermissionRule(suggestion: JSONDecoder().decode(HookJSONValue.self, from: Data(json.utf8))))
    }

    func testAcceptingTheSuggestedRuleResolvesWithIt() async throws {
        let store = TaskStore.mock(tasks: [])
        let suggested = try rule("npm run lint:*")
        let request = AgentActionRequest(source: "claude-code", sessionId: "11111111-1111-4111-8111-111111111111",
                                         kind: .permission, title: "Approve Bash", message: "Lint",
                                         suggestedAllowRule: suggested)
        let pending = Task { await store.awaitActionResponse(for: request) }
        await waitUntilPending(store, request.id)

        XCTAssertFalse(store.respond(to: request.id, acceptingSuggestedRule: try rule("rm -rf *")),
                       "a rule the request did not carry is refused")
        XCTAssertTrue(store.respond(to: request.id, acceptingSuggestedRule: suggested))
        let response = await pending.value
        XCTAssertEqual(response, .permissionAllowingRule(suggested))
        XCTAssertFalse(store.respond(to: request.id, acceptingSuggestedRule: suggested), "only once")
    }

    func testARequestWithoutASuggestionCannotBeAlwaysAllowed() async throws {
        let store = TaskStore.mock(tasks: [])
        let request = AgentActionRequest(source: "claude-code", sessionId: "11111111-1111-4111-8111-111111111111",
                                         kind: .permission, title: "Approve Bash", message: "Lint")
        let pending = Task { await store.awaitActionResponse(for: request) }
        await waitUntilPending(store, request.id)
        XCTAssertFalse(store.respond(to: request.id, acceptingSuggestedRule: try rule("npm run lint:*")))
        XCTAssertTrue(store.respond(to: request.id, decision: .deny))
        let response = await pending.value
        XCTAssertEqual(response, .permission(.deny))
    }

    func testOnlyPermissionRequestsCarryASuggestion() throws {
        let question = AgentActionRequest(source: "claude-code", sessionId: "11111111-1111-4111-8111-111111111111",
                                          kind: .question, title: "Q", message: "Q",
                                          suggestedAllowRule: try rule("x"))
        XCTAssertNil(question.suggestedAllowRule)
    }

    private func waitUntilPending(_ store: TaskStore, _ id: UUID) async {
        let deadline = Date().addingTimeInterval(5)
        while !store.pendingActionRequests.contains(where: { $0.id == id }), Date() < deadline {
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
    }
}
