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
/// turn starts. A turn that fails live is tracked the same way, so the
/// compact island can keep a red dot for a failure that no longer leads.
/// Only live transitions count: what was already finished or failed when
/// Dev Island started or first saw the session is not news. Kept in memory
/// only.
@MainActor @Observable
final class CompletionReadMarks {
    static let shared = CompletionReadMarks()

    private(set) var unread: Set<TaskIdentity> = []
    /// Failures that happened live and whose session has not been opened.
    private(set) var unseenFailures: Set<TaskIdentity> = []

    func isUnread(_ task: AgentTask) -> Bool {
        task.status == .completed && unread.contains(task.identity)
    }

    func isUnseenFailure(_ task: AgentTask) -> Bool {
        task.status == .failed && !task.isUserInterruption && unseenFailures.contains(task.identity)
    }

    func note(_ transition: TaskTransition) {
        let identity = transition.task.identity
        let isResult = transition.newStatus == .completed || transition.newStatus == .failed
        guard isResult, let old = transition.oldStatus else {
            // Not a result, or the first sight of the session: old news,
            // and never a stale mark left by an earlier session with the
            // same identity.
            forget(identity)
            return
        }
        guard old != transition.newStatus else { return }
        forget(identity)
        // The user's own stop is neither news nor a failure.
        guard !transition.task.isUserInterruption else { return }
        if transition.newStatus == .completed {
            unread.insert(identity)
        } else {
            unseenFailures.insert(identity)
        }
    }

    func markRead(_ identity: TaskIdentity) { forget(identity) }

    private func forget(_ identity: TaskIdentity) {
        if unread.contains(identity) { unread.remove(identity) }
        if unseenFailures.contains(identity) { unseenFailures.remove(identity) }
    }

    /// The dot the compact island keeps before its count: red while a
    /// failure has not been looked at, else green while a finished turn is
    /// unread. A failure outranks a finish.
    func resultMark(in tasks: [AgentTask]) -> ResultMark? {
        if tasks.contains(where: isUnseenFailure) { return .failed }
        if tasks.contains(where: isUnread) { return .completed }
        return nil
    }
}

/// A result the user has not looked at, kept as a dot on the compact island
/// once it no longer leads: nothing is lost when a result makes way for
/// live work.
enum ResultMark: Equatable {
    case completed
    case failed

    var state: BarState { self == .failed ? .failed : .completed }
}
