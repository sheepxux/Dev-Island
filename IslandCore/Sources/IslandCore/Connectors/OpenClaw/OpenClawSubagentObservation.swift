import Foundation

/// Metadata from the native spawn/tool-result join. The child retains its
/// native session key so an independent approval still addresses its owner.
public struct OpenClawSubagentObservation: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case started, responseFinished, failed, unobserved
    }

    public let observerId: String
    public let sequence: Int64
    public let childSessionKey: String
    public let childRunId: String
    public let parentSessionKey: String
    public let parentRunId: String
    public let kind: Kind

    public init?(observerId: String?, sequence: Int64?, childSessionKey: String?, childRunId: String?,
                 parentSessionKey: String?, parentRunId: String?, kind: Kind) {
        guard let observerId = Self.identifier(observerId),
              let sequence, sequence > 0, sequence <= 9_007_199_254_740_991,
              let childSessionKey = Self.identifier(childSessionKey),
              OpenClawSessionKeyPolicy.isSubagent(childSessionKey),
              let childRunId = Self.identifier(childRunId),
              let parentSessionKey = Self.identifier(parentSessionKey),
              OpenClawSessionKeyPolicy.isConversation(parentSessionKey),
              childSessionKey != parentSessionKey,
              let parentRunId = Self.identifier(parentRunId), childRunId != parentRunId else { return nil }
        self.observerId = observerId
        self.sequence = sequence
        self.childSessionKey = childSessionKey
        self.childRunId = childRunId
        self.parentSessionKey = parentSessionKey
        self.parentRunId = parentRunId
        self.kind = kind
    }

    private static func identifier(_ value: String?) -> String? {
        guard let value, let valid = LocalAgentEvent.validSessionId(value), valid == value else { return nil }
        return valid
    }
}

/// Separate capacity protects foreground sessions. Terminal entries retain
/// their sequence until the owner disappears, preventing replay resurrection.
struct OpenClawSubagentActivityTable {
    static let maximumChildren = 128
    static let maximumChildrenPerOwner = 32

    private struct Entry {
        var task: AgentTask
        let observerId: String
        let parentRunId: String
        let childRunId: String
        var sequence: Int64
        var isVisible = true
    }
    private var entries: [String: Entry] = [:]

    mutating func apply(_ event: OpenClawSubagentObservation, owner: AgentTask?, acceptsStart: Bool, now: Date) {
        let id = event.childSessionKey
        if var entry = entries[id] {
            guard entry.observerId == event.observerId,
                  entry.parentRunId == event.parentRunId, entry.childRunId == event.childRunId,
                  entry.task.parentIdentity?.id == event.parentSessionKey,
                  event.sequence > entry.sequence else { return }
            entry.sequence = event.sequence
            // This narrow projection observes the initial run only; neither
            // duplicate starts nor a terminal packet reopens a completed run.
            guard event.kind != .started, entry.task.status == .running, entry.isVisible else {
                entries[id] = entry
                return
            }
            switch event.kind {
            case .started: break
            case .responseFinished:
                entry.task.status = .completed
                entry.task.currentPhase = "Response finished"
            case .failed:
                entry.task.status = .failed
                entry.task.currentPhase = "Response failed"
            case .unobserved: entry.isVisible = false
            }
            entry.task.updatedAt = now
            entries[id] = entry
            return
        }
        guard acceptsStart, let owner, owner.source == "openclaw",
              owner.id == event.parentSessionKey, owner.parentIdentity == nil,
              entries.count < Self.maximumChildren,
              entries.values.filter({ $0.task.parentIdentity == owner.identity }).count < Self.maximumChildrenPerOwner
        else { return }
        entries[id] = Entry(task: AgentTask(
            id: id, source: "openclaw", title: "Subagent",
            status: event.kind == .started ? .running : .completed,
            createdAt: now, updatedAt: now, taskURL: "", parentIdentity: owner.identity
        ), observerId: event.observerId, parentRunId: event.parentRunId,
           childRunId: event.childRunId, sequence: event.sequence, isVisible: event.kind == .started)
    }

    mutating func removeAll() { entries.removeAll() }

    mutating func prune(owners: [AgentTask], now: Date) {
        let ownerIDs = Set(owners.filter { $0.parentIdentity == nil }.map(\.identity))
        entries = entries.filter { _, entry in
            guard let parent = entry.task.parentIdentity else { return false }
            return ownerIDs.contains(parent)
        }
        for id in Array(entries.keys) {
            guard var entry = entries[id] else { continue }
            let ttl = entry.task.status == .running ? LocalSessionTable.staleTTL : LocalSessionTable.finishedTTL
            if now.timeIntervalSince(entry.task.updatedAt) >= ttl {
                entry.isVisible = false
                entries[id] = entry
            }
        }
    }

    func snapshot() -> [AgentTask] {
        entries.values.filter(\.isVisible).map(\.task).sorted {
            $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt < $1.createdAt
        }
    }
}
