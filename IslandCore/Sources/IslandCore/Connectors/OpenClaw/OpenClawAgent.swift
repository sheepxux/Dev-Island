import Foundation

/// OpenClaw Preview registry row and normalized lifecycle semantics.
///
/// Pinned vendor contract: OpenClaw 2026.6.6 (`8c802aa`). The Gateway runs
/// agent turns for chat channels in-process and exposes coarse internal
/// hooks; Dev Island installs a managed hook pack that forwards six of them
/// as categorical envelopes. These hooks carry no actionable execution
/// approval request, so this connector observes lifecycle only and never
/// claims approval attention.
///
/// Status mapping (session id = Gateway session key):
///   agent:bootstrap / message:received -> .running
///   message:sent success == true      -> .completed("Message sent")
///   message:sent success missing      -> ignored
///   message:sent success == false     -> .failed("Delivery failed")
///   command:stop                      -> .completed("Stopped")
///   command:new / command:reset       -> session removed
extension LocalAgentDescriptor {
    public static let openClaw = LocalAgentDescriptor(
        source: "openclaw",
        displayName: "OpenClaw",
        settingsSubtitle: "Preview session lifecycle from the OpenClaw Gateway",
        releaseStage: .preview,
        hookActivationRequirement: .reviewInAgent(command: OpenClawHookPack.gatewayRestartCommand),
        configPath: "~/.openclaw/openclaw.json",
        hookEvents: OpenClawHookPack.events,
        hookEntryStyle: .managedHookPack,
        appCandidates: ["ai.openclaw.mac"],
        usesTerminalFallback: false,
        capabilities: .lifecycleOnly,
        managedHookPackRenderer: { port in
            OpenClawHookPack.render(port: port)
        },
        decodeEvent: { data in
            (Self.decodePayload(data) as OpenClawEvent?)?.normalized
        }
    )
}

/// Which Gateway session keys describe a conversation a person is having.
///
/// The handler drops background keys before transit; the decoder repeats the
/// check so a foreign poster cannot enter cron, hook, sentinel or subagent
/// runs into the island either.
public enum OpenClawSessionKeyPolicy {
    /// True for `agent:<id>:<conversation>` keys that are not cron runs,
    /// hook runs, subagent runs or explicitly named heartbeat keys. Gateway
    /// sentinel keys (`gateway:startup` …) fail the prefix test.
    public static func isConversation(_ key: String) -> Bool {
        let lower = key.lowercased()
        guard lower.hasPrefix("agent:") else { return false }
        let parts = lower.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 3, !parts[1].isEmpty else { return false }
        let rest = parts[2...].joined(separator: ":")
        guard !rest.isEmpty else { return false }
        for prefix in ["cron:", "hook:", "subagent:"] where rest.hasPrefix(prefix) {
            return false
        }
        return !lower.contains(":subagent:") && !lower.contains(":heartbeat")
    }
}

extension OpenClawEvent {
    public var normalized: LocalAgentEvent? {
        guard schemaVersion == OpenClawHookPack.schemaVersion,
              let id = LocalAgentEvent.validSessionId(sessionKey),
              OpenClawSessionKeyPolicy.isConversation(id)
        else { return nil }
        return LocalAgentEvent(sessionId: id, cwd: cwd, action: action)
    }

    private var action: LocalAgentEvent.Action {
        switch event {
        case .agentBootstrap, .messageReceived:
            return .running
        case .messageSent:
            guard let success else { return .ignored }
            return success
                ? .completed(phase: "Message sent")
                : .failed(phase: "Delivery failed")
        case .commandStop:
            return .completed(phase: "Stopped")
        case .commandNew, .commandReset:
            return .sessionEnd
        }
    }
}

extension LocalAgentConnector {
    /// Typed convenience for tests and previews.
    public func apply(_ event: OpenClawEvent, now: Date = .now) -> [AgentTask] {
        apply(event.normalized, now: now)
    }
}
