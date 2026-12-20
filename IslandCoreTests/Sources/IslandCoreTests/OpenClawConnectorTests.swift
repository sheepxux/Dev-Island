import Foundation
import XCTest
@testable import IslandCore

final class OpenClawConnectorTests: XCTestCase {
    private func event(
        _ kind: OpenClawEvent.Kind,
        sequence: Int64 = 1,
        run: String? = "run-1",
        key: String = "agent:main:main",
        observer: String? = "observer-1",
        schema: Int = OpenClawEvent.currentSchemaVersion
    ) -> OpenClawEvent {
        OpenClawEvent(
            schemaVersion: schema, event: kind, sessionKey: key,
            sessionId: "transcript-1", cwd: "/w/Project",
            observerId: observer, eventSequence: sequence, runId: run
        )
    }

    func testDescriptorRemainsPreviewAndObservationOnly() {
        let descriptor = LocalAgentDescriptor.openClaw
        XCTAssertEqual(descriptor.source, "openclaw")
        XCTAssertEqual(descriptor.releaseStage, .preview)
        XCTAssertEqual(descriptor.hookActivationRequirement, .reviewInAgent(command: "openclaw gateway restart --safe"))
        XCTAssertEqual(descriptor.configPath, "~/.openclaw/openclaw.json")
        XCTAssertEqual(descriptor.hookEvents, OpenClawHookPack.events)
        XCTAssertEqual(descriptor.appCandidates, ["ai.openclaw.mac"])
        XCTAssertFalse(descriptor.usesTerminalFallback)
        XCTAssertEqual(descriptor.capabilities, .lifecycleOnly)
        XCTAssertTrue(descriptor.actionHookEvents.isEmpty)
        XCTAssertNil(descriptor.decodeActionRequest)
        XCTAssertNil(descriptor.encodeActionResponse)
        XCTAssertNotNil(descriptor.managedHookPackRenderer)
        XCTAssertFalse(descriptor.installsCommandHooks)
        XCTAssertEqual(descriptor.endpointPath, "/hooks/openclaw")
    }

    func testPrivacyEnvelopeIgnoresVendorContent() async throws {
        let json = #"""
        {"schema_version":2,"event":"run:start","session_key":"agent:main:main",
         "session_id":"transcript-private","observer_id":"observer-1","event_sequence":1,
         "run_id":"run-1","cwd":"/w/Project","prompt":"REDACT-ME",
         "messages":[{"content":"REDACT-ME"}],"sender_name":"Private Person",
         "cfg":{"gateway":{"auth":{"token":"sk-private"}}}}
        """#
        let decoded = try XCTUnwrap(LocalAgentDescriptor.openClaw.decodeEvent(Data(json.utf8)))
        XCTAssertEqual(decoded.runObservation?.runId, "run-1")
        let connector = LocalAgentConnector(descriptor: .openClaw)
        let tasks = await connector.apply(decoded)
        let task = try XCTUnwrap(tasks.first)
        XCTAssertEqual(task.status, .running)
        XCTAssertEqual(task.title, "Project")
        let text = "\(task.id) \(task.title) \(task.currentPhase ?? "") \(task.waitingMessage ?? "")"
        for secret in ["REDACT-ME", "Private Person", "sk-private", "transcript-private"] {
            XCTAssertFalse(text.contains(secret))
        }
    }

    func testLegacyHooksAreReceiptOnlyIncludingDeliveryAndStop() async {
        let connector = LocalAgentConnector(descriptor: .openClaw)
        for kind: OpenClawEvent.Kind in [.agentBootstrap, .messageReceived, .messageSent, .commandStop, .commandReset, .commandNew] {
            XCTAssertEqual(event(kind, schema: 1).normalized?.action, .ignored)
            let tasks = await connector.apply(event(kind, schema: 1))
            XCTAssertTrue(tasks.isEmpty)
        }
        _ = await connector.apply(event(.runStart))
        let tasks = await connector.apply(event(.messageSent, schema: 1))
        XCTAssertEqual(tasks.first?.status, .running)
    }

    func testNativeRunCompletesWithoutMessageDelivery() async {
        let connector = LocalAgentConnector(descriptor: .openClaw)
        var tasks = await connector.apply(event(.runStart))
        XCTAssertEqual(tasks.first?.status, .running)
        tasks = await connector.apply(event(.runEnd, sequence: 2))
        XCTAssertEqual(tasks.first?.status, .completed)
        XCTAssertNil(tasks.first?.currentPhase)
    }

    func testExplicitCancellationAndAmbiguousErrorAreDifferent() async {
        let connector = LocalAgentConnector(descriptor: .openClaw)
        _ = await connector.apply(event(.runStart))
        var tasks = await connector.apply(event(.runCancelled, sequence: 2))
        XCTAssertEqual(tasks.first?.status, .completed)
        XCTAssertEqual(tasks.first?.currentPhase, "Stopped")
        _ = await connector.apply(event(.runStart, sequence: 3, run: "run-2"))
        tasks = await connector.apply(event(.runUnobserved, sequence: 4, run: "run-2"))
        XCTAssertTrue(tasks.isEmpty, "an ambiguous intermediate error is not a whole-run failure")
        tasks = await connector.apply(event(.runStart, sequence: 5, run: "run-2"))
        XCTAssertEqual(tasks.first?.status, .running, "a natively observed retry can resume the same run")
        tasks = await connector.apply(event(.runEnd, sequence: 6, run: "run-2"))
        XCTAssertEqual(tasks.first?.status, .completed)
    }

    func testUnknownTerminalCannotCreateOrFinishAnotherRun() async {
        let connector = LocalAgentConnector(descriptor: .openClaw)
        var tasks = await connector.apply(event(.runEnd, sequence: 2, run: "unknown"))
        XCTAssertTrue(tasks.isEmpty)
        tasks = await connector.apply(event(.runStart, sequence: 3))
        XCTAssertEqual(tasks.first?.status, .running)
        tasks = await connector.apply(event(.runEnd, sequence: 4, run: "unknown"))
        XCTAssertEqual(tasks.first?.status, .running)
    }

    func testTerminalBeforeStartAndDuplicatesCannotResurrect() async {
        let connector = LocalAgentConnector(descriptor: .openClaw)
        _ = await connector.apply(event(.runEnd, sequence: 2))
        var tasks = await connector.apply(event(.runStart))
        XCTAssertTrue(tasks.isEmpty)
        _ = await connector.apply(event(.runStart, sequence: 3))
        _ = await connector.apply(event(.runEnd, sequence: 4))
        tasks = await connector.apply(event(.runStart, sequence: 3))
        XCTAssertEqual(tasks.first?.status, .completed)
    }

    func testResetRetainsOrderingAfterCardRemoval() async {
        let connector = LocalAgentConnector(descriptor: .openClaw)
        _ = await connector.apply(event(.runStart))
        var tasks = await connector.apply(event(.commandReset, sequence: 3, run: nil))
        XCTAssertTrue(tasks.isEmpty)
        tasks = await connector.apply(event(.runStart, sequence: 2, run: "late"))
        XCTAssertTrue(tasks.isEmpty)
        tasks = await connector.apply(event(.runEnd, sequence: 4))
        XCTAssertTrue(tasks.isEmpty)
        tasks = await connector.apply(event(.runStart, sequence: 5, run: "new"))
        XCTAssertEqual(tasks.first?.status, .running)
        tasks = await connector.apply(event(.runEnd, sequence: 6, run: "run-1"))
        XCTAssertEqual(tasks.first?.status, .running)
    }

    func testOverlappingRunsRemainRunningUntilBothEnd() async {
        let connector = LocalAgentConnector(descriptor: .openClaw)
        _ = await connector.apply(event(.runStart))
        _ = await connector.apply(event(.runStart, sequence: 2, run: "run-2"))
        var tasks = await connector.apply(event(.runCancelled, sequence: 3, run: "run-2"))
        XCTAssertEqual(tasks.first?.status, .running)
        tasks = await connector.apply(event(.runEnd, sequence: 4))
        XCTAssertEqual(tasks.first?.status, .completed)
        XCTAssertEqual(tasks.first?.currentPhase, "Stopped", "latest run determines the eventual session outcome")
    }

    func testUnobservedRunDoesNotRemoveAnotherActiveRun() async {
        let connector = LocalAgentConnector(descriptor: .openClaw)
        _ = await connector.apply(event(.runStart))
        _ = await connector.apply(event(.runStart, sequence: 2, run: "run-2"))
        var tasks = await connector.apply(event(.runUnobserved, sequence: 3))
        XCTAssertEqual(tasks.first?.status, .running)
        tasks = await connector.apply(event(.runEnd, sequence: 4, run: "run-2"))
        XCTAssertEqual(tasks.first?.status, .completed)
    }

    func testGatewayObserverRestartRetiresOldRunState() async {
        let connector = LocalAgentConnector(descriptor: .openClaw)
        _ = await connector.apply(event(.runStart, key: "agent:main:old"))
        var tasks = await connector.apply(event(.runStart, observer: "observer-2"))
        XCTAssertEqual(tasks.map(\.id), ["agent:main:main"])
        tasks = await connector.apply(event(.runEnd, sequence: 9))
        XCTAssertEqual(tasks.first?.status, .running)
        tasks = await connector.apply(event(.runStart, sequence: 10, key: "agent:main:old"))
        XCTAssertEqual(tasks.map(\.id), ["agent:main:main"])
    }

    func testIndependentSessionsAndTranscriptIsNotRunIdentity() async {
        let connector = LocalAgentConnector(descriptor: .openClaw)
        _ = await connector.apply(event(.runStart, key: "agent:main:one"))
        _ = await connector.apply(event(.runStart, sequence: 2, run: "run-2", key: "agent:main:two"))
        let tasks = await connector.apply(event(.runEnd, sequence: 3, key: "agent:main:one"))
        XCTAssertEqual(tasks.first { $0.id == "agent:main:one" }?.status, .completed)
        XCTAssertEqual(tasks.first { $0.id == "agent:main:two" }?.status, .running)
    }

    func testMalformedAndUnversionedRunMetadataIsRejected() {
        XCTAssertNil(event(.runStart, schema: 1).normalized)
        XCTAssertNil(event(.runStart, schema: 3).normalized)
        XCTAssertNil(event(.runStart, observer: nil).normalized)
        XCTAssertNil(event(.runStart, run: nil).normalized)
        XCTAssertNil(event(.runStart, sequence: 0).normalized)
        XCTAssertNil(event(.runStart, sequence: 9_007_199_254_740_992).normalized)
        XCTAssertNil(event(.runStart, run: String(repeating: "k", count: 257)).normalized)
        XCTAssertNil(event(.runStart, key: "agent:main:a\nb").normalized)
        XCTAssertNil(event(.agentBootstrap).normalized)
        XCTAssertNil(LocalAgentDescriptor.openClaw.decodeEvent(Data("not-json".utf8)))
        XCTAssertNil(LocalAgentDescriptor.openClaw.decodeEvent(Data(#"{"schema_version":2,"event":"run:unknown","session_key":"agent:main:main"}"#.utf8)))
    }

    func testBackgroundSessionKeysNeverEnterTheIsland() {
        for key in ["agent:main:main", "agent:ops:feishu:chat:oc_abc", "Agent:Main:Main"] {
            XCTAssertTrue(OpenClawSessionKeyPolicy.isConversation(key))
            XCTAssertNotNil(event(.runStart, key: key).normalized)
        }
        for key in ["gateway:startup", "cron:daily", "agent:main:cron:daily", "agent:main:hook:incoming", "agent:main:subagent:abc", "agent:main:main:subagent:abc", "agent:main:heartbeat", "agent:main:main:heartbeat", "agent::main", "agent:main:", ""] {
            XCTAssertFalse(OpenClawSessionKeyPolicy.isConversation(key), key)
            XCTAssertNil(event(.runStart, key: key).normalized, key)
        }
    }

    func testRunBookkeepingCapacityFailsClosedWithoutEndingOtherRuns() {
        var table = LocalRunObservationTable()
        for index in 1...LocalRunObservationTable.maximumRunsPerSession {
            let start = LocalRunObservation(observerId: "observer", sequence: Int64(index), runId: "run-\(index)", kind: .start)!
            XCTAssertEqual(table.resolve(start, sessionId: "session").action, .running)
        }
        let overflow = LocalRunObservation(observerId: "observer", sequence: 100, runId: "overflow", kind: .start)!
        XCTAssertNil(table.resolve(overflow, sessionId: "session").action)
        let terminal = LocalRunObservation(observerId: "observer", sequence: 101, runId: "overflow", kind: .completed)!
        XCTAssertNil(table.resolve(terminal, sessionId: "session").action)
        let knownTerminal = LocalRunObservation(observerId: "observer", sequence: 102, runId: "run-1", kind: .completed)!
        XCTAssertEqual(table.resolve(knownTerminal, sessionId: "session").action, .running)
        for index in 2...LocalRunObservationTable.maximumRunsPerSession {
            let terminal = LocalRunObservation(observerId: "observer", sequence: Int64(102 + index), runId: "run-\(index)", kind: .completed)!
            XCTAssertEqual(
                table.resolve(terminal, sessionId: "session").action,
                index == LocalRunObservationTable.maximumRunsPerSession ? .sessionEnd : .running,
                "capacity loss cannot prove all of the session's work completed"
            )
        }
    }
}
