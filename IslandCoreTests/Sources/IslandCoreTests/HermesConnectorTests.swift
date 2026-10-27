import Foundation
import XCTest
@testable import IslandCore

final class HermesConnectorTests: XCTestCase {
    private func event(_ kind: String, session: String = "hermes-1", turn: String? = nil,
                       extra: String = "{}") -> LocalAgentEvent? {
        let turnField = turn.map { ",\"turn_id\":\"\($0)\"" } ?? ""
        return LocalAgentDescriptor.hermes.decodeEvent(Data("""
        {"hook_event_name":"\(kind)","session_id":"\(session)","cwd":"/private/Project","extra":\(extra)\(turnField)}
        """.utf8))
    }

    func testDescriptorIsPreviewObserverWithIndependentVendorConsent() {
        let descriptor = LocalAgentDescriptor.hermes
        XCTAssertEqual(descriptor.releaseStage, .preview)
        XCTAssertEqual(descriptor.hookActivationRequirement, .reviewInAgent(command: "hermes --profile default plugins enable dev-island"))
        XCTAssertEqual(descriptor.configPath, "~/.hermes/config.yaml")
        XCTAssertEqual(descriptor.capabilities.permissionRequests, .observeOnly)
        XCTAssertEqual(descriptor.capabilities.questionRequests, .unavailable)
        XCTAssertNil(descriptor.decodeActionRequest)
        XCTAssertNil(descriptor.encodeActionResponse)
        XCTAssertTrue(descriptor.actionHookEvents.isEmpty)
        XCTAssertTrue(LocalAgentRegistry.all.contains { $0.source == "hermes" })
    }

    func testCanonicalLifecycleAndApprovalSequence() async {
        let connector = LocalAgentConnector(descriptor: .hermes)
        var tasks = await connector.apply(event("on_session_start"))
        XCTAssertEqual(tasks.first?.source, "hermes")
        XCTAssertEqual(tasks.first?.status, .running)
        tasks = await connector.apply(event("pre_approval_request", extra: #"{"surface":"cli"}"#))
        XCTAssertEqual(tasks.first?.status, .waiting)
        XCTAssertEqual(tasks.first?.waitingMessage, "Approval needed in Hermes Agent")
        tasks = await connector.apply(event("post_approval_response", extra: #"{"surface":"cli","choice":"deny"}"#))
        XCTAssertEqual(tasks.first?.status, .running)
        tasks = await connector.apply(event("on_session_end", extra: #"{"completed":true,"failed":false,"interrupted":false}"#))
        XCTAssertEqual(tasks.first?.status, .completed)
        tasks = await connector.apply(event("pre_llm_call"))
        XCTAssertEqual(tasks.first?.status, .running)
        tasks = await connector.apply(event("on_session_finalize"))
        XCTAssertTrue(tasks.isEmpty)
    }

    func testTurnEndIsNotSessionEndAndDoesNotInventSuccess() {
        XCTAssertEqual(event("on_session_end", extra: #"{"failed":true}"#)?.action, .failed(phase: "Turn failed"))
        XCTAssertEqual(event("on_session_end", extra: #"{"interrupted":true}"#)?.action, .completed(phase: "Interrupted"))
        XCTAssertEqual(event("on_session_end")?.action, .ignored)
        XCTAssertEqual(event("on_session_end", extra: #"{"completed":false,"failed":false}"#)?.action, .ignored)
        XCTAssertEqual(event("pre_approval_request", extra: #"{"surface":"smart"}"#)?.action, .ignored)
        XCTAssertEqual(event("post_approval_response", extra: #"{"surface":"smart"}"#)?.action, .ignored)
    }

    func testUncorrelatedAndMalformedEventsAreDropped() {
        XCTAssertNil(event("pre_approval_request", session: ""))
        XCTAssertNil(event("pre_approval_request", session: "   "))
        XCTAssertNil(event("pre_approval_request", session: String(repeating: "x", count: 257)))
        XCTAssertNil(event("on_session_reset"))
        XCTAssertNil(event("on_session_end", extra: #"{"completed":"true"}"#))
        XCTAssertNil(LocalAgentDescriptor.hermes.decodeEvent(Data(#"{"hook_event_name":"pre_approval_request","extra":{"session_key":"default"}}"#.utf8)))
    }

    func testRawSensitiveFieldsCannotEnterNormalizedState() throws {
        let normalized = try XCTUnwrap(event("pre_approval_request", extra: #"{"surface":"cli","command":"secret command","description":"secret text","conversation_history":["secret prompt"],"error":"secret error"}"#))
        XCTAssertEqual(normalized.action, .waiting(phase: "Needs approval", message: "Approval needed in Hermes Agent"))
        XCTAssertFalse(String(describing: normalized).contains("secret"))
    }

    func testDelayedPriorTurnCallbacksCannotRewriteNewTurnApproval() async {
        let connector = LocalAgentConnector(descriptor: .hermes)
        _ = await connector.apply(event("pre_llm_call", turn: "turn-a"))
        _ = await connector.apply(event("pre_approval_request", turn: "turn-a"))
        _ = await connector.apply(event("pre_llm_call", turn: "turn-b"))
        let waiting = await connector.apply(event("pre_approval_request", turn: "turn-b"))

        for late in [event("post_approval_response", turn: "turn-a"),
                     event("pre_llm_call", turn: "turn-a"),
                     event("pre_approval_request", turn: "turn-a"),
                     event("on_session_end", turn: "turn-a", extra: #"{"completed":true}"#)] {
            let tasks = await connector.apply(late)
            XCTAssertEqual(tasks, waiting, "An older callback must not remove or repaint the newer approval")
        }
        let resumed = await connector.apply(event("post_approval_response", turn: "turn-b"))
        XCTAssertEqual(resumed.first?.status, .running)
        let completed = await connector.apply(event("on_session_end", turn: "turn-b", extra: #"{"completed":true}"#))
        XCTAssertEqual(completed.first?.status, .completed)
    }

    func testMultipleApprovalsInOneTurnResumeUntilItsTerminalThenNextTurnCanStart() async {
        let connector = LocalAgentConnector(descriptor: .hermes)
        _ = await connector.apply(event("pre_llm_call", turn: "turn-a"))
        for _ in 0..<2 {
            let waiting = await connector.apply(event("pre_approval_request", turn: "turn-a"))
            XCTAssertEqual(waiting.first?.status, .waiting)
            let resumed = await connector.apply(event("post_approval_response", turn: "turn-a"))
            XCTAssertEqual(resumed.first?.status, .running)
        }
        let failed = await connector.apply(event("on_session_end", turn: "turn-a", extra: #"{"failed":true}"#))
        let late = await connector.apply(event("post_approval_response", turn: "turn-a"))
        XCTAssertEqual(late, failed)
        let next = await connector.apply(event("pre_llm_call", turn: "turn-b"))
        XCTAssertEqual(next.first?.status, .running)
    }

    func testTurnOrderingIsPerSessionAndFinalizeClearsTheOldIdentity() async {
        let connector = LocalAgentConnector(descriptor: .hermes)
        _ = await connector.apply(event("pre_llm_call", session: "first", turn: "turn-a"))
        _ = await connector.apply(event("pre_llm_call", session: "first", turn: "turn-b"))
        let independent = await connector.apply(event("pre_llm_call", session: "second", turn: "turn-a"))
        XCTAssertEqual(independent.first { $0.id == "second" }?.status, .running)
        _ = await connector.apply(event("on_session_finalize", session: "first"))
        let fresh = await connector.apply(event("pre_llm_call", session: "first", turn: "turn-a"))
        XCTAssertEqual(fresh.first { $0.id == "first" }?.status, .running)
    }

    func testUnknownAndLegacyTurnIdentitiesKeepTheirExistingBestEffortBehavior() async {
        let connector = LocalAgentConnector(descriptor: .hermes)
        _ = await connector.apply(event("pre_llm_call", turn: "known"))
        let unknown = await connector.apply(event("on_session_end", turn: "unseen", extra: #"{"completed":true}"#))
        XCTAssertEqual(unknown.first?.status, .completed)
        let legacy = await connector.apply(event("post_approval_response", turn: ""))
        XCTAssertEqual(legacy.first?.status, .running, "Empty native legacy context means no turn identity")
        let ended = await connector.apply(event("on_session_end", extra: #"{"failed":true}"#))
        XCTAssertEqual(ended.first?.status, .failed)
    }

    func testTurnIdentityIsBoundedAndRetainsItsPolicyThroughTerminalEnrichment() throws {
        let original = try XCTUnwrap(event("pre_llm_call", turn: " turn-a "))
        XCTAssertEqual(original.generationId, "turn-a")
        XCTAssertTrue(original.rejectsSupersededGenerationRestart)
        XCTAssertEqual(original.withJumpContext(nil), original)
        XCTAssertFalse(try XCTUnwrap(event("pre_llm_call")).rejectsSupersededGenerationRestart)
        let invalidValues: [Any] = [" ", String(repeating: "a", count: 257), String(repeating: "é", count: 129),
                                   "id\nline", "id\u{200B}line", 42, ["turn"]]
        for invalid in invalidValues {
            let data = try JSONSerialization.data(withJSONObject: [
                "hook_event_name": "pre_llm_call", "session_id": "hermes-1", "turn_id": invalid,
            ])
            XCTAssertNil(LocalAgentDescriptor.hermes.decodeEvent(data))
        }
    }
}
