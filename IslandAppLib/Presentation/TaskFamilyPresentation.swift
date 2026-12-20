import Foundation
import IslandCore

/// Activity-only children stay under a known parent. Missing parents and
/// malformed chains never become extra foreground sessions. Actual requests
/// retain their own transport identities in the separate attention queue.
struct TaskFamilyPresentation {
    struct Child: Identifiable, Equatable {
        let task: AgentTask
        let depth: Int
        var id: TaskIdentity { task.identity }
    }

    static let maximumDepth = 16
    let roots: [AgentTask]
    private let childrenByRoot: [TaskIdentity: [Child]]

    init(tasks: [AgentTask]) {
        var known: [TaskIdentity: AgentTask] = [:]
        var unique: [AgentTask] = []
        for task in tasks where known[task.identity] == nil {
            known[task.identity] = task
            unique.append(task)
        }
        roots = unique.filter { $0.parentIdentity == nil }
        var rootForChild: [TaskIdentity: TaskIdentity] = [:]
        var directChildren: [TaskIdentity: [AgentTask]] = [:]
        for task in unique where task.parentIdentity != nil {
            var cursor = task
            var visited: Set<TaskIdentity> = [task.identity]
            for _ in 0..<Self.maximumDepth {
                guard let parentID = cursor.parentIdentity,
                      parentID.source == task.source,
                      visited.insert(parentID).inserted,
                      let parent = known[parentID] else { break }
                if parent.parentIdentity == nil {
                    rootForChild[task.identity] = parent.identity
                    break
                }
                cursor = parent
            }
            if rootForChild[task.identity] != nil, let parent = task.parentIdentity {
                directChildren[parent, default: []].append(task)
            }
        }
        for parent in Array(directChildren.keys) {
            directChildren[parent]?.sort {
                $0.createdAt == $1.createdAt ? $0.id < $1.id : $0.createdAt < $1.createdAt
            }
        }
        var result: [TaskIdentity: [Child]] = [:]
        func appendChildren(of parent: TaskIdentity, root: TaskIdentity, depth: Int) {
            guard depth <= Self.maximumDepth else { return }
            for child in directChildren[parent, default: []] where rootForChild[child.identity] == root {
                result[root, default: []].append(Child(task: child, depth: depth))
                appendChildren(of: child.identity, root: root, depth: depth + 1)
            }
        }
        for root in roots { appendChildren(of: root.identity, root: root.identity, depth: 1) }
        childrenByRoot = result
    }

    func children(of root: TaskIdentity, excluding identities: Set<TaskIdentity> = []) -> [Child] {
        childrenByRoot[root, default: []].filter { !identities.contains($0.id) }
    }

    static func title(for child: AgentTask, language: DevIslandLanguage = .current) -> String {
        let title = child.title.trimmingCharacters(in: .whitespacesAndNewlines)
        switch title {
        case "Explorer", "Worker": return L10n.string(title, language: language)
        case "", "Codex subagent", "Subagent": return L10n.string("Subagent", language: language)
        default: return title
        }
    }

    static func status(for child: AgentTask, language: DevIslandLanguage = .current) -> String {
        if child.source == "codex",
           let response = CodexSessionMonitoringPresentation.responseStatus(
               child.status, phase: child.currentPhase, language: language) { return response }
        // A SubagentStop event confirms that this response ended. It does not
        // assert that the delegated goal succeeded.
        if child.status == .completed, child.currentPhase == "Response finished" {
            return L10n.string("Response finished", language: language)
        }
        let key: String
        switch child.status {
        case .running: key = "Running"
        case .waiting: key = "Needs attention"
        case .completed: key = "Completed"
        case .failed: key = "Failed"
        }
        return L10n.string(key, language: language)
    }
}
