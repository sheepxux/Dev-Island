import Foundation

/// Read-only progress reported by Codex's checklist tool. Kept outside
/// AgentTask/Codable so step text never enters history or notifications.
public struct CodexTaskChecklist: Equatable, Sendable {
    public static let maximumSteps = 32
    public static let maximumUTF8Bytes = 8 * 1_024
    public static let completionRetention: TimeInterval = 5 * 60

    public enum Status: String, Equatable, Sendable {
        case pending
        case inProgress = "in_progress"
        case completed
    }

    public struct Step: Equatable, Sendable {
        public let text: String
        public let status: Status
        public let isTruncated: Bool

        public init?(text: String, status: Status) {
            let clean = String(String.UnicodeScalarView(text.unicodeScalars.filter {
                let value = $0.value
                return value == 0x09 || value == 0x0A
                    || (value >= 0x20 && !(0x7F...0x9F).contains(value))
            })).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !clean.isEmpty else { return nil }
            let bounded = AgentActionTextPolicy.bounded(clean, maximumCharacters: 240, maximumUTF8Bytes: 512)
            guard !bounded.isEmpty else { return nil }
            self.text = bounded
            self.status = status
            self.isTruncated = self.text != clean
        }
    }

    public let taskIdentity: TaskIdentity
    public let turnID: String
    public let steps: [Step]
    /// Time of the matching successful tool result, never the invocation.
    public let updatedAt: Date
    public var completedCount: Int { steps.filter { $0.status == .completed }.count }
    public var isTruncated: Bool { steps.contains(where: \.isTruncated) }

    public init?(taskIdentity: TaskIdentity, turnID: String, steps: [Step], updatedAt: Date) {
        guard taskIdentity.source == "codex",
              LocalAgentEvent.validSessionId(taskIdentity.id) == taskIdentity.id,
              LocalAgentEvent.validSessionId(turnID) == turnID,
              !steps.isEmpty, steps.count <= Self.maximumSteps,
              steps.reduce(0, { $0 + $1.text.utf8.count }) <= Self.maximumUTF8Bytes else { return nil }
        self.taskIdentity = taskIdentity
        self.turnID = turnID
        self.steps = steps
        self.updatedAt = updatedAt
    }

    public func isCurrent(for task: AgentTask, turnID: String?, now: Date) -> Bool {
        guard task.identity == taskIdentity, turnID == self.turnID,
              task.status != .failed, updatedAt <= task.updatedAt,
              now >= updatedAt, now.timeIntervalSince(task.updatedAt) >= -5 * 60 else { return false }
        let retention = task.status == .completed ? Self.completionRetention : 30 * 60
        return now.timeIntervalSince(task.updatedAt) < retention
    }
}
