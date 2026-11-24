import Foundation

/// Globally unique identity for one task inside Dev Island.
///
/// Agent session IDs are only guaranteed to be unique within their source,
/// so every UI lookup, notification payload, and jump-back action must carry
/// both values. Keeping this as a typed value prevents a future caller from
/// accidentally falling back to an ambiguous bare session ID.
public struct TaskIdentity: Hashable, Codable, Sendable {
    public let source: String
    public let id: String

    public init(source: String, id: String) {
        self.source = source
        self.id = id
    }
}

public struct AgentTask: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let source: String          // "manus" (future: "claude-code", "cursor")
    public var title: String
    public var status: TaskStatus
    public var currentPhase: String?
    public let createdAt: Date
    public var updatedAt: Date
    public let taskURL: String
    public var waitingMessage: String?
    /// In-memory terminal/tmux return target captured by managed local Hooks.
    /// The SQLite layer deliberately omits it, so it disappears with the live
    /// session and never becomes historical terminal metadata.
    public var jumpContext: SessionJumpContext?
    /// A source-validated, direct parent for the current observed session.
    /// This relation is transient: history/exports must not restore ownership
    /// from an earlier run, so Codable deliberately omits it as well.
    public var parentIdentity: TaskIdentity? = nil
    /// The latest tool call a local Hook reported while the session runs.
    /// Transient like `jumpContext`: Codable omits it and SQLite never writes
    /// it, so file names and command text never enter persistent history.
    public var currentActivity: AgentToolActivity? = nil
    /// The session's name or first prompt line, while it is live. Transient
    /// like `currentActivity`, so prompt text never enters persistent history;
    /// `title` keeps naming the project.
    public var sessionTitle: AgentSessionTitle? = nil
    /// The first line of the latest prompt the user wrote in this session,
    /// for the card's "You: …" line as Vibe Island shows it. Transient like
    /// `sessionTitle`: Codable omits it and SQLite never writes it, so
    /// prompt text never enters persistent history, and it goes with the
    /// live session.
    public var latestPrompt: String? = nil
    /// When the Agent began compacting this session's context, while it is
    /// at it. Transient like `currentActivity`: Codable omits it and SQLite
    /// never writes it. Compaction does not change `status`: a session
    /// that was working goes on working, and an idle one stays idle.
    public var compactingSince: Date? = nil
    /// When the Agent itself reported this session starting, if it did.
    /// Transient like `currentActivity`. `createdAt` cannot say this: for a
    /// session followed through hooks it is when Dev Island first heard of
    /// it, which is also what an old session looks like after a relaunch.
    public var sessionStartedAt: Date? = nil

    /// A compaction that reported no end is not shown for ever.
    public static let compactionDisplayLimit: TimeInterval = 10 * 60

    /// Whether the session is compacting its context right now.
    public func isCompacting(at now: Date = .now) -> Bool {
        guard let compactingSince else { return false }
        let elapsed = now.timeIntervalSince(compactingSince)
        return elapsed >= -5 && elapsed < Self.compactionDisplayLimit
    }

    private enum CodingKeys: String, CodingKey {
        case id, source, title, status, currentPhase, createdAt, updatedAt
        case taskURL, waitingMessage, jumpContext
    }

    public init(
        id: String,
        source: String,
        title: String,
        status: TaskStatus,
        currentPhase: String? = nil,
        createdAt: Date,
        updatedAt: Date,
        taskURL: String,
        waitingMessage: String? = nil,
        jumpContext: SessionJumpContext? = nil,
        parentIdentity: TaskIdentity? = nil,
        currentActivity: AgentToolActivity? = nil,
        sessionTitle: AgentSessionTitle? = nil,
        latestPrompt: String? = nil
    ) {
        self.id = id
        self.source = source
        self.title = title
        self.status = status
        self.currentPhase = currentPhase
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.taskURL = taskURL
        self.waitingMessage = waitingMessage
        self.jumpContext = jumpContext
        self.currentActivity = currentActivity
        self.sessionTitle = sessionTitle
        self.latestPrompt = latestPrompt
        if let parentIdentity, parentIdentity.source == source,
           parentIdentity.id != id,
           LocalAgentEvent.validSessionId(parentIdentity.id) != nil {
            if let childUUID = UUID(uuidString: id),
               let parentUUID = UUID(uuidString: parentIdentity.id), childUUID == parentUUID { return }
            self.parentIdentity = parentIdentity
        }
    }

    /// Stable cross-agent identity used by lists, notification routing, and
    /// jump-back. `id` remains available for connector-facing APIs.
    public var identity: TaskIdentity {
        TaskIdentity(source: source, id: id)
    }
}

// TaskStatus, ConnectionStatus, APIKeyStatus 定义在各自的独立文件中：
// Models/TaskStatus.swift、Models/ConnectionStatus.swift、Models/APIKeyStatus.swift
// （与前端 C 的文件结构保持一致）
