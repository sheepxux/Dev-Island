import Foundation
import IslandCore
import Observation

extension AgentTask {
    /// The user stopped this turn themselves. Codex records `turn_aborted`
    /// as a failed response with the interrupted phase; Kimi Code and
    /// Hermes finish it with the "Interrupted" phase. Vibe Island shows it
    /// at rest (its green sprite and blinking cursor, an orange
    /// "Interrupted" on the card), never as a failure: the user did it.
    var isUserInterruption: Bool {
        switch status {
        case .failed: return CodexSessionPhase.isInterruption(currentPhase)
        case .completed: return currentPhase == TaskRestPresentation.interruptedPhase
        case .running, .waiting: return false
        }
    }

    /// The status the island and the panel present: a user interruption
    /// rests as a finished turn, so it lights no red "!", flashes no red
    /// edge and heads no list as a failure.
    var presentedStatus: TaskStatus { isUserInterruption ? .completed : status }
}

enum TaskRestPresentation {
    /// The phase Kimi Code and Hermes set on a turn the user stopped.
    static let interruptedPhase = "Interrupted"
}

/// Which finished sessions have news the user has not looked at, as Vibe
/// Island marks them with a green dot on the card.
///
/// A session becomes unread when its turn finishes (a live transition into
/// completed, not one the user interrupted), and read again when the user
/// opens it from Dev Island (a card, the switcher, history) or its next
/// turn starts. Only live transitions count: what was already finished
/// when Dev Island started or first saw the session is not news. Kept in
/// memory only.
@MainActor @Observable
final class CompletionReadMarks {
    static let shared = CompletionReadMarks()

    private(set) var unread: Set<TaskIdentity> = []

    func isUnread(_ task: AgentTask) -> Bool {
        task.status == .completed && unread.contains(task.identity)
    }

    func note(_ transition: TaskTransition) {
        let identity = transition.task.identity
        guard transition.newStatus == .completed else {
            if unread.contains(identity) { unread.remove(identity) }
            return
        }
        guard let old = transition.oldStatus else {
            // First sight of the session: old news, and never a stale mark
            // left by an earlier session with the same identity.
            if unread.contains(identity) { unread.remove(identity) }
            return
        }
        guard old != .completed, !transition.task.isUserInterruption else { return }
        unread.insert(identity)
    }

    func markRead(_ identity: TaskIdentity) {
        if unread.contains(identity) { unread.remove(identity) }
    }
}
