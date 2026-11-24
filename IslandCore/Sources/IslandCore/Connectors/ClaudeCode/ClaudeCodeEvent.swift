import Foundation

/// One lifecycle event emitted by a Claude Code hook.
///
/// Claude Code invokes our hook command (a `curl` one-liner installed into
/// `~/.claude/settings.json`) and pipes a JSON payload on stdin, which the
/// hook forwards verbatim to `LocalHookServer`. Field names are snake_case
/// (`session_id`, `hook_event_name`, …) — decode with `.convertFromSnakeCase`.
///
/// Only the events we install hooks for are modeled. Anything else fails to
/// decode and is dropped by the server without disturbing Claude Code.
public struct ClaudeCodeEvent: Decodable, Sendable {

    public enum Kind: String, Decodable, Sendable {
        case sessionStart     = "SessionStart"
        case userPromptSubmit = "UserPromptSubmit"
        case permissionRequest = "PermissionRequest"
        case preToolUse       = "PreToolUse"
        case postToolUse      = "PostToolUse"
        case notification     = "Notification"
        case stop             = "Stop"
        case stopFailure      = "StopFailure"
        case sessionEnd       = "SessionEnd"
        case subagentStart    = "SubagentStart"
        case subagentStop     = "SubagentStop"
        /// Before Claude Code compacts the conversation, by hand
        /// (`/compact`) or on its own. Only that it happened is used; the
        /// instructions typed after `/compact` are not decoded.
        case preCompact       = "PreCompact"
    }

    public let hookEventName: Kind
    public let sessionId: String
    /// Project directory the session runs in. Used for the task title and
    /// the open-in-Finder URL.
    public let cwd: String?
    /// Human-readable text carried by `Notification` events.
    public let message: String?
    /// Notification subtype (`permission_prompt`, `idle_prompt`,
    /// `agent_needs_input`, `auth_success`, …). Missing on older Claude Code
    /// versions — treat absence as "needs attention".
    public let notificationType: String?
    /// Tool asking for permission on a `PermissionRequest` event, or the
    /// tool being called on `PreToolUse` / `PostToolUse`.
    public let toolName: String?
    /// Display-relevant fragments of the tool call. Leniently decoded: an
    /// unexpected shape leaves them empty instead of dropping the event.
    public let toolInput: ClaudeToolInputSummary?
    public let toolResponse: ClaudeToolResponseSummary?
    /// Vendor-provided child identity. `agent_type` alone also appears for a
    /// main session launched with `--agent` and never establishes ownership.
    public let agentId: String?
    public let agentType: String?
    /// Optional on older Claude Code versions; used only to reject a child
    /// stop from a different observed prompt, never to order UUID values.
    public let promptId: String?
    /// `UserPromptSubmit` text, and the session's custom name when the user
    /// set one. Read only to title the live session; never retained raw.
    let prompt: LenientHookText?
    let sessionTitle: LenientHookText?
    /// Why a `SessionStart` fired: `startup`, `resume`, `clear`, `compact`
    /// or `fork`. Absent on other events and on older Claude Code versions.
    let source: LenientHookText?

    public init(
        hookEventName: Kind,
        sessionId: String,
        cwd: String? = nil,
        message: String? = nil,
        notificationType: String? = nil,
        toolName: String? = nil,
        agentId: String? = nil,
        agentType: String? = nil,
        promptId: String? = nil,
        toolInput: ClaudeToolInputSummary? = nil,
        toolResponse: ClaudeToolResponseSummary? = nil,
        prompt: String? = nil,
        sessionTitle: String? = nil,
        source: String? = nil
    ) {
        self.hookEventName = hookEventName
        self.sessionId = sessionId
        self.cwd = cwd
        self.message = message
        self.notificationType = notificationType
        self.toolName = toolName
        self.agentId = agentId
        self.agentType = agentType
        self.promptId = promptId
        self.toolInput = toolInput
        self.toolResponse = toolResponse
        self.prompt = prompt.map(LenientHookText.init)
        self.sessionTitle = sessionTitle.map(LenientHookText.init)
        self.source = source.map(LenientHookText.init)
    }
}

/// A text field that never fails the event around it: a value of another
/// type decodes as absent instead of dropping a lifecycle event.
struct LenientHookText: Decodable, Hashable, Sendable {
    let value: String?

    init(_ value: String) { self.value = value }

    init(from decoder: Decoder) throws {
        value = try? decoder.singleValueContainer().decode(String.self)
    }
}
