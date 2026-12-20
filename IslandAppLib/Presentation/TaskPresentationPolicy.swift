import Foundation
import IslandCore

/// One attention-first policy shared by the compact island and expanded
/// session list. A task that needs the user must never be displaced by
/// background work, and a fresh result should surface before ongoing work.
///
/// Priority: needs attention > a fresh failure > a fresh completion >
/// running > older results.
enum TaskPresentationPolicy {
    /// A completion may briefly lead concurrent work so the result is seen,
    /// then yields back to live sessions. The completed row itself remains
    /// available until connector TTL pruning and in Session History.
    static let recentResultDuration: TimeInterval = 15
    /// A failure leads longer than a completion, then yields too: a failed
    /// row stays for up to two hours, and until this it kept the compact
    /// island on "failed" all that time while other sessions worked unseen.
    /// The compact island keeps a red dot for it instead (`ResultMark`).
    static let recentFailureDuration: TimeInterval = 60

    /// How long a result of this status leads live work; `nil` for a status
    /// that is not a result.
    static func leadDuration(for status: TaskStatus) -> TimeInterval? {
        switch status {
        case .completed: return recentResultDuration
        case .failed:    return recentFailureDuration
        case .running, .waiting: return nil
        }
    }

    /// The next moment a result stops leading and the order changes merely
    /// because time passed; `nil` when nothing is due. Views refresh then.
    static func nextLeadExpiry(in tasks: [AgentTask], now: Date = .now) -> Date? {
        tasks.compactMap { task -> Date? in
            guard !task.isUserInterruption, let duration = leadDuration(for: task.status) else { return nil }
            let expiry = task.updatedAt.addingTimeInterval(duration)
            return expiry > now ? expiry : nil
        }.min()
    }

    static func rank(for status: TaskStatus) -> Int {
        switch status {
        case .waiting:   return 0
        case .failed:    return 1
        case .completed: return 2
        case .running:   return 3
        }
    }

    static func primaryTask(
        in tasks: [AgentTask],
        pendingActionRequests: [AgentActionRequest] = [],
        now: Date = .now
    ) -> AgentTask? {
        ordered(
            tasks,
            pendingActionRequests: pendingActionRequests,
            now: now
        ).first
    }

    /// Status groups are attention ordered. Waiting sessions that own an
    /// interactive request follow the request queue's arrival order; the
    /// remaining Waiting and Running sessions retain creation order so routine
    /// progress updates do not make the panel reshuffle. Terminal results use
    /// their transition timestamp because they no longer emit live progress.
    static func ordered(
        _ tasks: [AgentTask],
        pendingActionRequests: [AgentActionRequest] = [],
        now: Date = .now
    ) -> [AgentTask] {
        let queuedAttentionOrder = attentionOrder(
            from: pendingActionRequests
        )

        return tasks.sorted { lhs, rhs in
            let lhsRank = presentationRank(for: lhs, now: now)
            let rhsRank = presentationRank(for: rhs, now: now)
            if lhsRank != rhsRank { return lhsRank < rhsRank }

            if lhs.status == .waiting {
                let lhsQueueIndex = queuedAttentionOrder[lhs.identity]
                let rhsQueueIndex = queuedAttentionOrder[rhs.identity]
                switch (lhsQueueIndex, rhsQueueIndex) {
                case let (.some(lhsIndex), .some(rhsIndex)) where lhsIndex != rhsIndex:
                    return lhsIndex < rhsIndex
                case (.some, .none):
                    return true
                case (.none, .some):
                    return false
                default:
                    break
                }
            }

            if lhs.status != .running,
               lhs.status != .waiting,
               lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt < rhs.createdAt
            }
            if lhs.source != rhs.source { return lhs.source < rhs.source }
            return lhs.id < rhs.id
        }
    }

    /// `TaskStore.pendingActionRequests` is append-only until a request is
    /// resolved. Preserve the first position for each session so a second
    /// queued question cannot move that session or displace an older request.
    private static func attentionOrder(
        from requests: [AgentActionRequest]
    ) -> [TaskIdentity: Int] {
        var result: [TaskIdentity: Int] = [:]
        for (index, request) in requests.enumerated()
            where result[request.taskIdentity] == nil {
            result[request.taskIdentity] = index
        }
        return result
    }

    private static func presentationRank(
        for task: AgentTask,
        now: Date
    ) -> Int {
        // The user's own stop is not news: below live work at once.
        if task.isUserInterruption { return 4 }
        guard let duration = leadDuration(for: task.status) else { return rank(for: task.status) }
        // A result leads while it is fresh, then rests below live work with
        // the older results, newest first.
        let age = now.timeIntervalSince(task.updatedAt)
        return age <= duration ? rank(for: task.status) : 4
    }
}
