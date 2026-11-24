import Foundation
import IslandCore

/// How a session that is compacting its context reads: "Compacting" in the
/// compact island, "Compacting · 12s" on its card with the seconds running,
/// in purple, as Vibe Island shows it.
enum CompactionPresentation {
    static func word(language: DevIslandLanguage = .current) -> String {
        L10n.string("Compacting", language: language)
    }

    /// Whole seconds up to a minute, then minutes and seconds.
    static func elapsed(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval.rounded(.down)))
        return seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(String(format: "%02d", seconds % 60))s"
    }

    /// The card's line while the session compacts, nil otherwise.
    static func line(for task: AgentTask, at now: Date, language: DevIslandLanguage = .current) -> String? {
        guard task.isCompacting(at: now), let since = task.compactingSince else { return nil }
        return L10n.format("Compacting · %@", language: language, elapsed(now.timeIntervalSince(since)))
    }
}
