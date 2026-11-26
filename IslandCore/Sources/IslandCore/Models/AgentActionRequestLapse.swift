import Foundation

/// A hook request that left the island without the user's answer: it timed
/// out, so the Agent now asks in its own window, or its turn stopped, failed
/// or its session ended while it waited. The panel shows it as a receipt
/// with a way to the session (contract v7.2.86). Held in memory only.
public struct AgentActionRequestLapse: Identifiable, Hashable, Sendable {
    public enum Reason: String, Hashable, Sendable {
        /// The request's time ran out; the Agent falls back to its own prompt.
        case timedOut
        /// The turn finished (the user stopped it) while the request waited.
        case turnStopped
        /// The turn ended in an error while the request waited.
        case turnFailed
        /// The session ended, or its terminal went away, while it waited.
        case sessionEnded

        /// The reason a session's ending event gives a request it cuts off.
        init?(ending action: LocalAgentEvent.Action) {
            switch action {
            case .completed: self = .turnStopped
            case .failed: self = .turnFailed
            case .sessionEnd: self = .sessionEnded
            case .running, .waiting, .ignored: return nil
            }
        }
    }

    public let request: AgentActionRequest
    public let reason: Reason
    public let endedAt: Date

    public init(request: AgentActionRequest, reason: Reason, endedAt: Date) {
        self.request = request
        self.reason = reason
        self.endedAt = endedAt
    }

    public var id: UUID { request.id }
    public var taskIdentity: TaskIdentity { request.taskIdentity }

    /// A timed-out request is still being asked in the Agent, so its receipt
    /// stays until the session moves on (bounded here); the others only
    /// report what happened and leave after a minute.
    public static func lifetime(for reason: Reason) -> TimeInterval {
        reason == .timedOut ? 30 * 60 : 60
    }

    public var expiresAt: Date { endedAt.addingTimeInterval(Self.lifetime(for: reason)) }
}
