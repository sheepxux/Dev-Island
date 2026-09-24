import Foundation
import XCTest
@testable import IslandCore

final class OpenClawConnectorTests: XCTestCase {
    private func decode(_ json: String) throws -> OpenClawEvent {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(OpenClawEvent.self, from: Data(json.utf8))
    }

    private func event(
        _ kind: OpenClawEvent.Kind,
        key: String = "agent:main:telegram:group:-100123",
        cwd: String? = "/Users/dev/Project",
        success: Bool? = nil,
        schema: Int = OpenClawEvent.currentSchemaVersion
    ) -> OpenClawEvent {
        OpenClawEvent(
            schemaVersion: schema,
            event: kind,
            sessionKey: key,
            sessionId: "transcript-1",
            agentId: "main",
            cwd: cwd,
            channelId: "telegram",
            success: success
        )
    }

    func testDescriptorPinsOpenClawPreviewLifecycleOnlyContract() {
        let descriptor = LocalAgentDescriptor.openClaw

        XCTAssertEqual(descriptor.source, "openclaw")
        XCTAssertEqual(descriptor.displayName, "OpenClaw")
        XCTAssertEqual(descriptor.releaseStage, .preview)
        XCTAssertEqual(
            descriptor.hookActivationRequirement,
            .reviewInAgent(command: "openclaw gateway restart --safe")
        )
        XCTAssertEqual(descriptor.configPath, "~/.openclaw/openclaw.json")
        XCTAssertEqual(
            descriptor.hookEvents,
            ["agent:bootstrap", "message:received", "message:sent", "command:new", "command:reset", "command:stop"]
        )
        XCTAssertEqual(descriptor.appCandidates, ["ai.openclaw.mac"])
        XCTAssertFalse(descriptor.usesTerminalFallback)
        XCTAssertEqual(descriptor.capabilities, .lifecycleOnly)
        XCTAssertEqual(descriptor.capabilities.permissionRequests, .unavailable)
        XCTAssertTrue(descriptor.actionHookEvents.isEmpty)
        XCTAssertNil(descriptor.decodeActionRequest)
        XCTAssertNil(descriptor.encodeActionResponse)
        XCTAssertNil(descriptor.standalonePluginRenderer)
        XCTAssertNotNil(descriptor.managedHookPackRenderer)
        XCTAssertFalse(descriptor.installsCommandHooks)
        XCTAssertEqual(descriptor.endpointPath, "/hooks/openclaw")
        guard case .managedHookPack = descriptor.hookEntryStyle else {
            return XCTFail("OpenClaw is configured through a managed hook pack")
        }
        XCTAssertEqual(LocalAgentRegistry.descriptor(for: "openclaw")?.source, "openclaw")
    }

    func testPinnedPrivacyEnvelopeIgnoresVendorContentAndMetadata() async throws {
        let decoded = try decode(#"""
        {
          "schema_version": 1,
          "event": "message:received",
          "session_key": "agent:main:telegram:group:-100123",
          "session_id": "transcript-privacy",
          "agent_id": "main",
          "channel_id": "telegram",
          "cwd": "/Users/dev/PrivateProject",
          "content": "REDACT-ME private message body",
          "from": "telegram:group:-100123",
          "to": "telegram:group:-100123",
          "sender_id": "12345",
          "sender_name": "Private Person",
          "metadata": {"guildId": "private-guild"},
          "cfg": {"gateway": {"auth": {"token": "sk-private"}}},
          "bootstrap_files": [{"name": "AGENTS.md", "content": "private instructions"}],
          "future": {"assistant_output": "private model content"}
        }
        """#)

        XCTAssertEqual(decoded.event, .messageReceived)
        XCTAssertEqual(decoded.sessionKey, "agent:main:telegram:group:-100123")
        XCTAssertEqual(decoded.sessionId, "transcript-privacy")
        XCTAssertEqual(decoded.channelId, "telegram")
        XCTAssertEqual(decoded.normalized?.sessionId, "agent:main:telegram:group:-100123")
        XCTAssertEqual(decoded.normalized?.action, .running)

        let connector = LocalAgentConnector(descriptor: .openClaw)
        let tasks = await connector.apply(decoded)
        let task = try XCTUnwrap(tasks.first)
        XCTAssertEqual(task.source, "openclaw")
        XCTAssertEqual(task.title, "PrivateProject")
        let persisted = "\(task.id) \(task.title) \(task.currentPhase ?? "") \(task.waitingMessage ?? "")"
        XCTAssertFalse(persisted.contains("REDACT-ME"))
        XCTAssertFalse(persisted.contains("Private Person"))
        XCTAssertFalse(persisted.contains("sk-private"))
    }

    func testLifecycleMappingAcrossEveryEnvelopeEvent() async throws {
        let connector = LocalAgentConnector(descriptor: .openClaw)

        var tasks = await connector.apply(event(.agentBootstrap))
        XCTAssertEqual(tasks.single?.status, .running)
        XCTAssertEqual(tasks.single?.title, "Project")

        tasks = await connector.apply(event(.messageReceived, cwd: nil))
        XCTAssertEqual(tasks.single?.status, .running)

        tasks = await connector.apply(event(.messageSent, cwd: nil, success: true))
        XCTAssertEqual(tasks.single?.status, .completed)
        XCTAssertEqual(tasks.single?.currentPhase, "Message sent")

        tasks = await connector.apply(event(.messageReceived, cwd: nil))
        XCTAssertEqual(tasks.single?.status, .running)

        tasks = await connector.apply(event(.messageSent, cwd: nil, success: false))
        XCTAssertEqual(tasks.single?.status, .failed)
        XCTAssertEqual(tasks.single?.currentPhase, "Delivery failed")

        tasks = await connector.apply(event(.messageReceived, cwd: nil))
        XCTAssertEqual(tasks.single?.status, .running)

        tasks = await connector.apply(event(.messageSent, cwd: nil))
        XCTAssertEqual(tasks.single?.status, .running, "a missing delivery outcome cannot prove completion")

        tasks = await connector.apply(event(.messageReceived, cwd: nil))
        tasks = await connector.apply(event(.commandStop, cwd: nil))
        XCTAssertEqual(tasks.single?.status, .completed)
        XCTAssertEqual(tasks.single?.currentPhase, "Stopped")

        tasks = await connector.apply(event(.commandNew, cwd: nil))
        XCTAssertTrue(tasks.isEmpty, "/new ends the conversation's task")

        tasks = await connector.apply(event(.messageReceived))
        XCTAssertEqual(tasks.single?.status, .running)
        tasks = await connector.apply(event(.commandReset, cwd: nil))
        XCTAssertTrue(tasks.isEmpty, "/reset ends the conversation's task")
    }

    func testRepeatedBootstrapWithinOneTurnIsIdempotent() async {
        let connector = LocalAgentConnector(descriptor: .openClaw)
        _ = await connector.apply(event(.messageReceived))
        _ = await connector.apply(event(.agentBootstrap))
        let tasks = await connector.apply(event(.agentBootstrap))

        XCTAssertEqual(tasks.count, 1, "model fallback retries repeat agent:bootstrap without a new session")
        XCTAssertEqual(tasks.single?.status, .running)
    }

    func testSchemaSessionKeyAndEventAllowlistRejectsUnsupportedPayloads() {
        XCTAssertNil(event(.messageReceived, schema: 2).normalized)
        XCTAssertNil(event(.messageReceived, schema: 0).normalized)
        XCTAssertNil(event(.messageReceived, key: " \n").normalized)
        XCTAssertNil(event(.messageReceived, key: "agent:main:" + String(repeating: "k", count: 300)).normalized)

        XCTAssertNil(LocalAgentDescriptor.openClaw.decodeEvent(Data("not-json".utf8)))
        XCTAssertNil(LocalAgentDescriptor.openClaw.decodeEvent(Data(#"""
        {"schema_version":1,"event":"session:compact:after","session_key":"agent:main:main"}
        """#.utf8)))
        XCTAssertNil(LocalAgentDescriptor.openClaw.decodeEvent(Data(#"""
        {"schema_version":1,"event":"gateway:startup","session_key":"gateway:startup"}
        """#.utf8)))
        XCTAssertNil(LocalAgentDescriptor.openClaw.decodeEvent(Data(#"""
        {"schema_version":1,"event":"message:received"}
        """#.utf8)))
        XCTAssertEqual(
            LocalAgentDescriptor.openClaw.decodeEvent(Data(#"""
            {"schema_version":1,"event":"message:sent","session_key":"agent:main:main","success":false}
            """#.utf8))?.action,
            .failed(phase: "Delivery failed")
        )
    }

    func testBackgroundSessionKeysNeverEnterTheIsland() {
        let accepted = [
            "agent:main:main",
            "agent:main:telegram:group:-100123",
            "agent:ops:feishu:chat:oc_abc",
            "agent:main:webchat:direct:local",
            "Agent:Main:Main",
        ]
        for key in accepted {
            XCTAssertTrue(OpenClawSessionKeyPolicy.isConversation(key), key)
            XCTAssertEqual(event(.messageReceived, key: key).normalized?.sessionId, key)
        }

        let dropped = [
            "gateway:startup", "gateway:shutdown", "gateway:pre-restart",
            "cron:daily", "hook:webhook-1",
            "agent:main:cron:daily:run:1", "agent:main:hook:incoming",
            "agent:main:subagent:abc", "agent:main:main:subagent:abc",
            "agent:main:heartbeat", "agent:main:main:heartbeat",
            "agent::main", "agent:main", "agent:main:", "",
        ]
        for key in dropped {
            XCTAssertFalse(OpenClawSessionKeyPolicy.isConversation(key), key)
            XCTAssertNil(event(.messageReceived, key: key).normalized, key)
        }
    }

    func testMultipleConversationsRemainIndependent() async {
        let connector = LocalAgentConnector(descriptor: .openClaw)
        _ = await connector.apply(event(.agentBootstrap, key: "agent:main:one", cwd: "/w/One"))
        var tasks = await connector.apply(event(.agentBootstrap, key: "agent:main:two", cwd: "/w/Two"))
        XCTAssertEqual(Set(tasks.map(\.id)), ["agent:main:one", "agent:main:two"])

        tasks = await connector.apply(event(.messageSent, key: "agent:main:one", cwd: nil, success: true))
        XCTAssertEqual(tasks.first { $0.id == "agent:main:one" }?.status, .completed)
        XCTAssertEqual(tasks.first { $0.id == "agent:main:two" }?.status, .running)

        tasks = await connector.apply(event(.commandNew, key: "agent:main:one", cwd: nil))
        XCTAssertEqual(tasks.map(\.id), ["agent:main:two"])
        XCTAssertEqual(tasks.single?.title, "Two")
    }
}

private extension Array {
    var single: Element? { count == 1 ? first : nil }
}
