import CryptoKit
import Foundation

/// A vendor hook that names both its owner session and its child agent.
/// `responseFinished` records an observed response boundary, not a verified
/// successful task, permission receipt, or permanent end of the child.
public struct LocalSubagentActivity: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case started, responseFinished
    }

    public static let maximumTitleCharacters = 64
    public static let maximumTitleBytes = 256
    public let agentId: String
    public let title: String
    public let promptId: String?
    public let kind: Kind

    public init?(agentId: String?, title: String?, promptId: String? = nil, kind: Kind) {
        guard let agentId = LocalAgentEvent.validSessionId(agentId) else { return nil }
        let validPrompt = LocalAgentEvent.validSessionId(promptId)
        guard promptId == nil || validPrompt != nil else { return nil }
        self.agentId = agentId
        let displayTitle = (title ?? "").components(separatedBy: .controlCharacters).joined(separator: " ")
        self.title = AgentActionTextPolicy.boundedNonempty(
            displayTitle,
            maximumCharacters: Self.maximumTitleCharacters,
            maximumUTF8Bytes: Self.maximumTitleBytes
        ) ?? "Subagent"
        self.promptId = validPrompt
        self.kind = kind
    }
}

/// Separate capacity prevents child floods from evicting foreground sessions
/// or approval owners. Everything is transient and requires an observed owner
/// and Start. Missing/expired owners disappear without invented completion.
struct LocalSubagentActivityTable {
    static let maximumChildren = 128
    static let maximumChildrenPerOwner = 32

    private struct Entry {
        var task: AgentTask
        var promptId: String?
    }

    private var entries: [String: Entry] = [:]

    mutating func apply(_ activity: LocalSubagentActivity, owner: AgentTask, now: Date) {
        guard owner.parentIdentity == nil else { return }
        let id = Self.taskID(owner: owner.identity, agentId: activity.agentId)
        guard id != owner.id else { return }
        switch activity.kind {
        case .started:
            guard entries[id] != nil || (
                entries.count < Self.maximumChildren
                    && entries.values.filter { $0.task.parentIdentity == owner.identity }.count
                        < Self.maximumChildrenPerOwner
            ) else { return }
            let createdAt = entries[id]?.task.createdAt ?? now
            entries[id] = Entry(task: AgentTask(
                id: id,
                source: owner.source,
                title: activity.title,
                status: .running,
                createdAt: createdAt,
                updatedAt: now,
                taskURL: "",
                parentIdentity: owner.identity
            ), promptId: activity.promptId)
        case .responseFinished:
            // Claude also emits Stop for internal helpers. A Stop alone is
            // insufficient evidence that the user delegated a visible child.
            guard var entry = entries[id], entry.promptId == activity.promptId else { return }
            guard entry.task.status == .running else { return }
            entry.task.status = .completed
            entry.task.currentPhase = "Response finished"
            entry.task.updatedAt = now
            entries[id] = entry
        }
    }

    mutating func prune(owners: [AgentTask], now: Date) {
        let ownerIDs = Set(owners.filter { $0.parentIdentity == nil }.map(\.identity))
        entries = entries.filter { _, entry in
            guard let owner = entry.task.parentIdentity, ownerIDs.contains(owner),
                  !ownerIDs.contains(entry.task.identity) else { return false }
            let ttl = entry.task.status == .running ? LocalSessionTable.staleTTL : LocalSessionTable.finishedTTL
            return now.timeIntervalSince(entry.task.updatedAt) < ttl
        }
    }

    func snapshot() -> [AgentTask] {
        entries.values.map(\.task).sorted {
            $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt < $1.createdAt
        }
    }

    private static func taskID(owner: TaskIdentity, agentId: String) -> String {
        // Agent IDs are local to their owner. Hash a delimited, control-free
        // tuple to avoid both cross-owner collisions and oversized task IDs.
        let bytes = Data((owner.source + "\0" + owner.id + "\0" + agentId).utf8)
        return "subagent:" + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}
