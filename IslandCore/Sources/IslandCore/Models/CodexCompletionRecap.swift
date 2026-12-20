import Foundation

/// Optional, short-lived final text. Deliberately not Codable or part of
/// AgentTask: history, notifications, exports and diagnostics never receive it.
public struct CodexCompletionRecap: Equatable, Sendable {
    public static let maximumUTF8Bytes = 8 * 1_024
    public static let retention: TimeInterval = 5 * 60

    public let taskIdentity: TaskIdentity
    public let turnID: String
    public let markdown: String
    public let isTruncated: Bool
    public let completedAt: Date
    public var expiresAt: Date { completedAt.addingTimeInterval(Self.retention) }

    public init?(taskIdentity: TaskIdentity, turnID: String, markdown: String, completedAt: Date) {
        guard taskIdentity.source == "codex",
              LocalAgentEvent.validSessionId(taskIdentity.id) == taskIdentity.id,
              LocalAgentEvent.validSessionId(turnID) == turnID else { return nil }
        // Remove terminal C0/C1 controls, retaining Markdown whitespace.
        // CharacterSet.controlCharacters also includes Unicode format scalars
        // such as ZWJ; stripping those would break otherwise valid graphemes.
        let clean = String(String.UnicodeScalarView(markdown.unicodeScalars.filter {
            let scalar = $0.value
            return scalar == 0x09 || scalar == 0x0A
                || (scalar >= 0x20 && !(0x7F...0x9F).contains(scalar))
        })).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let bounded = AgentActionTextPolicy.bounded(clean,
            maximumCharacters: Self.maximumUTF8Bytes, maximumUTF8Bytes: Self.maximumUTF8Bytes)
        guard !bounded.isEmpty else { return nil }
        self.taskIdentity = taskIdentity
        self.turnID = turnID
        self.markdown = bounded
        self.isTruncated = clean.utf8.count > bounded.utf8.count
        self.completedAt = completedAt
    }

    func isCurrent(for task: AgentTask, now: Date) -> Bool {
        task.identity == taskIdentity && task.parentIdentity == nil && task.status == .completed
            && task.updatedAt <= completedAt && now >= completedAt && now < expiresAt
    }
}
