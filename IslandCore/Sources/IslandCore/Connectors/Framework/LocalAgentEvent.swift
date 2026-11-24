import Foundation

/// Normalized lifecycle event — the lingua franca between per-agent hook
/// payloads and the generic `LocalAgentConnector`.
///
/// Each agent's raw payload (`ClaudeCodeEvent`, `CodexEvent`, `CursorEvent`,
/// …) is translated into this shape by its `normalized` mapping, so the
/// connector machinery (session table, TTL pruning, generation guard) is
/// written exactly once. Adding an agent means writing a payload struct and
/// a mapping — never another connector.
public struct LocalAgentEvent: Sendable, Equatable {

    public static let maximumSessionIDBytes = 256
    public static let maximumGenerationIDBytes = 256
    public static let maximumCWDBytes = 4_096
    public static let maximumPhaseCharacters = 256
    public static let maximumPhaseBytes = 1_024
    public static let maximumMessageCharacters = 1_024
    public static let maximumMessageBytes = 4_096

    /// What the event means for the session's task, in task vocabulary.
    public enum Action: Sendable, Equatable {
        /// The agent is working (session started / prompt submitted).
        case running
        /// The agent is blocked on the user (permission, input, …).
        case waiting(phase: String, message: String?)
        /// The turn finished successfully. `phase` annotates non-default
        /// endings (e.g. Cursor's "Aborted").
        case completed(phase: String?)
        /// The turn finished with an error.
        case failed(phase: String)
        /// The session is gone — remove its task.
        case sessionEnd
        /// Decodable but not actionable (e.g. Claude's `auth_success`
        /// notification). Still triggers table pruning, mutates nothing.
        case ignored
    }

    /// Stable per-session identifier (unique within one source).
    public let sessionId: String
    /// Project directory used for the task title / open-in-Finder URL.
    public let cwd: String?
    /// Ordering token for agents that dispatch hook processes
    /// asynchronously (Cursor's `generation_id`). When present, the
    /// connector's generation guard drops stale out-of-order events;
    /// agents with synchronous delivery leave it `nil` and every event
    /// applies directly.
    public let generationId: String?
    /// Some native observers use an immutable turn identity for both starts
    /// and approval resumes. Such a resume must not restart an older turn
    /// after a newer turn has superseded it. Other agents retain their
    /// existing best-effort generation behavior.
    public let rejectsSupersededGenerationRestart: Bool
    /// Reviewed observer process identity, used only for in-memory native
    /// read correlation. Its absence preserves the legacy Hook behavior.
    public let runtimeOrigin: LocalAgentRuntimeOrigin?
    /// Validated terminal host / tmux metadata attached by LocalHookServer.
    /// Vendor payload decoders never read the process environment directly.
    public let jumpContext: SessionJumpContext?
    /// Strict observer ordering, separate from best-effort generation IDs.
    /// Terminal observations may only change runs whose start was received.
    public let runObservation: LocalRunObservation?
    /// Explicit vendor child activity, scoped by sessionId to a live owner.
    /// It never changes the owner's lifecycle or carries a decision reply.
    public let subagentActivity: LocalSubagentActivity?
    public let openClawSubagentObservation: OpenClawSubagentObservation?
    /// The tool call behind a `.running` event, when the vendor reports one.
    /// Display-only session state; it never changes lifecycle, never carries
    /// a decision, and is dropped with the live session.
    public let toolActivity: AgentToolActivity?
    /// A session name or prompt line for a `.running` event. Display-only
    /// and memory-only, like `toolActivity`.
    public let sessionTitle: AgentSessionTitle?
    /// The first line of the prompt behind a `.running` event, when the
    /// vendor reports the prompt. Display-only and memory-only, like
    /// `sessionTitle`; the rest of the prompt is never kept.
    public let latestPrompt: String?
    /// The Agent started or finished compacting the session's context.
    /// Display-only, like `toolActivity`: it travels with an `.ignored`
    /// action, never changes the session's lifecycle, and applies only to
    /// a session that is already known.
    public enum Compaction: Sendable, Equatable {
        case started
        case finished
    }
    public let compaction: Compaction?
    /// The Agent reported that this session is starting (not a new turn of
    /// a session, a resume or a restart after compaction). Display-only:
    /// it stamps `AgentTask.sessionStartedAt` on a `.running` event.
    public let startsSession: Bool
    public let action: Action
    /// The Agent process the managed launcher ran under, resolved by the
    /// listener while the hook was still in flight. Memory-only evidence for
    /// the terminal-liveness sweep, which is the only thing that acts on it.
    var agentProcess: AgentProcessIdentity?
    var openClawLoadedStorage: OpenClawLoadedStorageIdentity?
    var openClawPluginBuildLabel: OpenClawPluginBuildLabel?
    var openClawPluginBuildStatus: OpenClawPluginBuildStatus = .unversioned

    public init(
        sessionId: String,
        cwd: String? = nil,
        generationId: String? = nil,
        rejectsSupersededGenerationRestart: Bool = false,
        runtimeOrigin: LocalAgentRuntimeOrigin? = nil,
        jumpContext: SessionJumpContext? = nil,
        runObservation: LocalRunObservation? = nil,
        subagentActivity: LocalSubagentActivity? = nil,
        openClawSubagentObservation: OpenClawSubagentObservation? = nil,
        toolActivity: AgentToolActivity? = nil,
        sessionTitle: AgentSessionTitle? = nil,
        latestPrompt: String? = nil,
        compaction: Compaction? = nil,
        startsSession: Bool = false,
        action: Action
    ) {
        self.sessionId = sessionId
        self.cwd = Self.validCWD(cwd)
        self.generationId = Self.validGenerationID(generationId)
        self.rejectsSupersededGenerationRestart = rejectsSupersededGenerationRestart
        self.runtimeOrigin = runtimeOrigin
        self.jumpContext = jumpContext
        self.runObservation = runObservation
        self.subagentActivity = subagentActivity
        self.openClawSubagentObservation = openClawSubagentObservation
        self.toolActivity = toolActivity
        self.sessionTitle = sessionTitle
        self.latestPrompt = latestPrompt
        self.compaction = compaction
        self.startsSession = startsSession
        self.action = Self.bounded(action)
    }

    func withJumpContext(_ jumpContext: SessionJumpContext?) -> Self {
        var result = Self(
            sessionId: sessionId,
            cwd: cwd,
            generationId: generationId,
            rejectsSupersededGenerationRestart: rejectsSupersededGenerationRestart,
            runtimeOrigin: runtimeOrigin,
            jumpContext: jumpContext,
            runObservation: runObservation,
            subagentActivity: subagentActivity,
            openClawSubagentObservation: openClawSubagentObservation,
            toolActivity: toolActivity,
            sessionTitle: sessionTitle,
            latestPrompt: latestPrompt,
            compaction: compaction,
            startsSession: startsSession,
            action: action
        )
        result.agentProcess = agentProcess
        result.openClawLoadedStorage = openClawLoadedStorage
        result.openClawPluginBuildLabel = openClawPluginBuildLabel
        result.openClawPluginBuildStatus = openClawPluginBuildStatus
        return result
    }

    func withAgentProcess(_ process: AgentProcessIdentity?) -> Self {
        var result = self
        result.agentProcess = process
        return result
    }

    func withOpenClawLoadedStorage(_ identity: OpenClawLoadedStorageIdentity?) -> Self {
        var result = self
        result.openClawLoadedStorage = identity
        return result
    }

    func withOpenClawPluginBuildLabel(_ label: OpenClawPluginBuildLabel?) -> Self {
        var result = self
        result.openClawPluginBuildLabel = label
        return result
    }

    func resolvingOpenClawPluginBuild(expected: OpenClawPluginBuildLabel?) -> Self {
        var result = self
        if let label = openClawPluginBuildLabel {
            result.openClawPluginBuildStatus = label.digest != nil && label == expected ? .current : .other
        } else {
            result.openClawPluginBuildStatus = .unversioned
        }
        result.openClawPluginBuildLabel = nil
        return result
    }

    /// Session-id hygiene for payload mappings: a malformed local request
    /// with an empty/whitespace id must be dropped, not keyed as one
    /// shared "" task. Returns the trimmed id, or `nil` when unusable.
    public static func validSessionId(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isBoundedNoncontrolText(
            trimmed,
            maximumUTF8Bytes: maximumSessionIDBytes
        ) else { return nil }
        return trimmed
    }

    private static func validGenerationID(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isBoundedNoncontrolText(
            trimmed,
            maximumUTF8Bytes: maximumGenerationIDBytes
        ) else { return nil }
        return trimmed
    }

    private static func validCWD(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/"),
              isBoundedNoncontrolText(
                trimmed,
                maximumUTF8Bytes: maximumCWDBytes
              ) else { return nil }
        return trimmed
    }

    private static func isBoundedNoncontrolText(
        _ value: String,
        maximumUTF8Bytes: Int
    ) -> Bool {
        guard !value.isEmpty, value.utf8.count <= maximumUTF8Bytes else {
            return false
        }
        return value.unicodeScalars.allSatisfy {
            !CharacterSet.controlCharacters.contains($0)
        }
    }

    private static func bounded(_ action: Action) -> Action {
        switch action {
        case .running, .sessionEnd, .ignored:
            return action
        case .waiting(let phase, let message):
            return .waiting(
                phase: boundedPhase(phase),
                message: message.map(boundedMessage)
            )
        case .completed(let phase):
            return .completed(phase: phase.map(boundedPhase))
        case .failed(let phase):
            return .failed(phase: boundedPhase(phase))
        }
    }

    private static func boundedPhase(_ value: String) -> String {
        AgentActionTextPolicy.bounded(
            value,
            maximumCharacters: maximumPhaseCharacters,
            maximumUTF8Bytes: maximumPhaseBytes
        )
    }

    private static func boundedMessage(_ value: String) -> String {
        AgentActionTextPolicy.bounded(
            value,
            maximumCharacters: maximumMessageCharacters,
            maximumUTF8Bytes: maximumMessageBytes
        )
    }
}
