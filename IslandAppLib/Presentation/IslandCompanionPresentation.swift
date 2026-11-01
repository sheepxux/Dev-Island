import IslandCore

/// The second session the compact island reports beside the bar, the way
/// the Dynamic Island splits a minimal circle off for a second activity.
enum IslandCompanionPresentation {
    /// The first live root session other than the one the bar already
    /// reports on. Finished sessions never split off: a circle for work that
    /// needs nothing would only add noise to the menu bar.
    static func companion(roots: [AgentTask], reporting identity: TaskIdentity?) -> AgentTask? {
        roots.first { task in
            task.identity != identity && (task.status == .running || task.status == .waiting)
        }
    }
}
