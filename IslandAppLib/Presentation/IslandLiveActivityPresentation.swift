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
    /// The one line a display without a notch shows inside the menu-bar
    /// band, where there is no room for two: the tool call in flight, else
    /// the phase, else the project, and "Needs you" over all of them.
    let bandLine: String
    let state: BarState
    /// The mark's wave while the session works, by what the work is
    /// (thought or a tool call); its hue is the state's.
    let tint: IslandLiveTint
    /// The short line centred in the compact island of a display without a
    /// notch, as Vibe Island shows there: the tool call in flight while the
    /// session works ("Read sidebar.tsx"), else the status.
    let centerLine: String
    /// Whether `centerLine` is a tool call, which changes with every call:
    /// the island then keeps a fixed centre so it does not breathe.
    let centerIsToolCall: Bool
    /// The session is compacting its context: every line says so and the
    /// light turns purple, whatever the session's state.
    let isCompacting: Bool

    init(context: String?, status: String, bandLine: String, state: BarState, tint: IslandLiveTint = .thinking,
         centerLine: String? = nil, centerIsToolCall: Bool = false, isCompacting: Bool = false) {
        self.context = context
        self.status = status
        self.bandLine = bandLine
        self.state = state
        self.tint = tint
        self.centerLine = centerLine ?? status
        self.centerIsToolCall = centerLine != nil && centerIsToolCall
        self.isCompacting = isCompacting
    }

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
        pendingCount: Int = 0,
        branch: String?,
        language: DevIslandLanguage = .current,
        now: Date = .now
    ) -> IslandLiveActivityPresentation? {
        guard state != .idle || task != nil else { return nil }
        // Compaction is reported in place of the tool call and the phase,
        // but never over a request: that still says "Needs you".
        if let task, !needsYou, task.isCompacting(at: now) {
            let word = CompactionPresentation.word(language: language)
            return IslandLiveActivityPresentation(
                context: context(for: task, needsYou: false, branch: branch, language: language),
                status: word, bandLine: word, state: state, tint: .thinking,
                centerLine: word, centerIsToolCall: false, isCompacting: true
            )
        }
        let toolCall = toolCall(for: task, needsYou: needsYou)
        return IslandLiveActivityPresentation(
            context: task.map { context(for: $0, needsYou: needsYou, branch: branch, language: language) },
            status: status(for: task, needsYou: needsYou, language: language),
            bandLine: bandLine(for: task, needsYou: needsYou, pendingCount: pendingCount, language: language),
            state: state,
            tint: tint(for: task, needsYou: needsYou),
            centerLine: toolCall ?? centerStatus(for: task, needsYou: needsYou, language: language),
            centerIsToolCall: toolCall != nil
        )
    }

    /// The status as the compact island's centre has room for it. A Codex
    /// turn that ended reads "Response finished" on its card, which does
    /// not fit beside the mark and the count ("Response fi…"): the centre
    /// says "Done", "Failed" or "Stopped" instead. Nil leaves the centre
    /// to the full status line.
    static func centerStatus(for task: AgentTask?, needsYou: Bool,
                             language: DevIslandLanguage = .current) -> String? {
        guard let task, !needsYou, task.source == "codex" else { return nil }
        switch task.status {
        case .completed:
            return L10n.string("Done", language: language)
        case .failed:
            let stopped = CodexSessionPhase.isInterruption(task.currentPhase)
            return L10n.string(stopped ? "Stopped" : "Failed", language: language)
        case .running, .waiting:
            return nil
        }
    }

    /// The tool call in flight, as one short line ("Bash npm test"), while
    /// the session works and nothing waits on the user.
    static func toolCall(for task: AgentTask?, needsYou: Bool) -> String? {
        guard let task, !needsYou, task.status == .running, let activity = task.currentActivity else { return nil }
        return activity.headline
    }

    /// The kind of work in flight, which picks the sprite's wave: thought
    /// travels differently from a tool call. The hue is the state's (running
    /// is blue whatever the tool). A tool name is the only signal the
    /// connectors give, so the classes are coarse on purpose.
    static func tint(for task: AgentTask?, needsYou: Bool) -> IslandLiveTint {
        guard let task, !needsYou, task.status == .running, let activity = task.currentActivity else {
            return .thinking
        }
        return IslandLiveTint(toolName: activity.tool)
    }

    /// The band's single line keeps the compact bar's old priorities (phase,
    /// else the project folder) and puts the tool call in flight ahead of
    /// both while the session works. The state word never appears here: the
    /// mark beside the line and the trailing slot carry the state.
    static func bandLine(for task: AgentTask?, needsYou: Bool, pendingCount: Int = 0,
                         language: DevIslandLanguage = .current) -> String {
        guard let task, !needsYou else {
            // The live band has no trailing count capsule, so several
            // pending items are counted in the line itself.
            return pendingCount > 1
                ? L10n.format("%lld pending items", language: language, Int64(pendingCount))
                : L10n.string("Needs you", language: language)
        }
        if task.status == .running, let activity = task.currentActivity {
            return ToolActivityPresentation.summary(activity, language: language)
        }
        if let phase = CodexSessionMonitoringPresentation.displayPhase(for: task, language: language),
           !phase.isEmpty {
            return phase
        }
        let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? status(for: task, needsYou: false, language: language) : title
    }

    /// While the session works, the line above the status names the tool
    /// call in flight ("Read sidebar.tsx · 741 lines"). Otherwise, and for
    /// agents that report no tool calls, it is Agent · project · branch: the
    /// project is the session title local hooks give it (the folder name),
    /// and a blank title drops out rather than leaving two separators side
    /// by side. A pending request shows where it comes from, not the last
    /// tool before it.
    static func context(for task: AgentTask, needsYou: Bool = false, branch: String?,
                        language: DevIslandLanguage = .current) -> String {
        if !needsYou, task.status == .running, let activity = task.currentActivity {
            return ToolActivityPresentation.summary(activity, language: language)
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
        // No tool call in flight: the model is reasoning or writing.
        case .running:   key = "Thinking"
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

/// What kind of work the live mark moves for. It sets the wave, never the
/// hue: running is one blue (`BarState.spriteRamp`). This is the
/// classification the presentation can test.
enum IslandLiveTint: Hashable {
    /// No tool in flight: the model is reasoning or writing its answer.
    case thinking
    /// Reading, searching, fetching.
    case reading
    /// Editing or writing files.
    case making
    /// Running a command.
    case running

    /// Coarse classes by the vendor's tool name; an MCP tool ("server:
    /// tool") and anything unknown move as thought does.
    init(toolName: String) {
        let name = toolName.lowercased()
        switch name {
        case "read", "grep", "glob", "ls", "webfetch", "websearch", "notebookread", "todoread",
             "search", "list":
            self = .reading
        case "edit", "write", "multiedit", "notebookedit", "apply_patch", "applypatch":
            self = .making
        case "bash", "shell", "exec", "terminal", "powershell":
            self = .running
        default:
            self = .thinking
        }
    }
}
