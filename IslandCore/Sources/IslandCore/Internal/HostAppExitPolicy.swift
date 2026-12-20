import Foundation

/// Which sessions are over when an app quits.
///
/// A session that runs in a terminal has a device to ask (the terminal
/// liveness sweep). A session that lives in a desktop app has none: without
/// a session-end event its card stayed for hours after the app was gone.
/// When that app quits, and has not come back after a short grace period
/// (an app updating itself relaunches at once), its sessions end the way
/// their missing session-end events would have ended them.
///
/// Only sessions that are certainly the app's own count: a Hook-reported
/// session whose host is that app and that has no terminal device and no
/// multiplexer, and a Codex session whose own log says the desktop app
/// started it. A session with a request still waiting on the user is never
/// ended this way.
enum HostAppExitPolicy {
    /// Long enough for an app that restarts itself to be back.
    static let gracePeriod: TimeInterval = 20
    static let codexDesktopBundleIdentifier = SessionDeepLinkPolicy.codexDesktopBundleIdentifier
    /// The `originator` Codex's desktop app writes in a session's first record.
    static let codexDesktopOriginator = "Codex Desktop"

    /// Hook-owned rows that lived in the app that quit.
    static func hookSessions(endedByExitOf bundleIdentifier: String, tasks: [AgentTask],
                             pending: Set<TaskIdentity>) -> [AgentTask] {
        guard !bundleIdentifier.isEmpty else { return [] }
        return tasks.filter { task in
            guard let context = task.jumpContext,
                  context.terminalBundleIdentifier == bundleIdentifier,
                  // A terminal device or a multiplexer can outlive its
                  // window; the liveness sweep asks those directly.
                  context.tty == nil, context.tmuxPane == nil, !context.isInsideMultiplexer
            else { return false }
            return !pending.contains(task.identity)
        }
    }

    /// Codex sessions the desktop app started, by session id.
    static func codexDesktopSessions(endedByExitOf bundleIdentifier: String, desktopSessionIDs: Set<String>,
                                     pending: Set<TaskIdentity>) -> Set<String> {
        guard bundleIdentifier == codexDesktopBundleIdentifier else { return [] }
        return desktopSessionIDs.filter { !pending.contains(TaskIdentity(source: "codex", id: $0)) }
    }
}
