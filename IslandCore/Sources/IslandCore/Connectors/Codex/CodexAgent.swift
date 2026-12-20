import Foundation

/// Codex's registry row + payload semantics.
///
/// Status mapping:
///   SessionStart / UserPromptSubmit → .running
///   PermissionRequest               → .waiting (Codex is about to ask)
///   Stop                            → .completed
///   SessionEnd                      → session removed
extension LocalAgentDescriptor {
    public static let codex = LocalAgentDescriptor(
        source: "codex",
        displayName: "Codex",
        settingsSubtitle: "Track sessions and handle tool approvals in the island",
        hookActivationRequirement: .reviewInAgent(command: "/hooks"),
        configPath: "~/.codex/hooks.json",
        hookEvents: [
            "SessionStart", "UserPromptSubmit", "PermissionRequest",
            "Stop", "SessionEnd",
        ],
        hookEntryStyle: .nested,
        appCandidates: ["com.openai.codex"],  // Codex Desktop first
        usesTerminalFallback: true,           // CLI sessions live in a terminal
        capabilities: AgentCapabilities(permissionRequests: .bidirectional),
        actionHookEvents: ["PermissionRequest"],
        decodeActionRequest: { data in
            CodexPermissionHook.decodeRequest(data)
        },
        encodeActionResponse: { response in
            CodexPermissionHook.response(forActionResponse: response)
        },
        decodeEvent: { data in
            (Self.decodePayload(data) as CodexEvent?)?.normalized
        }
    )
}

extension CodexEvent {

    /// Translate to the connector's normalized vocabulary. `nil` when the
    /// payload carries no usable session identifier.
    public var normalized: LocalAgentEvent? {
        guard let id = LocalAgentEvent.validSessionId(sessionId) else { return nil }
        return LocalAgentEvent(sessionId: id, cwd: cwd, startsSession: startsNewSession, action: action)
    }

    /// A session beginning, as for Claude Code: a resume picks an old one
    /// up again. A version of Codex that gives no reason counts as a start.
    private var startsNewSession: Bool {
        guard hookEventName == .sessionStart else { return false }
        guard let reason = source?.value else { return true }
        return ["startup", "clear", "fork"].contains(reason)
    }

    private var action: LocalAgentEvent.Action {
        switch hookEventName {
        case .sessionStart, .userPromptSubmit:
            return .running
        case .permissionRequest:
            return .waiting(
                phase: "Needs approval",
                message: toolName.map { "Approval needed: \($0)" } ?? "Approval needed"
            )
        case .stop:
            return .completed(phase: nil)
        case .sessionEnd:
            return .sessionEnd
        }
    }
}

extension LocalAgentConnector {
    /// Typed convenience for tests and previews.
    public func apply(_ event: CodexEvent, now: Date = .now) -> [AgentTask] {
        apply(event.normalized, now: now)
    }
}
