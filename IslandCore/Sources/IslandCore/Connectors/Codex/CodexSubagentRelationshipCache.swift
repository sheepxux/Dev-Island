import Foundation

/// Bounded ownership metadata for this App run, independent of visible-task
/// TTLs. Recent children cannot become root sessions when a late Hook arrives.
/// No path, delegation text, title, or persistent identity ledger is retained.
struct CodexSubagentRelationshipCache {
    static let maximumEntries = 4_096
    private let limit: Int
    private var parents: [TaskIdentity: TaskIdentity] = [:]
    private var recency: [TaskIdentity] = []

    init(limit: Int = Self.maximumEntries) {
        precondition(limit > 0)
        self.limit = limit
    }

    var identities: Set<TaskIdentity> { Set(parents.keys) }

    func parent(for identity: TaskIdentity) -> TaskIdentity? { parents[identity] }

    mutating func record(_ tasks: [AgentTask], preserving live: Set<TaskIdentity>) {
        let protected = live.union(tasks.map(\.identity))
        for task in tasks {
            guard let parent = CodexSessionReconciler.parentIdentity(of: task) else { continue }
            let identity = task.identity
            if parents[identity] == nil, parents.count >= limit {
                guard let retired = recency.first(where: { !protected.contains($0) }) else { continue }
                parents.removeValue(forKey: retired)
                recency.removeAll { $0 == retired }
            }
            // A session's direct parent is immutable. A later snapshot cannot
            // reparent a known child merely because its Hook owns newer status.
            if parents[identity] == nil { parents[identity] = parent }
            recency.removeAll { $0 == identity }
            recency.append(identity)
        }
    }

    func applying(to task: AgentTask) -> AgentTask {
        guard let parent = parents[task.identity] else { return task }
        var child = task
        child.parentIdentity = parent
        return child
    }
}
