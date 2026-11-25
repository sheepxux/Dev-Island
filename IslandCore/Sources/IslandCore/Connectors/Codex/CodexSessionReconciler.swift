import Foundation

/// Combines passive observations with the live Hook channel. A log record is
/// never an approval request and cannot dismiss a real pending decision. The
/// one waiting a log may show is a question Codex asked
/// (`CodexAsyncQuestion`): it is answered in Codex, never on the island.
enum CodexSessionReconciler {
    static func reconcile(
        hooks: [AgentTask],
        observations: [CodexSessionObservation],
        pendingTasks: [AgentTask] = [],
        endedSessions: [String: Date] = [:]
    ) -> [AgentTask] {
        var result = Dictionary(
            StateReconciler.normalizedSnapshot(hooks, source: "codex")
                .map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        for observation in observations {
            let observed = observation.task
            guard observed.source == "codex",
                  observed.status != .waiting || observation.asyncQuestion != nil,
                  LocalAgentEvent.validSessionId(observed.id) != nil,
                  endedSessions[observed.id].map({ observed.updatedAt > $0 }) ?? true
            else { continue }
            if let hook = result[observed.id] {
                var merged = observed.updatedAt > hook.updatedAt ? observed : hook
                // Hooks retain the reliable terminal jump target; session
                // logs provide a human label even while a Hook owns status.
                merged.jumpContext = hook.jumpContext ?? observed.jumpContext
                merged.title = observed.title
                // Only the log knows what the user last wrote.
                merged.latestPrompt = observed.latestPrompt ?? hook.latestPrompt
                // Status ownership can move to a newer Hook without promoting
                // an observed child into another top-level session.
                merged.parentIdentity = parentIdentity(of: observed) ?? parentIdentity(of: hook)
                result[observed.id] = merged
            } else {
                result[observed.id] = observed
            }
        }
        for task in pendingTasks where task.source == "codex" {
            var protected = task
            if let label = result[task.id]?.title { protected.title = label }
            protected.parentIdentity = result[task.id].flatMap(parentIdentity(of:))
                ?? parentIdentity(of: task)
            result[task.id] = protected
        }
        return result.values.sorted {
            $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt < $1.createdAt
        }
    }

    /// Only the passive parser supplies relationships in production. Recheck
    /// their structural boundary when carrying them across mutable task values.
    static func parentIdentity(of task: AgentTask) -> TaskIdentity? {
        guard task.source == "codex", let parent = task.parentIdentity,
              parent.source == task.source,
              let childID = UUID(uuidString: task.id),
              let parentID = UUID(uuidString: parent.id), childID != parentID else { return nil }
        return parent
    }
}
