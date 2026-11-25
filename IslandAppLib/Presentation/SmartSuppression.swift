import AppKit
import IslandCore

/// Smart suppression, as Vibe Island calls it: the island does not pop open
/// for a session whose own app is already in front, because the user is
/// looking at it. Only the automatic opening is skipped. The request stays
/// in the list, the island still turns orange with its bell and shows what
/// waits, and sounds and notifications are unchanged. The decision keys
/// answer once the panel is open: they are live only while a request's
/// buttons are on screen.
///
/// "In front" is the app, read from `NSWorkspace.frontmostApplication` (no
/// permission, and nothing of the app's windows or tabs is read): the
/// terminal or editor a CLI session reported through its Hook, else the
/// Agent's own desktop app. Dev Island cannot tell which tab or thread that
/// app is showing, so a request from another tab of the frontmost terminal
/// is held back as well; turning the setting off makes every request open
/// the island again.
///
/// One exception, the owner's rule of 2026-11-25: a request of a session
/// that lives in Codex's own desktop app opens the island even while that
/// app is in front. Codex shows one conversation at a time, a request can
/// come from another, and since Codex Desktop 26.1120 the island has only
/// its Hooks to learn of one. A finished or failed Codex turn is still held
/// back while Codex is in front, and so is a Codex CLI session by its
/// terminal.
enum SmartSuppression {
    /// What the island would open for.
    enum Occasion: Equatable {
        /// Something waits on the user: an approval, a question.
        case request
        /// A turn ended: finished, or failed.
        case result
    }

    /// Whether a request of this session opens the island whatever is in
    /// front: its Agent is Codex and it lives in Codex's own app. That is a
    /// session that reported no terminal, and also one whose Hook named the
    /// Codex app as its host: a Hook run by the desktop app inherits the
    /// app's own bundle identifier.
    static func requestAlwaysOpens(source: String, jumpContext: SessionJumpContext?) -> Bool {
        guard source == "codex" else { return false }
        let own = Set(LocalAgentRegistry.descriptor(for: source)?.appCandidates ?? [])
        let hosts = hostBundleIdentifiers(source: source, jumpContext: jumpContext)
        return !hosts.isEmpty && hosts.isSubset(of: own)
    }

    /// The apps a session lives in: the terminal or editor it reported, or
    /// else its Agent's desktop app.
    static func hostBundleIdentifiers(source: String, jumpContext: SessionJumpContext?) -> Set<String> {
        if let terminal = jumpContext?.terminalBundleIdentifier, !terminal.isEmpty { return [terminal] }
        var hosts = Set(LocalAgentRegistry.descriptor(for: source)?.appCandidates ?? [])
        // Claude Code also runs in Claude's desktop app (its Code tab).
        if source == "claude-code" { hosts.insert(claudeDesktopBundleIdentifier) }
        return hosts
    }

    static let claudeDesktopBundleIdentifier = "com.anthropic.claudefordesktop"

    static func suppresses(frontmostBundleIdentifier: String?, source: String,
                           jumpContext: SessionJumpContext?, enabled: Bool,
                           occasion: Occasion = .result) -> Bool {
        guard enabled, let frontmost = frontmostBundleIdentifier, !frontmost.isEmpty else { return false }
        if occasion == .request, requestAlwaysOpens(source: source, jumpContext: jumpContext) { return false }
        return hostBundleIdentifiers(source: source, jumpContext: jumpContext).contains(frontmost)
    }

    /// Whether the island should stay shut for a request of this session
    /// right now. A request with no session to name is never held back.
    @MainActor
    static func suppressesAutomaticOpen(for identity: TaskIdentity?, in tasks: [AgentTask],
                                        occasion: Occasion,
                                        defaults: UserDefaults = .standard) -> Bool {
        guard let identity else { return false }
        let task = tasks.first { $0.identity == identity }
        return suppresses(
            frontmostBundleIdentifier: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            source: identity.source, jumpContext: task?.jumpContext,
            enabled: defaults.object(forKey: TaskNotificationPreferences.smartSuppressionKey) as? Bool ?? true,
            occasion: occasion)
    }
}
