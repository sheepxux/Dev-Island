import Foundation
import IslandCore

/// The compact island's live activity: two centred lines hanging under the
/// menu-bar band, the way the Dynamic Island grows for a Live Activity. The
/// first line says where the work is (Agent · project · branch); the second
/// says what it is doing right now.
struct IslandLiveActivityPresentation: Equatable {
    /// Where the session runs. `nil` when the bar reports a request that
    /// names no session, so the strip shows the status line alone.
    let context: String?
    /// What the session is doing, or what it needs.
    let status: String
    let state: BarState

    /// - Parameters:
    ///   - task: The session the bar already names: the first pending
    ///     request's, else the primary one.
    ///   - state: The bar's state, `.waiting` whenever something is pending.
    ///   - needsYou: Whether a question or approval is pending.
    ///   - branch: The checkout the session runs in, when known.
    static func make(
        task: AgentTask?,
        state: BarState,
        needsYou: Bool,
        branch: String?,
        language: DevIslandLanguage = .current
    ) -> IslandLiveActivityPresentation? {
        guard state != .idle || task != nil else { return nil }
        return IslandLiveActivityPresentation(
            context: task.map { context(for: $0, needsYou: needsYou, branch: branch) },
            status: status(for: task, needsYou: needsYou, language: language),
            state: state
        )
    }

    /// While the session works, the line above the status names the tool
    /// call in flight ("Read sidebar.tsx · 741 lines"). Otherwise, and for
    /// agents that report no tool calls, it is Agent · project · branch: the
    /// project is the session title local hooks give it (the folder name),
    /// and a blank title drops out rather than leaving two separators side
    /// by side. A pending request shows where it comes from, not the last
    /// tool before it.
    static func context(for task: AgentTask, needsYou: Bool = false, branch: String?) -> String {
        if !needsYou, task.status == .running, let activity = task.currentActivity {
            return activity.summary
        }
        let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return [agentDisplayName(for: task.source), title.isEmpty ? nil : title, branch]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    /// A pending request outranks the session's own phase: the island is
    /// asking, not reporting. Otherwise the connector's phase text wins and
    /// the state word stands in when there is none.
    static func status(for task: AgentTask?, needsYou: Bool, language: DevIslandLanguage = .current) -> String {
        if needsYou { return L10n.string("Needs you", language: language) }
        guard let task else { return L10n.string("Needs you", language: language) }
        if let phase = CodexSessionMonitoringPresentation.displayPhase(for: task, language: language),
           !phase.isEmpty {
            return phase
        }
        let key: String
        switch task.status {
        case .running:   key = "Working"
        case .waiting:   key = "Needs attention"
        case .completed: key = "Done"
        case .failed:    key = "Failed"
        }
        return L10n.string(key, language: language)
    }

    static func agentDisplayName(for source: String) -> String {
        if source == "manus" { return "Manus" }
        return LocalAgentRegistry.descriptor(for: source)?.displayName
            ?? source.replacingOccurrences(of: "-", with: " ").capitalized
    }

    /// One sentence for VoiceOver, since the two lines are one element.
    func accessibilityLabel(language: DevIslandLanguage = .current) -> String {
        guard let context else { return status }
        return [context, status].joined(separator: L10n.string(", ", language: language))
    }
}
