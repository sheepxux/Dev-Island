import Foundation
import XCTest
@testable import IslandCore

final class HermesConnectorTests: XCTestCase {
    private func event(_ kind: String, session: String = "hermes-1", extra: String = "{}") -> LocalAgentEvent? {
        LocalAgentDescriptor.hermes.decodeEvent(Data("""
        {"hook_event_name":"\(kind)","session_id":"\(session)","cwd":"/private/Project","extra":\(extra)}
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
}
