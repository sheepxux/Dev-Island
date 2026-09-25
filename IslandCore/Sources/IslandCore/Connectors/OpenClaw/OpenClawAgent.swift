import Foundation

/// OpenClaw Preview observer, pinned to 2026.6.6 (`8c802aa`). Only native
/// user-triggered runs create cards. Delivery and bootstrap hooks cannot
/// prove execution state. Ambiguous retry/error observations remove their
/// run without claiming failure or completion; no timer guesses the result.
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
        guard let id = LocalAgentEvent.validSessionId(sessionKey),
              OpenClawSessionKeyPolicy.isConversation(id)
        else { return nil }
        // A Gateway still running the old module can report receipt, but
        // cannot fabricate task state while its installation is upgraded.
        if schemaVersion == 1 {
            switch event {
            case .agentBootstrap, .messageReceived, .messageSent, .commandStop, .commandNew, .commandReset:
                return LocalAgentEvent(sessionId: id, action: .ignored)
            default: return nil
            }
        }
        guard schemaVersion == Self.currentSchemaVersion else { return nil }
        let kind: LocalRunObservation.Kind
        switch event {
        case .runStart: kind = .start
        case .runEnd: kind = .completed
        case .runCancelled: kind = .cancelled
        case .runUnobserved: kind = .unobserved
        case .commandNew, .commandReset: kind = .reset
        default: return nil
        }
        guard let observation = LocalRunObservation(
            observerId: observerId, sequence: eventSequence, runId: runId, kind: kind
        ) else { return nil }
        return LocalAgentEvent(sessionId: id, cwd: cwd, runObservation: observation, action: .ignored)
    }
}

extension LocalAgentConnector {
    /// Typed convenience for tests and previews.
    public func apply(_ event: OpenClawEvent, now: Date = .now) -> [AgentTask] {
        apply(event.normalized, now: now)
    }
}
