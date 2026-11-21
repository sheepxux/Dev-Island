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
enum SmartSuppression {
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
                           jumpContext: SessionJumpContext?, enabled: Bool) -> Bool {
        guard enabled, let frontmost = frontmostBundleIdentifier, !frontmost.isEmpty else { return false }
        return hostBundleIdentifiers(source: source, jumpContext: jumpContext).contains(frontmost)
    }

    /// Whether the island should stay shut for a request of this session
    /// right now. A request with no session to name is never held back.
    @MainActor
    static func suppressesAutomaticOpen(for identity: TaskIdentity?, in tasks: [AgentTask],
                                        defaults: UserDefaults = .standard) -> Bool {
        guard let identity else { return false }
        let task = tasks.first { $0.identity == identity }
        return suppresses(
            frontmostBundleIdentifier: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            source: identity.source, jumpContext: task?.jumpContext,
            enabled: defaults.object(forKey: TaskNotificationPreferences.smartSuppressionKey) as? Bool ?? true)
    }
}
