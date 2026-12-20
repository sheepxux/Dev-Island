import Foundation
import XCTest
import IslandCore
@testable import IslandAppLib

/// The Always allow action prints the exact rule and where Claude Code
/// keeps it, because the choice outlives the request.
final class SuggestedRulePresentationTests: XCTestCase {
    private func rule(destination: String, content: String? = "npm run lint:*") throws -> AgentPermissionRule {
        let ruleJSON = content.map { #"{"toolName":"Bash","ruleContent":""# + $0 + #""}"# } ?? #"{"toolName":"Bash"}"#
        let payload = #"{"hook_event_name":"PermissionRequest","session_id":"11111111-1111-4111-8111-111111111111","tool_name":"Bash","tool_input":{"command":"npm run lint"},"permission_suggestions":[{"type":"addRules","rules":["#
            + ruleJSON + #"],"behavior":"allow","destination":""# + destination + #""}]}"#
        let request = try XCTUnwrap(LocalAgentDescriptor.claudeCode.decodeActionRequest?(Data(payload.utf8)))
        return try XCTUnwrap(request.suggestedAllowRule)
    }

    func testCaptionNamesTheRuleAndItsDestination() throws {
        XCTAssertEqual(SuggestedRulePresentation.caption(try rule(destination: "localSettings"), language: .english),
                       "Saves Bash(npm run lint:*) to this project's local settings")
        XCTAssertEqual(SuggestedRulePresentation.caption(try rule(destination: "projectSettings"), language: .english),
                       "Saves Bash(npm run lint:*) to this project's shared settings")
        XCTAssertEqual(SuggestedRulePresentation.caption(try rule(destination: "userSettings"), language: .english),
                       "Saves Bash(npm run lint:*) for all your projects")
        XCTAssertEqual(SuggestedRulePresentation.caption(try rule(destination: "session"), language: .english),
                       "Saves Bash(npm run lint:*) for this session")
        XCTAssertEqual(SuggestedRulePresentation.caption(try rule(destination: "localSettings"), language: .simplifiedChinese),
                       "将 Bash(npm run lint:*) 保存到本项目的本地设置")
    }

    func testAWholeToolRuleSaysSoPlainly() throws {
        XCTAssertEqual(SuggestedRulePresentation.caption(try rule(destination: "session", content: nil), language: .english),
                       "Saves Bash for this session")
    }

    func testVoiceOverHearsTheActionAndTheRule() throws {
        XCTAssertEqual(SuggestedRulePresentation.accessibilityLabel(try rule(destination: "localSettings"), language: .english),
                       "Always allow, Saves Bash(npm run lint:*) to this project's local settings")
    }

    func testReceiptConfirmsTheRuleWasSent() throws {
        let request = AgentActionRequest(source: "claude-code", sessionId: "11111111-1111-4111-8111-111111111111",
                                         kind: .permission, title: "Approve Bash", message: "Lint")
        let receipt = ActionResponseReceiptPresentation.ruleAccepted(for: request, language: .english)
        XCTAssertEqual(receipt.title, "Always allowed")
        XCTAssertEqual(receipt.detail, "Response sent to Claude Code")
    }
}
