import Foundation

/// Claude Code PermissionRequest wire contract.
/// Source of truth (verified 2026-08-26; `permission_suggestions` and
/// `updatedPermissions` verified 2026-11-07):
/// https://code.claude.com/docs/en/hooks#permissionrequest
enum ClaudePermissionHook {
    private static let codec = PermissionRequestHookCodec(
        source: "claude-code",
        displayName: "Claude Code",
        offersSuggestedAllowRule: true,
        // Answered through PreToolUse. Handed back, they are the Agent's to
        // ask: here they would be raw JSON, and allowing a question that way
        // would send no answers.
        excludedTools: ClaudeToolActivityPresentation.islandAnsweredTools,
        toolNamePresentation: { ClaudeToolNamePresentation.displayName($0) }
    )

    static func decodeRequest(_ data: Data) -> AgentActionRequest? {
        codec.decodeRequest(data)
    }

    static func response(for decision: AgentActionDecision?) -> String {
        PermissionRequestHookCodec.response(for: decision)
    }

    static func response(forActionResponse response: AgentActionResponse?) -> String {
        PermissionRequestHookCodec.response(forActionResponse: response, acceptsPermissionUpdates: true)
    }
}
