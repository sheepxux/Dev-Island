import Foundation

/// Exact metadata identity shared by the log monitor and the Desktop stream.
/// It is not a heartbeat, permission or a persisted task state.
struct CodexDesktopRunningTurn: Hashable, Sendable {
    let taskIdentity: TaskIdentity
    let turnID: String

    var isValid: Bool {
        taskIdentity.source == "codex"
            && UUID(uuidString: taskIdentity.id) != nil
            && LocalAgentEvent.validSessionId(turnID) == turnID
    }
}

/// A value snapshot of current native running qualification. The revision
/// changes on qualification or binding changes, not on streamed text deltas.
struct CodexDesktopRunningProof: Equatable, Sendable {
    let revision: UInt64
    let turns: Set<CodexDesktopRunningTurn>
}

/// A previously fresh log source that may retain an existing subscription.
/// This candidate alone never extends a visible running row.
struct CodexDesktopRunningCandidate: Equatable, Sendable {
    let turn: CodexDesktopRunningTurn
    let updatedAt: Date
}
