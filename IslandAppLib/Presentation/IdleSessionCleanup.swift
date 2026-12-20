import Foundation
import IslandCore

/// Taking sessions off the island that still say they are working but have
/// gone silent, as Vibe Island's "idle session cleanup" does (2 hours by
/// default there too). A session that ends properly says so; one whose
/// terminal was closed, whose machine slept through its end or whose Agent
/// crashed never does, and would otherwise sit on the island as "working"
/// for a day.
///
/// Only the island's view is cleaned: the session's record stays where it
/// is, and the session is back the moment it reports anything. A session
/// that waits on the user is never taken off, however long it has waited.
enum IdleSessionCleanup {
    static let preferenceKey = "island.sessions.idleCleanupMinutes"
    static let choices = [30, 60, 120, 360, 1_440]
    static let defaultMinutes = 120

    /// One of the choices; anything else stored there reads as the default.
    static func limit(in defaults: UserDefaults = .standard) -> TimeInterval {
        limit(minutes: defaults.object(forKey: preferenceKey) as? Int ?? defaultMinutes)
    }

    static func limit(minutes stored: Int) -> TimeInterval {
        TimeInterval((choices.contains(stored) ? stored : defaultMinutes) * 60)
    }

    /// The sessions still worth showing. A working session is dropped once
    /// neither it nor any of its subagents has reported for `limit`; its
    /// subagents go with it.
    ///
    /// A session inside one long step is not silent: a tool call that has
    /// started and not finished, or a subagent still at work, reports
    /// nothing until it is done, and that can take longer than the limit.
    /// Such a session stays (the session table's own day-long rule is the
    /// backstop for one that died mid-step).
    static func visible(_ tasks: [AgentTask], now: Date, limit: TimeInterval) -> [AgentTask] {
        var latest: [TaskIdentity: Date] = [:]
        var midStep: Set<TaskIdentity> = []
        for task in tasks {
            let owner = task.parentIdentity ?? task.identity
            latest[owner] = max(latest[owner] ?? .distantPast, task.updatedAt)
            let subagentAtWork = task.parentIdentity != nil && task.status == .running
            if subagentAtWork || task.currentActivity?.stage == .started { midStep.insert(owner) }
        }
        let silent = Set(tasks.filter { task in
            task.parentIdentity == nil && task.status == .running && !midStep.contains(task.identity)
                && now.timeIntervalSince(latest[task.identity] ?? task.updatedAt) > limit
        }.map(\.identity))
        guard !silent.isEmpty else { return tasks }
        return tasks.filter { !silent.contains($0.identity) && !($0.parentIdentity.map(silent.contains) ?? false) }
    }

    /// "30 minutes", "2 hours", "1 day".
    static func label(minutes: Int, language: DevIslandLanguage) -> String {
        if minutes >= 1_440, minutes.isMultiple(of: 1_440) {
            return minutes == 1_440 ? L10n.string("1 day", language: language)
                : L10n.format("%lld days", language: language, Int64(minutes / 1_440))
        }
        if minutes >= 60, minutes.isMultiple(of: 60) {
            return minutes == 60 ? L10n.string("1 hour", language: language)
                : L10n.format("%lld hours", language: language, Int64(minutes / 60))
        }
        return L10n.format("%lld minutes", language: language, Int64(minutes))
    }
}
