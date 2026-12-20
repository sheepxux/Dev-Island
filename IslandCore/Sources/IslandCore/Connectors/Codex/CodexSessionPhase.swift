import Foundation

/// Stable, non-localized markers the transcript parser stores in
/// `AgentTask.currentPhase` for passive Codex rows. The app maps them to
/// localized copy; no surface shows them verbatim.
public enum CodexSessionPhase {
    public static let responseFinished = "codex.response.finished"
    /// The user stopped the response themselves (`turn_aborted`). Shown as
    /// interrupted, never announced as a failure.
    public static let interrupted = "codex.response.interrupted"
    public static let responseFailed = "codex.response.failed"
    /// Codex asked the user a question and keeps working while it waits for
    /// the answer, which is given in Codex (`CodexAsyncQuestion`).
    public static let questionAsked = "codex.question.asked"

    public static func isInterruption(_ phase: String?) -> Bool {
        phase == interrupted
    }
}
