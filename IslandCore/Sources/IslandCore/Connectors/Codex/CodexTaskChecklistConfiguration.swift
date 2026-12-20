import Foundation

/// Memory-only display consent. Its revision retires pending plan bodies
/// without replacing the reader's independent task and recap evidence.
struct CodexTaskChecklistConfiguration: Equatable, Sendable {
    let revision: UInt64
    let isEnabled: Bool
    /// Nil only until the first re-enable in this App run. A new reader must
    /// not recover a plan invoked before that choice from its bootstrap tail.
    let earliestPlanCallAt: Date?

    init(revision: UInt64 = 0, isEnabled: Bool, earliestPlanCallAt: Date? = nil) {
        self.revision = revision
        self.isEnabled = isEnabled
        self.earliestPlanCallAt = earliestPlanCallAt
    }
}
