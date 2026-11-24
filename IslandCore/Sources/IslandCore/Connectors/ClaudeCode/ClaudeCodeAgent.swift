import Foundation

/// Claude Code's registry row + payload semantics.
///
/// Status mapping:
///   SessionStart / UserPromptSubmit        → .running
///   PermissionRequest                      → .waiting + bidirectional decision
///   PreToolUse(AskUserQuestion)            → structured island answer
///   PreToolUse(ExitPlanMode)               → Markdown plan review + decision
///   PreToolUse / PostToolUse (any tool)    → .running + current tool activity
///   Notification (permission/idle/input/…) → .waiting
///   Notification (agent_completed)         → .completed
///   Notification (quota_auto_resume_fired) → .running
///   Stop                                   → .completed
///   StopFailure                            → .failed
///   SessionEnd                             → session removed
///   SubagentStart / SubagentStop            → owner-scoped child activity
///   PreCompact                              → "compacting" since now, status unchanged
///   SessionStart (source: compact)          → compaction over, status unchanged
extension LocalAgentDescriptor {
    public static let claudeCode = LocalAgentDescriptor(
        source: "claude-code",
        displayName: "Claude Code",
        settingsSubtitle: "Track sessions and surface requests that need attention",
        configPath: "~/.claude/settings.json",
        hookEvents: [
            "SessionStart", "UserPromptSubmit", "PermissionRequest", "PreToolUse", "PostToolUse",
            "Notification", "Stop", "StopFailure", "SessionEnd", "SubagentStart", "SubagentStop",
            "PreCompact",
        ],
        hookEntryStyle: .nestedWithEmptyMatcher,
        appCandidates: [],
        usesTerminalFallback: true,
        capabilities: AgentCapabilities(
            permissionRequests: .bidirectional,
            questionRequests: .bidirectional,
            planReviews: .bidirectional
        ),
        actionHookEvents: ["PermissionRequest", "PreToolUse"],
        hookMatchersByEvent: ["PreToolUse": "AskUserQuestion|ExitPlanMode"],
        // The decision hook above stays scoped to the two tools the island
        // answers. Tool activity for the live strip comes from a second,
        // fire-and-forget PreToolUse group that matches every tool and from
        // the passive PostToolUse hook; neither can block Claude Code.
        passiveHookGroups: [
            LocalAgentPassiveHookGroup(event: "PreToolUse", matcher: "", launcherEvent: "PreToolUseActivity"),
        ],
        // Both fire on every tool call, so they take the launcher's short
        // deadline: a stalled island must not be felt between tool calls.
        activityHookEvents: ["PreToolUseActivity", "PostToolUse"],
        decodeActionRequest: { data in
            ClaudePermissionHook.decodeRequest(data)
                ?? ClaudeQuestionHook.decodeRequest(data)
                ?? ClaudePlanReviewHook.decodeRequest(data)
        },
        encodeActionResponse: { response in
            switch response {
            case .permission, .permissionAllowingRule, .permissionDeniedWithReason:
                ClaudePermissionHook.response(forActionResponse: response)
            case .question:
                ClaudeQuestionHook.response(for: response)
            case .planReview, .planRejectedWithReason:
                ClaudePlanReviewHook.response(for: response)
            case nil:
                "{}"
            }
        },
        decodeEvent: { data in
            (Self.decodePayload(data) as ClaudeCodeEvent?)?.normalized
        }
    )
}

extension ClaudeCodeEvent {

    /// Notification subtypes that mean "the agent is blocked on the user".
    static let waitingNotificationTypes: Set<String> = [
        "permission_prompt", "idle_prompt", "agent_needs_input", "elicitation_dialog",
    ]
    /// Notification subtypes that carry no actionable state change.
    static let ignoredNotificationTypes: Set<String> = [
        "auth_success", "elicitation_complete", "elicitation_response",
    ]

    /// Translate to the connector's normalized vocabulary. `nil` when the
    /// payload carries no usable session identifier.
    public var normalized: LocalAgentEvent? {
        guard let id = LocalAgentEvent.validSessionId(sessionId) else { return nil }
        if hookEventName == .subagentStart || hookEventName == .subagentStop {
            guard let activity = LocalSubagentActivity(
                agentId: agentId,
                title: subagentTitle,
                promptId: promptId,
                kind: hookEventName == .subagentStart ? .started : .responseFinished
            ) else { return nil }
            return LocalAgentEvent(sessionId: id, cwd: cwd, subagentActivity: activity, action: .ignored)
        }
        // Inner-agent lifecycle events must not end the main session or
        // cancel its decision queue. Permission/input requests remain owned
        // by the documented session_id used by their existing reply codec.
        if agentId != nil {
            switch hookEventName {
            case .permissionRequest: break
            case .notification where notificationType != "agent_completed"
                && notificationType != "quota_auto_resume_fired": break
            default: return LocalAgentEvent(sessionId: id, action: .ignored)
            }
        }
        // Compaction is a note on the session, not a turn: it starts with
        // PreCompact and is over when Claude Code starts the session again.
        if hookEventName == .preCompact {
            return LocalAgentEvent(sessionId: id, compaction: .started, action: .ignored)
        }
        if followsCompaction {
            return LocalAgentEvent(sessionId: id, compaction: .finished, action: .ignored)
        }
        return LocalAgentEvent(sessionId: id, cwd: cwd, toolActivity: toolActivity,
                               sessionTitle: liveSessionTitle, latestPrompt: latestPromptLine,
                               startsSession: startsNewSession, action: action)
    }

    /// A session beginning: started, cleared or forked. A resume picks an
    /// old session up again, and a restart after compaction is neither. A
    /// version of Claude Code that gives no reason counts as a start.
    private var startsNewSession: Bool {
        guard hookEventName == .sessionStart else { return false }
        guard let reason = source?.value else { return true }
        return ["startup", "clear", "fork"].contains(reason)
    }

    /// The first line the user wrote in this prompt, by the same rules as a
    /// prompt title: pasted blocks, prompts the Agent wrote itself, bare
    /// slash commands and a bare "continue" give none.
    private var latestPromptLine: String? {
        guard hookEventName == .userPromptSubmit else { return nil }
        return AgentSessionTitle(prompt: prompt?.value)?.text
    }

    /// A name the user set always wins; otherwise a prompt may title it.
    private var liveSessionTitle: AgentSessionTitle? {
        switch hookEventName {
        case .sessionStart:
            return AgentSessionTitle(named: sessionTitle?.value)
        case .userPromptSubmit:
            return AgentSessionTitle(named: sessionTitle?.value) ?? AgentSessionTitle(prompt: prompt?.value)
        default:
            return nil
        }
    }

    private var isToolEvent: Bool {
        hookEventName == .preToolUse || hookEventName == .postToolUse
    }

    /// The island-answered tools never produce an activity line: their
    /// PreToolUse is the decision itself and their PostToolUse only tells us
    /// Claude resumed.
    private var toolActivity: AgentToolActivity? {
        guard isToolEvent, let toolName,
              !ClaudeToolActivityPresentation.islandAnsweredTools.contains(toolName) else { return nil }
        return ClaudeToolActivityPresentation.activity(
            toolName: toolName,
            input: toolInput,
            response: hookEventName == .postToolUse ? toolResponse : nil,
            stage: hookEventName == .postToolUse ? .finished : .started
        )
    }

    private var subagentTitle: String {
        switch agentType {
        case "Explore": return "Explorer"
        case "general-purpose": return "Worker"
        default: return agentType ?? "Subagent"
        }
    }

    /// Claude Code starts the session again after it compacts the
    /// conversation, by hand (`/compact`), on its own when the context is
    /// full, or while the session sits idle. No turn begins there: one that
    /// was running goes on, and one that was idle stays idle.
    private var followsCompaction: Bool {
        hookEventName == .sessionStart && source?.value == "compact"
    }

    private var action: LocalAgentEvent.Action {
        switch hookEventName {
        case .sessionStart:
            // Marking it running after a compaction left an idle session
            // shown as working until its next prompt, and put a session
            // that was waiting for an answer back to work.
            return followsCompaction ? .ignored : .running
        case .userPromptSubmit:
            return .running
        case .permissionRequest:
            return .waiting(
                phase: "Needs approval",
                message: toolName.map {
                    "Approval needed: \(ClaudeToolNamePresentation.displayName($0))"
                } ?? "Approval needed"
            )
        case .preToolUse, .postToolUse:
            return toolAction
        case .notification:
            return notificationAction
        case .stop:
            return .completed(phase: nil)
        case .stopFailure:
            return .failed(phase: "Turn ended with an API error")
        case .sessionEnd:
            return .sessionEnd
        case .subagentStart, .subagentStop, .preCompact:
            return .ignored
        }
    }

    private var toolAction: LocalAgentEvent.Action {
        guard let toolName else { return .ignored }
        if ClaudeToolActivityPresentation.islandAnsweredTools.contains(toolName) {
            // The synchronous matcher-scoped hook owns the question/plan
            // decision; its passive copy must not touch the session. Once the
            // tool has run, Claude is working again.
            return hookEventName == .postToolUse ? .running : .ignored
        }
        return toolActivity == nil ? .ignored : .running
    }

    private var notificationAction: LocalAgentEvent.Action {
        if let type = notificationType, Self.ignoredNotificationTypes.contains(type) {
            return .ignored
        }
        if notificationType == "agent_completed" {
            return .completed(phase: nil)
        }
        // Claude Code 2.1.234+ reports actual usage-limit continuation here.
        // The stale/disabled variants do not continue and remain waiting.
        if notificationType == "quota_auto_resume_fired" {
            return .running
        }
        // Known waiting subtypes — and, defensively, any unknown/missing
        // subtype: a notification generally means Claude wants attention.
        // A permission prompt waits for a yes or no, like the request card
        // it usually comes with; the rest wait for the user's words.
        return .waiting(phase: notificationType == "permission_prompt" ? "Needs approval" : "Needs input",
                        message: message)
    }
}

extension LocalAgentConnector {
    /// Typed convenience for tests and previews.
    public func apply(_ event: ClaudeCodeEvent, now: Date = .now) -> [AgentTask] {
        apply(event.normalized, now: now)
    }
}
